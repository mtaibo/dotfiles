//! Viewer mode, on a computer without the game (the Mac, the Pi): reads what the
//! desktop publishes to Store (status + playtime.log), downloads backups,
//! and opens Moonlight to play on the desktop.

use std::collections::HashMap;
use std::env;
use std::fs::{self, File};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

use crate::achievements;
use crate::paths::{Paths, STORE_DIR};
use crate::save::{self, Entry};
use crate::util;

pub const MOONLIGHT_APP: &str = "GTA VI";
const DEFAULT_HOST: &str = "desktop";
const NO_ACCESS: &str = "Falta conectar este equipo: tpcloud login y tpcloud brain install";
const NOT_ALLOWED: &str = "Este equipo no tiene permiso para leer Game/GTA6: dáselo en TPCloud, Brain → Requests";

pub struct Remote {
    status: HashMap<String, String>,
    pub entries: Vec<Entry>,
    pub progress: Option<achievements::Progress>,
}

impl Remote {
    fn num(&self, key: &str) -> i64 {
        self.status.get(key).and_then(|v| v.parse().ok()).unwrap_or(0)
    }

    pub fn has_data(&self) -> bool {
        !self.status.is_empty()
    }

    pub fn total(&self) -> i64 {
        self.num("total_seconds")
    }

    /// When the desktop said a session started, if it's playing.
    pub fn playing_since(&self) -> Option<i64> {
        (self.num("running") == 1).then(|| self.num("session_start")).filter(|&t| t > 0)
    }

    /// When the desktop last published its status.
    pub fn updated(&self) -> Option<i64> {
        Some(self.num("updated")).filter(|&t| t > 0)
    }

    pub fn last_backup(&self) -> Option<&str> {
        self.status.get("last_backup").map(String::as_str).filter(|s| !s.is_empty())
    }

    /// "Logros: 3/54 · 35/1000 G", from the full progress when Store has
    /// it, else from the status' counts.
    pub fn achievement_line(&self) -> Option<String> {
        if let Some(progress) = &self.progress {
            return Some(achievements::fmt_summary(&achievements::summary(progress)));
        }
        let done = self.num("achievements_done");
        (done > 0).then(|| format!("Logros: {done} completados"))
    }
}

pub fn load(p: &Paths) -> Remote {
    Remote {
        status: util::read_kv(&p.remote.join("status")).unwrap_or_default(),
        entries: save::read_playtime_file(&p.remote.join("playtime.log")),
        progress: achievements::read(&p.remote.join("achievements.txt")),
    }
}

enum Fetch {
    Got(PathBuf),
    /// Store answered: the file isn't there.
    Missing,
    /// The CLI on this computer isn't connected to the brain.
    NoAccess,
    /// It's connected, but its access doesn't cover the game's folder.
    NotAllowed,
    /// No answer (offline, timeout).
    Failed,
}

