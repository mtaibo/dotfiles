//! gta6: a small terminal launcher for GTA VI on larp.
//!
//!   gta6              the menu
//!   gta6 horas        hours played and the last sessions
//!   gta6 save         back up the save now and upload it (Miguel only)
//!   gta6 play [args]  start the game in the background, no menu
//!   gta6 run [args]   start the game and wait for it (Sunshine)
//!   gta6 download     on a computer without the game: fetch the latest backup
//!   gta6 stop         close the game gently and save
//!   gta6 --zip-logs | --print-env | --dry-run   straight to larp's run.sh
//!   gta6 supervise    internal: what the systemd unit runs

mod achievements;
mod game;
mod paths;
mod remote;
mod save;
mod tui;
mod util;

use std::io::IsTerminal;

use game::UnitState;
use paths::Paths;

const USAGE: &str = "usage: gta6 [horas | save | play [args] | run [args] | stop | download | --zip-logs | --print-env | --dry-run]";

fn print_hours(p: &Paths) {
    let (total, entries, achievements) = if game::installed(p) {
        let line = save::achievement_progress(p).map(|a| achievements::fmt_summary(&achievements::summary(&a)));
        (save::larp_seconds(p), save::read_playtime(p), line)
    } else {
        let refreshed = remote::refresh(p);
        if let Err(e) = refreshed {
            eprintln!("gta6: {e}");
        }
        let r = remote::load(p);
        if !r.has_data() {
            if refreshed.is_err() {
                return;
            }
            println!("El sobremesa aún no ha publicado nada en Store: lo hará la próxima vez que juegues allí con el gta6 nuevo");
            return;
        }
        if let Some(since) = r.playing_since() {
            println!("● Jugando en el sobremesa desde {}", util::fmt_short(since));
        }
        let (total, line) = (r.total(), r.achievement_line());
        (total, r.entries, line)
    };
    println!("Horas (larp): {}", util::fmt_dur(total));
    if let Some(line) = achievements {
        println!("{line}");
    }
    if entries.is_empty() {
        return;
    }
    let wall: i64 = entries.iter().map(|e| e.wall).sum();
    println!("Sesiones: {} · {} con el juego abierto", entries.len(), util::fmt_dur(wall));
    println!();
    for e in &entries[entries.len().saturating_sub(10)..] {
        println!("  {}", save::fmt_entry(e));
    }
}

fn need_install(p: &Paths) -> bool {
    if game::installed(p) {
        return true;
    }
    eprintln!("gta6: este ordenador no tiene GTA VI instalado (prueba `gta6` o `gta6 horas`)");
    false
}

fn main() {
    unsafe { libc::tzset() };
    let args: Vec<String> = std::env::args().skip(1).collect();
    let p = Paths::new();
    let code = match args.first().map(String::as_str) {
        None if std::io::stdout().is_terminal() => {
            if game::installed(&p) {
                tui::run(&p)
            } else {
                tui::run_viewer(&p)
            }
        }
        None => {
            print_hours(&p);
            0
        }
        Some("supervise" | "save" | "play" | "run" | "stop" | "--zip-logs" | "--print-env" | "--dry-run")
            if !need_install(&p) =>
        {
            1
        }
        Some("download") => {
            let _ = remote::refresh(&p);
            println!("{}", remote::download_latest(&p, &remote::load(&p)));
            0
        }
        Some("supervise") => game::supervise(&p, &args[1..]),
        Some("horas" | "--horas") => {
            print_hours(&p);
            0
        }
        Some("save") => {
            if game::unit_state() != UnitState::Inactive {
                eprintln!("gta6: el juego está en marcha; se guardará al cerrarlo");
                1
            } else {
                match util::try_lock(&p.lock) {
                    Ok(Some(_lock)) => {
                        let out = &mut std::io::stdout();
                        let summary = save::recover(&p, out).unwrap_or_else(|| save::save_and_upload(&p, out));
                        println!("{summary}");
                        0
                    }
                    _ => {
                        eprintln!("gta6: ya se está guardando la partida");
                        1
                    }
                }
            }
        }
        Some("play") => match game::start(&p, &args[1..]) {
            Ok(()) => 0,
            Err(e) => {
                eprintln!("{e}");
                1
            }
        },
        Some("run") => game::run_attached(&p, &args[1..]),
        Some("stop") => match game::stop() {
            Ok(()) => 0,
            Err(e) => {
                eprintln!("{e}");
                1
            }
        },
        Some("--zip-logs" | "--print-env" | "--dry-run") => game::passthrough(&p, &args),
        Some("help" | "--help" | "-h") => {
            println!("{USAGE}");
            0
        }
        Some(_) => {
            eprintln!("{USAGE}");
            2
        }
    };
    std::process::exit(code);
}
