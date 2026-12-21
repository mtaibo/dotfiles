//! Starting, supervising and stopping the game.
//!
//! The menu never runs the game itself: it asks systemd to start
//! `gta6 supervise` as a transient user unit named `gta6`. The supervisor
//! prepares larp, runs the game, waits for it and then logs the hours and
//! backs up the save. So closing the terminal (or Super+C on it) can't touch
//! the game, and the unit name makes a second game impossible.

use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread::sleep;
use std::time::{Duration, Instant};

use crate::achievements;
use crate::paths::{Paths, UNIT};
use crate::save::{self, Session};
use crate::util;

const BASES: [&str; 2] = ["gta6", "shared/gta6"];
const SHARED_BASE: &str = "/mnt/shared/gta6";
/// How long "Parar el juego" waits for the window to close before killing.
const GRACE: Duration = Duration::from_secs(30);

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum UnitState {
    Inactive,
    Running,
    Stopping,
}

pub fn unit_state() -> UnitState {
    let state = util::output_line(Command::new("systemctl").args(["--user", "is-active", UNIT]));
    match state.as_str() {
        "active" | "activating" | "reloading" => UnitState::Running,
        "deactivating" => UnitState::Stopping,
        _ => UnitState::Inactive,
    }
}

fn bases(p: &Paths) -> Vec<PathBuf> {
    let mut list: Vec<PathBuf> = BASES.iter().map(|b| p.home.join(b)).collect();
    list.push(PathBuf::from(SHARED_BASE));
    list
}

/// The game and larp, NVMe copy first, then the shared SATA SSD.
fn find_install(p: &Paths) -> Result<(PathBuf, PathBuf), String> {
    let exe = bases(p)
        .into_iter()
        .map(|b| b.join("game-installation/game_scarlett_master.exe"))
        .find(|f| f.is_file())
        .ok_or("game_scarlett_master.exe not found in ~/gta6 or /mnt/shared/gta6")?;
    let app = bases(p)
        .into_iter()
        .map(|b| b.join("larp-launcher/larp-app"))
        .find(|a| a.join("linux/run.sh").is_file())
        .ok_or("larp run.sh not found in ~/gta6 or /mnt/shared/gta6")?;
    Ok((exe, app))
}

/// Whether this computer has the game (the desktop) or can only look at
/// what the desktop published to Store (the Mac).
pub fn installed(p: &Paths) -> bool {
    find_install(p).is_ok()
}

fn set_default(key: &str, value: &str) {
    if env::var_os(key).is_none() {
        env::set_var(key, value);
    }
}

/// The environment larp runs with (each can be overridden from the shell).
fn game_env(p: &Paths, exe: &Path) {
    let proton = p.home.join("games/steam/SteamLibrary/steamapps/common/Proton - Experimental");
    if env::var_os("PROTONPATH").is_none() && proton.is_dir() {
        env::set_var("PROTONPATH", &proton);
    }
    env::set_var("LARP_GAME_EXE", exe);
    set_default("LARP_LINUX_GPU", "nvidia");
    set_default("VKD3D_CONFIG", "pipeline_library_app_cache,no_descriptor_heap");
    set_default("VKD3D_DISABLE_EXTENSIONS", "VK_NV_raw_access_chains");
    set_default("LARP_TITLE_TEXTURES_IN_HEAPS", "1");
    set_default("LARP_FRAME_RATE", "60");
    set_default("LARP_REFLEX", "boost");
    set_default("LARP_DISPLAY_MODE", "borderless");
    set_default("LARP_PROMPTS", "auto");
    set_default("UMU_RUNTIME_UPDATE", "0");
}

