//! Hours played, save backups and uploads to Store.
//!
//! Nothing here ever writes into larp's save folder: saves are only read
//! (tar), so whatever happens to this program the save stays as larp left
//! it. Our own files are written atomically (see util::write_atomic).

use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use crate::achievements;
use crate::paths::{self, Paths, KEEP_BACKUPS, STORE_DIR};
use crate::util;

/// larp's own counter in 7952987A/playtime.txt (seconds).
pub fn larp_seconds(p: &Paths) -> i64 {
    fs::read_to_string(&p.playtime_txt)
        .ok()
        .map(|s| s.chars().filter(char::is_ascii_digit).collect::<String>())
        .and_then(|s| s.parse().ok())
        .unwrap_or(0)
}

/// A game session in progress, kept on disk so a power cut can be
/// recovered on the next run.
pub struct Session {
    pub start: i64,
    pub larp_before: i64,
    /// "preparing", "running" or "saving".
    pub phase: String,
}

pub fn read_session(p: &Paths) -> Option<Session> {
    let kv = util::read_kv(&p.session)?;
    Some(Session {
        start: kv.get("start")?.parse().ok()?,
        larp_before: kv.get("larp_before").and_then(|v| v.parse().ok()).unwrap_or(0),
        phase: kv.get("phase").cloned().unwrap_or_default(),
    })
}

pub fn write_session(p: &Paths, s: &Session) -> std::io::Result<()> {
    util::write_kv(
        &p.session,
        &[
            ("start", s.start.to_string()),
            ("larp_before", s.larp_before.to_string()),
            ("phase", s.phase.clone()),
        ],
    )
}

/// One line of playtime.log.
pub struct Entry {
    pub date: String,
    pub start: String,
    pub wall: i64,
    pub larp: i64,
    pub end: String,
}

/// One session as a table row: date, start, time with the game open, larp's
/// time, how it ended.
pub fn fmt_entry(e: &Entry) -> String {
    let end = match e.end.as_str() {
        "exit 0" => "cerrado".to_string(),
        "stopped" => "parado".to_string(),
        "interrupted" => "cortado".to_string(),
        other => other.to_string(),
    };
    format!(
        "{} {}  {:>12}  larp {:>12}  {end}",
        e.date,
        e.start,
        util::fmt_dur(e.wall),
        util::fmt_dur(e.larp)
    )
}

const LOG_HEADER: &str = "# date\tstart\twall_seconds\tlarp_seconds\tend\n";

pub fn read_playtime(p: &Paths) -> Vec<Entry> {
    read_playtime_file(&p.playtime_log)
}

pub fn read_playtime_file(path: &Path) -> Vec<Entry> {
    let Ok(text) = fs::read_to_string(path) else { return vec![] };
    text.lines()
        .filter(|l| !l.starts_with('#') && !l.trim().is_empty())
        .filter_map(|l| {
            let f: Vec<&str> = l.split('\t').collect();
            Some(Entry {
                date: f.first()?.to_string(),
                start: f.get(1)?.to_string(),
                wall: f.get(2)?.parse().ok()?,
                larp: f.get(3).and_then(|v| v.parse().ok()).unwrap_or(0),
                end: f.get(4).unwrap_or(&"").to_string(),
            })
        })
        .collect()
}

fn append_playtime(p: &Paths, s: &Session, end_ts: i64, end: &str) -> std::io::Result<()> {
    let mut text = fs::read_to_string(&p.playtime_log).unwrap_or_default();
    if text.is_empty() {
        text.push_str(LOG_HEADER);
    } else if !text.ends_with('\n') {
        text.push('\n');
    }
    let wall = (end_ts - s.start).max(0);
    let larp = (larp_seconds(p) - s.larp_before).max(0);
    text.push_str(&format!(
        "{}\t{}\t{wall}\t{larp}\t{end}\n",
        util::fmt_date(s.start),
        util::fmt_clock(s.start)
    ));
    util::write_atomic(&p.playtime_log, text.as_bytes())
}

/// What the save looks like right now: every file under saves/ with its
/// size and mtime. A change means larp saved something.
fn fingerprint(p: &Paths) -> Option<String> {
    fn walk(dir: &Path, base: &Path, out: &mut Vec<String>) {
        let Ok(entries) = fs::read_dir(dir) else { return };
        for e in entries.flatten() {
            let path = e.path();
            let Ok(meta) = e.metadata() else { continue };
            if meta.is_dir() {
                walk(&path, base, out);
            } else {
                let rel = path.strip_prefix(base).unwrap_or(&path).display().to_string();
                let mtime = meta
                    .modified()
                    .ok()
                    .and_then(|m| m.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|d| d.as_nanos())
                    .unwrap_or(0);
                out.push(format!("{rel}\t{}\t{mtime}", meta.len()));
            }
        }
    }
    let saves = p.title.join("saves");
    if !saves.is_dir() {
        return None;
    }
    let mut lines = vec![];
    walk(&saves, &p.data, &mut lines);
    lines.sort();
    Some(lines.join("\n"))
}

