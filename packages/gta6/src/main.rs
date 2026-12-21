//! gta6: a small terminal launcher for GTA VI on larp.
//!
//!   gta6              the menu
//!   gta6 horas        hours played and the last sessions
//!   gta6 save         back up the save now and upload it (Miguel only)
//!   gta6 play [args]  start the game in the background, no menu
//!   gta6 run [args]   start the game and wait for it (Sunshine)
//!   gta6 stop         close the game gently and save
//!   gta6 --zip-logs | --print-env | --dry-run   straight to larp's run.sh
//!   gta6 supervise    internal: what the systemd unit runs

mod game;
mod paths;
mod save;
mod tui;
mod util;

use std::io::IsTerminal;

use game::UnitState;
use paths::Paths;

const USAGE: &str = "usage: gta6 [horas | save | play [args] | run [args] | stop | --zip-logs | --print-env | --dry-run]";

fn print_hours(p: &Paths) {
    println!("Horas (larp): {}", util::fmt_dur(save::larp_seconds(p)));
    let entries = save::read_playtime(p);
    if entries.is_empty() {
        return;
    }
    let wall: i64 = entries.iter().map(|e| e.wall).sum();
    println!("Sesiones: {} · {} con el juego abierto", entries.len(), util::fmt_dur(wall));
    println!();
    for e in &entries[entries.len().saturating_sub(10)..] {
        println!(
            "  {} {}  {:>12}  larp {:>12}  {}",
            e.date,
            e.start,
            util::fmt_dur(e.wall),
            util::fmt_dur(e.larp),
            e.end
        );
    }
}

fn main() {
    unsafe { libc::tzset() };
    let args: Vec<String> = std::env::args().skip(1).collect();
    let p = Paths::new();
    let code = match args.first().map(String::as_str) {
        None if std::io::stdout().is_terminal() => tui::run(&p),
        None => {
            print_hours(&p);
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