/// One-time and self-healing setup: umu-shim in steamrt4, the Proton
/// prefix, and DLSS 310.9.16 pinned from larp (the driver's 310.2.1
/// nvngx_dlssg.dll fails with InvalidParameter).
fn prepare(p: &Paths, app: &Path, log: &mut fs::File) {
    let umu = p.home.join(".local/share/umu");
    let shim = umu.join("steamrt4/umu-shim");
    if umu.join("steamrt4").is_dir() && !shim.exists() && umu.join("umu-shim").is_file() {
        let _ = fs::copy(umu.join("umu-shim"), &shim);
    }
    if !p.larp.join("pfx/system.reg").is_file() {
        let _ = writeln!(log, "gta6: initializing the Proton prefix");
        let _ = Command::new(app.join("linux/setup.sh"))
            .arg("--skip-d3dcompiler")
            .stdin(Stdio::null())
            .stdout(log.try_clone().map(Stdio::from).unwrap_or(Stdio::null()))
            .stderr(log.try_clone().map(Stdio::from).unwrap_or(Stdio::null()))
            .status();
    }
    let dlss = p.larp.join("dlss");
    let _ = fs::create_dir_all(&dlss);
    for dll in ["nvngx_dlss.dll", "nvngx_dlssd.dll", "nvngx_dlssg.dll"] {
        let src = app.join("bin/dlss").join(dll);
        let dst = dlss.join(dll);
        if src.is_file() && fs::read_link(&dst).ok().as_deref() != Some(src.as_path()) {
            let _ = fs::remove_file(&dst);
            let _ = std::os::unix::fs::symlink(&src, &dst);
        }
    }
}

/// `gta6 --zip-logs` and friends go straight to larp's run.sh.
pub fn passthrough(p: &Paths, args: &[String]) -> i32 {
    match find_install(p) {
        Ok((exe, app)) => {
            game_env(p, &exe);
            let err = Command::new(app.join("linux/run.sh")).args(args).exec();
            eprintln!("gta6: {err}");
            1
        }
        Err(e) => {
            eprintln!("gta6: {e}");
            1
        }
    }
}

