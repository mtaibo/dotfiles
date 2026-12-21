//! Viewer mode, on a computer without the game (the Mac): reads what the
//! desktop publishes to Store (status + playtime.log), downloads backups,
//! and opens Moonlight to play on the desktop.

use std::collections::HashMap;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

use crate::paths::{Paths, STORE_DIR};
use crate::save::{self, Entry};
use crate::util;

pub const MOONLIGHT_APP: &str = "GTA VI";
const DEFAULT_HOST: &str = "desktop";

pub struct Remote {
    status: HashMap<String, String>,
    pub entries: Vec<Entry>,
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

    pub fn achievements(&self) -> Option<(usize, usize)> {
        let started = self.num("achievements_started") as usize;
        (started > 0).then(|| (self.num("achievements_done") as usize, started))
    }
}

pub fn load(p: &Paths) -> Remote {
    Remote {
        status: util::read_kv(&p.remote.join("status")).unwrap_or_default(),
        entries: save::read_playtime_file(&p.remote.join("playtime.log")),
    }
}

/// Downloads one Store file into `dir` through a temp folder, so a cut
/// download never replaces a good copy.
fn download(store_path: &str, dir: &Path) -> Option<PathBuf> {
    let name = store_path.rsplit('/').next()?;
    let tmp = dir.join(format!(".download.tmp-{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp);
    fs::create_dir_all(&tmp).ok()?;
    let ok = util::run_with_timeout(
        Command::new("tpcloud").args(["brain", "download", store_path]).arg(&tmp),
        Duration::from_secs(300),
    )
    .is_some_and(|s| s.success());
    let got = tmp.join(name);
    let result = if ok && got.is_file() {
        let dest = dir.join(name);
        fs::rename(&got, &dest).ok().map(|_| dest)
    } else {
        None
    };
    let _ = fs::remove_dir_all(&tmp);
    util::sync_dir(dir);
    result
}

/// Refreshes the local copy of status + playtime.log. False when offline
/// (the old copy stays).
pub fn refresh(p: &Paths) -> bool {
    let _ = fs::create_dir_all(&p.remote);
    let status = download(&format!("{STORE_DIR}/status"), &p.remote).is_some();
    let log = download(&format!("{STORE_DIR}/playtime.log"), &p.remote).is_some();
    status || log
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
    match download(&format!("{STORE_DIR}/saves/{name}"), &p.backups) {
        Some(file) => {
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
        None => "No se pudo descargar (¿sin conexión?)".into(),
    }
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