/// Downloads one Store file into `dir` through a temp folder, so a cut
/// download never replaces a good copy.
fn download(store_path: &str, dir: &Path) -> Fetch {
    let Some(name) = store_path.rsplit('/').next() else { return Fetch::Failed };
    let tmp = dir.join(format!(".download.tmp-{}-{name}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    if fs::create_dir_all(&tmp).is_err() {
        return Fetch::Failed;
    }
    // The CLI's output goes to a file next to the download: "Not found"
    // tells a missing file from a missing connection.
    let out_path = tmp.join(".output");
    let status = File::create(&out_path).ok().and_then(|out| {
        let err = out.try_clone().ok()?;
        let mut cmd = Command::new("tpcloud");
        cmd.args(["brain", "download", store_path]).arg(&tmp).stdout(out).stderr(err);
        util::run_with_timeout_keep_output(&mut cmd, Duration::from_secs(300))
    });
    let output = fs::read_to_string(&out_path).unwrap_or_default();
    let got = tmp.join(name);
    let result = if status.is_some_and(|s| s.success()) && got.is_file() {
        let dest = dir.join(name);
        match fs::rename(&got, &dest) {
            Ok(()) => Fetch::Got(dest),
            Err(_) => Fetch::Failed,
        }
    } else if output.contains("Not found") {
        Fetch::Missing
    } else if output.contains("no brain access") {
        Fetch::NoAccess
    } else if output.contains("access doesn't let you") {
        Fetch::NotAllowed
    } else {
        Fetch::Failed
    };
    let _ = fs::remove_dir_all(&tmp);
    util::sync_dir(dir);
    result
}

/// Removes temp folders of downloads cut off by quitting the menu.
fn clean_downloads(dir: &Path) {
    let Ok(entries) = fs::read_dir(dir) else { return };
    for e in entries.flatten() {
        let stale = util::mtime(&e.path()).is_some_and(|t| util::now() - t > 600);
        if stale && e.file_name().to_string_lossy().starts_with(".download.tmp-") {
            let _ = fs::remove_dir_all(e.path());
        }
    }
}

/// Refreshes the local copy of status, playtime.log and achievements.txt (a file Store doesn't
/// have is left as it was). An error, ready to show, only when Store couldn't be reached.
pub fn refresh(p: &Paths) -> Result<(), &'static str> {
    let _ = fs::create_dir_all(&p.remote);
    clean_downloads(&p.remote);
    // In parallel: each CLI call takes ~15 s however small the file.
    let results: Vec<Fetch> = std::thread::scope(|scope| {
        let jobs: Vec<_> = ["status", "playtime.log", "achievements.txt"]
            .iter()
            .map(|f| scope.spawn(move || download(&format!("{STORE_DIR}/{f}"), &p.remote)))
            .collect();
        jobs.into_iter().map(|j| j.join().unwrap_or(Fetch::Failed)).collect()
    });
    if results.iter().any(|r| matches!(r, Fetch::Got(_) | Fetch::Missing)) {
        Ok(())
    } else if results.iter().any(|r| matches!(r, Fetch::NoAccess)) {
        Err(NO_ACCESS)
    } else if results.iter().any(|r| matches!(r, Fetch::NotAllowed)) {
        Err(NOT_ALLOWED)
    } else {
        Err("Sin conexión con Store")
    }
}

/// Downloads the latest backup the desktop uploaded into ~/gta6/save-backups.
pub fn download_latest(p: &Paths, r: &Remote) -> String {
    let Some(name) = r.last_backup() else {
        return "Store todavía no tiene ningún backup anunciado".into();
    };
    let name = name.to_string();
    if p.backups.join(&name).is_file() {
        return format!("Ya tienes la última: {name}");
    }
    let _ = fs::create_dir_all(&p.backups);
    clean_downloads(&p.backups);
    match download(&format!("{STORE_DIR}/saves/{name}"), &p.backups) {
        Fetch::Got(file) => {
            let valid = Command::new("tar")
                .arg("tzf")
                .arg(&file)
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .is_ok_and(|s| s.success());
            if valid {
                format!("Descargada en ~/gta6/save-backups/{name}")
            } else {
                let _ = fs::remove_file(&file);
                "La copia descargada estaba dañada; borrada".into()
            }
        }
        Fetch::Missing => format!("Store no tiene {name}"),
        Fetch::NoAccess => NO_ACCESS.into(),
        Fetch::NotAllowed => NOT_ALLOWED.into(),
        Fetch::Failed => "No se pudo descargar: sin conexión con Store".into(),
    }
}

/// Whether this computer can stream at all (the Pi can't).
pub fn has_moonlight() -> bool {
    cfg!(target_os = "macos")
        || env::var_os("PATH").is_some_and(|path| env::split_paths(&path).any(|d| d.join("moonlight").is_file()))
}

/// Opens Moonlight streaming Sunshine's "GTA VI" app from the desktop.
pub fn moonlight() -> Result<(), String> {
    let host = env::var("GTA6_MOONLIGHT_HOST").unwrap_or_else(|_| DEFAULT_HOST.into());
    let mut cmd = if cfg!(target_os = "macos") {
        let mut c = Command::new("open");
        c.args(["-n", "-a", "Moonlight", "--args"]);
        c
    } else {
        Command::new("moonlight")
    };
    cmd.args(["stream", &host, MOONLIGHT_APP])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map(|_| ())
        .map_err(|e| format!("No se pudo abrir Moonlight: {e}"))
}