/// Asks systemd to start the supervisor. Returns at once.
pub fn start(p: &Paths, game_args: &[String]) -> Result<(), String> {
    if unit_state() != UnitState::Inactive {
        return Err("El juego ya está en marcha".into());
    }
    find_install(p).map_err(|e| format!("gta6: {e}"))?;
    let me = env::current_exe().map_err(|e| e.to_string())?;
    let _ = Command::new("systemctl")
        .args(["--user", "reset-failed", UNIT])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();

    let mut cmd = Command::new("systemd-run");
    cmd.args(["--user", "--quiet", "--collect", "--service-type=exec"])
        .arg(format!("--unit={UNIT}"))
        .arg("--description=GTA VI (larp)")
        // Stop sends SIGTERM only to the supervisor, which closes the game
        // gently and saves; systemd kills whatever is left after the timeout.
        .args(["-p", "KillMode=mixed", "-p", "TimeoutStopSec=300"])
        .arg(format!("--working-directory={}", p.home.display()));
    // The unit gets this shell's environment (Wayland, DBus, PATH, any
    // LARP_/VKD3D_ override), as when the game ran from the terminal.
    const SKIP: [&str; 9] =
        ["_", "PWD", "OLDPWD", "SHLVL", "COLUMNS", "LINES", "KITTY_WINDOW_ID", "KITTY_PID", "WINDOWID"];
    for (k, v) in env::vars() {
        if SKIP.contains(&k.as_str()) || v.contains('\n') || k.is_empty() {
            continue;
        }
        cmd.arg(format!("--setenv={k}={v}"));
    }
    cmd.arg(me).arg("supervise").args(game_args);
    let out = cmd.stdin(Stdio::null()).output().map_err(|e| format!("systemd-run: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(format!("systemd-run: {}", String::from_utf8_lossy(&out.stderr).trim()))
    }
}

pub fn stop() -> Result<(), String> {
    let ok = Command::new("systemctl")
        .args(["--user", "stop", "--no-block", UNIT])
        .stdin(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    if ok {
        Ok(())
    } else {
        Err("No se pudo parar el juego".into())
    }
}

/// Watches larp's achievements.txt while playing (larp rewrites it when a
/// percentage goes up) and notifies each achievement that reaches 100 %.
struct Trophies {
    path: PathBuf,
    defs: Vec<achievements::Def>,
    seen: achievements::Progress,
    mtime: Option<i64>,
    last: Instant,
}

impl Trophies {
    fn new(p: &Paths) -> Self {
        let path = p.title.join("achievements.txt");
        Trophies {
            seen: achievements::read(&path).unwrap_or_default(),
            mtime: util::mtime(&path),
            defs: achievements::defs(),
            last: Instant::now(),
            path,
        }
    }

    fn check(&mut self, log: &mut fs::File) {
        if self.last.elapsed() < Duration::from_secs(2) {
            return;
        }
        self.last = Instant::now();
        let mtime = util::mtime(&self.path);
        if mtime == self.mtime {
            return;
        }
        self.mtime = mtime;
        let Some(now) = achievements::read(&self.path) else { return };
        for d in achievements::newly_done(&self.seen, &now, &self.defs) {
            let _ = writeln!(log, "gta6: achievement unlocked: {} ({} G)", d.name, d.points);
            let _ = util::run_with_timeout(
                Command::new("notify-send").args([
                    "-a",
                    "GTA VI",
                    "-i",
                    "trophy-gold",
                    &format!("🏆 {}", d.name),
                    &format!("{} · {} G", d.desc, d.points),
                ]),
                Duration::from_secs(5),
            );
        }
        self.seen = now;
    }
}

static STOP: AtomicBool = AtomicBool::new(false);

extern "C" fn on_stop(_: libc::c_int) {
    STOP.store(true, Ordering::SeqCst);
}

fn catch_stop_signals() {
    for sig in [libc::SIGTERM, libc::SIGINT, libc::SIGHUP] {
        unsafe { libc::signal(sig, on_stop as extern "C" fn(libc::c_int) as libc::sighandler_t) };
    }
}

/// `gta6 run`: starts the game (or joins the running one) and stays in the
/// foreground until it ends. For Sunshine, which needs a command that lasts
/// as long as the game; quitting the stream stops the game gently.
pub fn run_attached(p: &Paths, args: &[String]) -> i32 {
    catch_stop_signals();
    if unit_state() == UnitState::Inactive {
        if let Err(e) = start(p, args) {
            eprintln!("{e}");
            return 1;
        }
        let t = Instant::now();
        while unit_state() == UnitState::Inactive && t.elapsed() < Duration::from_secs(10) {
            sleep(Duration::from_millis(250));
        }
    }
    let mut asked = false;
    while unit_state() != UnitState::Inactive {
        if STOP.load(Ordering::SeqCst) && !asked {
            let _ = stop();
            asked = true;
        }
        sleep(Duration::from_millis(500));
    }
    0
}

fn read_cmdline(pid: i32) -> String {
    fs::read(format!("/proc/{pid}/cmdline"))
        .map(|b| String::from_utf8_lossy(&b).replace('\0', " ").to_lowercase())
        .unwrap_or_default()
}

/// Every process in this unit's cgroup but the supervisor itself.
fn unit_pids() -> Vec<i32> {
    let me = std::process::id() as i32;
    let Ok(cg) = fs::read_to_string("/proc/self/cgroup") else { return vec![] };
    let Some(path) = cg.lines().find_map(|l| l.strip_prefix("0::")) else { return vec![] };
    fs::read_to_string(format!("/sys/fs/cgroup{path}/cgroup.procs"))
        .unwrap_or_default()
        .lines()
        .filter_map(|l| l.trim().parse().ok())
        .filter(|&pid| pid != me)
        .collect()
}

/// Asks Hyprland to close the game's window, like pressing its close
/// button, so larp can shut down on its own terms.
fn close_window(log: &mut fs::File) {
    let pids: Vec<i32> = unit_pids()
        .into_iter()
        .filter(|&pid| read_cmdline(pid).contains("game_scarlett_master"))
        .collect();
    let _ = writeln!(log, "gta6: closing the game window (pids {pids:?})");
    for pid in pids {
        let _ = util::run_with_timeout(
            Command::new("hyprctl").args(["dispatch", "closewindow", &format!("pid:{pid}")]),
            Duration::from_secs(5),
        );
    }
}

fn kill_all(group: i32, sig: libc::c_int) {
    unsafe {
        libc::killpg(group, sig);
        for pid in unit_pids() {
            libc::kill(pid, sig);
        }
    }
}

/// `gta6 supervise`: runs inside the systemd unit.
pub fn supervise(p: &Paths, args: &[String]) -> i32 {
    let _ = fs::create_dir_all(&p.state);
    util::clean_tmp(&p.state);
    // Waits if a "Guardar partida" is running in a menu right now.
    let _lock = match util::lock(&p.lock) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("gta6: lock: {e}");
            return 1;
        }
    };
    catch_stop_signals();

    // The previous session was cut off (power cut, kill -9): close it first.
    if save::read_session(p).is_some() {
        let mut sink = OpenOptions::new().create(true).append(true).open(&p.game_log).ok();
        let mut stderr = std::io::stderr();
        let out: &mut dyn Write = match sink.as_mut() {
            Some(f) => f,
            None => &mut stderr,
        };
        save::recover(p, out);
    }

    if p.game_log.exists() {
        let _ = fs::rename(&p.game_log, &p.prev_log);
    }
    let mut log = match OpenOptions::new().create(true).append(true).open(&p.game_log) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("gta6: {}: {e}", p.game_log.display());
            return 1;
        }
    };

    let (exe, app) = match find_install(p) {
        Ok(found) => found,
        Err(e) => {
            let _ = writeln!(log, "gta6: {e}");
            return 1;
        }
    };
    let start = util::now();
    let mut session = Session { start, larp_before: save::larp_seconds(p), phase: "preparing".into() };
    let _ = save::write_session(p, &session);
    let _ = writeln!(log, "gta6: starting at {}", util::fmt_short(start));
    game_env(p, &exe);
    prepare(p, &app, &mut log);

    let run_sh = app.join("linux/run.sh");
    let mut game_args: Vec<String> = vec!["--".into(), "--console".into(), "series-s".into()];
    game_args.extend(args.iter().filter(|a| a.as_str() != "--").cloned());
    let gamemode = Command::new("gamemoderun").arg("--version").stdout(Stdio::null()).stderr(Stdio::null()).status().is_ok();
    let mut cmd = if gamemode {
        let mut c = Command::new("gamemoderun");
        c.arg(&run_sh);
        c
    } else {
        Command::new(&run_sh)
    };
    cmd.args(&game_args)
        .stdin(Stdio::null())
        .stdout(log.try_clone().map(Stdio::from).unwrap_or(Stdio::null()))
        .stderr(log.try_clone().map(Stdio::from).unwrap_or(Stdio::null()))
        .process_group(0);

    let outcome = if STOP.load(Ordering::SeqCst) {
        "stopped".to_string()
    } else {
        match cmd.spawn() {
            Err(e) => {
                let _ = writeln!(log, "gta6: couldn't start larp: {e}");
                "error".to_string()
            }
            Ok(mut child) => {
                session.phase = "running".into();
                let _ = save::write_session(p, &session);
                // Tell Store (and the Mac) we're playing, without delaying
                // the game. Joined below so it can't land after the final
                // "not running" status.
                let publisher = {
                    let p = Paths::new();
                    std::thread::spawn(move || save::publish_status(&p, Some(start)))
                };
                let group = child.id() as i32;
                let mut trophies = Trophies::new(p);
                let mut stop_at: Option<Instant> = None;
                let mut termed = false;
                let status = loop {
                    match child.try_wait() {
                        Ok(Some(status)) => break Some(status),
                        Ok(None) => {}
                        Err(_) => break None,
                    }
                    trophies.check(&mut log);
                    if STOP.load(Ordering::SeqCst) && stop_at.is_none() {
                        stop_at = Some(Instant::now());
                        close_window(&mut log);
                    }
                    if let Some(t) = stop_at {
                        if t.elapsed() > GRACE && !termed {
                            let _ = writeln!(log, "gta6: the game didn't close, terminating it");
                            kill_all(group, libc::SIGTERM);
                            termed = true;
                        } else if t.elapsed() > GRACE + Duration::from_secs(10) {
                            kill_all(group, libc::SIGKILL);
                        }
                    }
                    sleep(Duration::from_millis(250));
                };
                let _ = publisher.join();
                match (stop_at.is_some(), status) {
                    (true, _) => "stopped".to_string(),
                    (false, Some(s)) if s.code() == Some(0) => "exit 0".to_string(),
                    (false, Some(s)) => match s.code() {
                        Some(c) => format!("exit {c}"),
                        None => format!("signal {}", s.signal().unwrap_or(0)),
                    },
                    (false, None) => "unknown".to_string(),
                }
            }
        }
    };
    let _ = writeln!(log, "gta6: game ended ({outcome})");
    let summary = save::finalize(p, &session, util::now(), &outcome, &mut log);
    let _ = writeln!(log, "gta6: {summary}");
    0
}