pub fn backups(p: &Paths) -> Vec<PathBuf> {
    let mut list: Vec<PathBuf> = fs::read_dir(&p.backups)
        .map(|rd| {
            rd.flatten()
                .map(|e| e.path())
                .filter(|path| {
                    let n = path.file_name().unwrap_or_default().to_string_lossy();
                    n.starts_with("gta6-save-") && n.ends_with(".tar.gz")
                })
                .collect()
        })
        .unwrap_or_default();
    list.sort();
    list
}

pub enum Backup {
    Created(PathBuf),
    Unchanged,
    NoSave,
    Failed(String),
}

/// Takes a backup if the save changed since the last one. Call it only
/// with the game closed.
pub fn backup(p: &Paths) -> Backup {
    let Some(fp) = fingerprint(p) else { return Backup::NoSave };
    if fs::read_to_string(&p.fingerprint).ok().as_deref() == Some(fp.as_str()) {
        return Backup::Unchanged;
    }
    if let Err(e) = fs::create_dir_all(&p.backups) {
        return Backup::Failed(e.to_string());
    }
    util::clean_tmp(&p.backups);

    let name = format!("gta6-save-{}.tar.gz", util::fmt_stamp(util::now()));
    let dest = p.backups.join(&name);
    let tmp = p.backups.join(format!(".{name}.tmp-{}", std::process::id()));
    let mut files = vec!["7952987A/saves".to_string()];
    for f in ["achievements.txt", "playtime.txt", "settings.ini"] {
        if p.title.join(f).is_file() {
            files.push(format!("7952987A/{f}"));
        }
    }
    let ok = Command::new("tar")
        .arg("czf")
        .arg(&tmp)
        .arg("-C")
        .arg(&p.data)
        .args(&files)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    let synced = ok && File::open(&tmp).and_then(|f| f.sync_all()).is_ok();
    if !synced || fs::rename(&tmp, &dest).is_err() {
        let _ = fs::remove_file(&tmp);
        return Backup::Failed("tar failed".into());
    }
    util::sync_dir(&p.backups);
    let _ = util::write_atomic(&p.fingerprint, fp.as_bytes());

    let list = backups(p);
    if list.len() > KEEP_BACKUPS {
        for old in &list[..list.len() - KEEP_BACKUPS] {
            let _ = fs::remove_file(old);
        }
    }
    Backup::Created(dest)
}

pub struct UploadStatus {
    pub name: String,
    pub ok: bool,
}

pub fn upload_status(p: &Paths) -> Option<UploadStatus> {
    let kv = util::read_kv(&p.upload_status)?;
    Some(UploadStatus {
        name: kv.get("name")?.clone(),
        ok: kv.get("ok").map(|v| v == "1").unwrap_or(false),
    })
}

fn tpcloud_upload(local: &Path, store: &str, overwrite: bool) -> bool {
    let mut cmd = Command::new("tpcloud");
    cmd.args(["brain", "upload"]);
    if overwrite {
        cmd.arg("--overwrite");
    }
    cmd.arg(local).arg(store);
    util::run_with_timeout(&mut cmd, Duration::from_secs(120))
        .map(|s| s.success())
        .unwrap_or(false)
}

/// Uploads a backup to Store (owner only). Never fails the caller.
fn upload_backup(p: &Paths, file: &Path) -> bool {
    let name = file.file_name().unwrap_or_default().to_string_lossy().into_owned();
    let ok = tpcloud_upload(file, &format!("{STORE_DIR}/saves/{name}"), false);
    let _ = util::write_kv(
        &p.upload_status,
        &[("name", name), ("ok", if ok { "1" } else { "0" }.into()), ("at", util::now().to_string())],
    );
    ok
}

fn upload_playtime(p: &Paths) -> bool {
    p.playtime_log.is_file()
        && tpcloud_upload(&p.playtime_log, &format!("{STORE_DIR}/playtime.log"), true)
}

/// larp's achievement progress for this user (None before the first).
pub fn achievement_progress(p: &Paths) -> Option<achievements::Progress> {
    achievements::read(&p.title.join("achievements.txt"))
}

