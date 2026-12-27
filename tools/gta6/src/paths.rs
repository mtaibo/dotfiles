//! Where everything lives. larp's data is per user (~/.local/share/larp),
//! so Miguel and Pablo each have their own saves, hours and backups.

use std::env;
use std::ffi::CStr;
use std::path::PathBuf;

/// Only this user's saves and hours are uploaded to Store.
pub const OWNER: &str = "migueltaibo";
pub const STORE_DIR: &str = "Game/GTA6";
pub const KEEP_BACKUPS: usize = 20;
pub const UNIT: &str = "gta6";

pub struct Paths {
    pub home: PathBuf,
    pub larp: PathBuf,
    /// ~/.local/share/larp/data: backups are taken relative to it.
    pub data: PathBuf,
    /// data/7952987A: saves, playtime.txt, achievements.txt, settings.ini.
    pub title: PathBuf,
    pub playtime_txt: PathBuf,
    pub playtime_log: PathBuf,
    pub state: PathBuf,
    pub session: PathBuf,
    pub game_log: PathBuf,
    pub prev_log: PathBuf,
    pub lock: PathBuf,
    pub backups: PathBuf,
    pub fingerprint: PathBuf,
    pub upload_status: PathBuf,
    /// What the desktop publishes to Store for the Mac (status file).
    pub status: PathBuf,
    /// Store copies of status and playtime.log, on a computer without the game.
    pub remote: PathBuf,
}

impl Paths {
    pub fn new() -> Self {
        let home = PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/".into()));
        let larp = home.join(".local/share/larp");
        let data = larp.join("data");
        let title = data.join("7952987A");
        let state = env::var("XDG_STATE_HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|_| home.join(".local/state"))
            .join("gta6");
        let backups = home.join("gta6/save-backups");
        Paths {
            playtime_txt: title.join("playtime.txt"),
            playtime_log: larp.join("playtime.log"),
            session: state.join("session"),
            game_log: state.join("game.log"),
            prev_log: state.join("game.prev.log"),
            lock: state.join("lock"),
            fingerprint: backups.join(".last-fingerprint"),
            upload_status: backups.join(".last-upload"),
            status: state.join("status"),
            remote: state.join("remote"),
            home,
            larp,
            data,
            title,
            state,
            backups,
        }
    }
}

pub fn user() -> String {
    if let Ok(u) = env::var("USER") {
        if !u.is_empty() {
            return u;
        }
    }
    unsafe {
        let pw = libc::getpwuid(libc::getuid());
        if pw.is_null() {
            return String::new();
        }
        CStr::from_ptr((*pw).pw_name).to_string_lossy().into_owned()
    }
}

pub fn is_owner() -> bool {
    user() == OWNER
}