/// Publishes a small status file to Store so the Mac can show the hours,
/// whether the game is running and which backup is the latest (the CLI
/// can't list a Store folder). Owner only; never fails the caller.
pub fn publish_status(p: &Paths, running: Option<i64>) {
    if !paths::is_owner() {
        return;
    }
    let last_backup = upload_status(p).filter(|s| s.ok).map(|s| s.name).unwrap_or_default();
    let progress = achievement_progress(p);
    let sum = achievements::summary(&progress.clone().unwrap_or_default());
    let status = [
        ("updated", util::now().to_string()),
        ("host", util::hostname()),
        ("running", if running.is_some() { "1" } else { "0" }.to_string()),
        ("session_start", running.unwrap_or(0).to_string()),
        ("total_seconds", larp_seconds(p).to_string()),
        ("last_backup", last_backup),
        ("achievements_done", sum.done.to_string()),
        ("achievements_points", sum.points.to_string()),
    ];
    if util::write_kv(&p.status, &status).is_ok() {
        tpcloud_upload(&p.status, &format!("{STORE_DIR}/status"), true);
    }
    // The full progress, for the Mac's achievements screen.
    if progress.is_some() {
        tpcloud_upload(&p.title.join("achievements.txt"), &format!("{STORE_DIR}/achievements.txt"), true);
    }
}

/// Backs up and uploads what's there now. Used after a game session and by
/// "Guardar partida". Returns a one-line summary for the menu.
pub fn save_and_upload(p: &Paths, log: &mut dyn Write) -> String {
    let owner = paths::is_owner();
    let mut summary = match backup(p) {
        Backup::Created(file) => {
            let name = file.file_name().unwrap_or_default().to_string_lossy().into_owned();
            let _ = writeln!(log, "gta6: save backed up to {}", file.display());
            if !owner {
                format!("Copia guardada: {name}")
            } else if upload_backup(p, &file) {
                let _ = writeln!(log, "gta6: uploaded to Store {STORE_DIR}/saves/{name}");
                "Partida guardada y subida al brain".into()
            } else {
                let _ = writeln!(log, "gta6: upload failed, local copy kept");
                "Copia local guardada (no se pudo subir)".into()
            }
        }
        Backup::Unchanged => {
            let _ = writeln!(log, "gta6: save unchanged since the last backup");
            let latest = backups(p).pop();
            let uploaded = upload_status(p).map(|s| {
                s.ok && latest.as_ref().is_some_and(|l| l.file_name().is_some_and(|n| n.to_string_lossy() == s.name))
            });
            match (owner, latest, uploaded) {
                (true, Some(file), Some(false) | None) => {
                    if upload_backup(p, &file) {
                        "Última copia subida al brain".into()
                    } else {
                        "No se pudo subir la última copia".into()
                    }
                }
                (true, _, _) => "La partida ya estaba subida".into(),
                (false, _, _) => "La partida no ha cambiado".into(),
            }
        }
        Backup::NoSave => "No hay partida guardada todavía".into(),
        Backup::Failed(e) => {
            let _ = writeln!(log, "gta6: backup failed: {e}");
            "Error al hacer la copia".into()
        }
    };
    if owner && !upload_playtime(p) {
        let _ = writeln!(log, "gta6: playtime upload failed");
        if !summary.contains("no se pudo") && !summary.contains("No se pudo") {
            summary.push_str(" · horas sin subir");
        }
    }
    publish_status(p, None);
    summary
}

/// Closes a session: hours to playtime.log, backup, upload, and only then
/// the session file goes away. If this is cut off halfway, the session file
/// is still there and the next run finishes the job.
pub fn finalize(p: &Paths, s: &Session, end_ts: i64, end: &str, log: &mut dyn Write) -> String {
    let saving = Session { start: s.start, larp_before: s.larp_before, phase: "saving".into() };
    let _ = write_session(p, &saving);
    // Logged before the backup so a cut during the upload doesn't count the
    // session twice: the second pass only finds "saving" and skips this.
    if s.phase != "saving" {
        match append_playtime(p, s, end_ts, end) {
            Ok(()) => {
                let _ = writeln!(
                    log,
                    "gta6: session {} (larp {}), total {}",
                    util::fmt_dur(end_ts - s.start),
                    util::fmt_dur(larp_seconds(p) - s.larp_before),
                    util::fmt_dur(larp_seconds(p))
                );
            }
            Err(e) => {
                let _ = writeln!(log, "gta6: couldn't write playtime.log: {e}");
            }
        }
    }
    let summary = save_and_upload(p, log);
    let _ = fs::remove_file(&p.session);
    util::sync_dir(&p.state);
    summary
}

/// A session file with no game running means the last run was cut off
/// (power cut, SIGKILL). Close it with the last time the game wrote its log.
/// The caller must hold the lock and know the unit isn't running.
pub fn recover(p: &Paths, log: &mut dyn Write) -> Option<String> {
    let s = read_session(p)?;
    let end = util::mtime(&p.game_log).filter(|&t| t >= s.start).unwrap_or(s.start);
    let _ = writeln!(log, "gta6: closing the interrupted session from {}", util::fmt_short(s.start));
    Some(finalize(p, &s, end, "interrupted", log))
}
