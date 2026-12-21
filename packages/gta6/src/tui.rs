//! The centered menu.

use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::time::{Duration, Instant};

use crossterm::cursor::{Hide, MoveTo, Show};
use crossterm::event::{self, Event, KeyCode, KeyEventKind, KeyModifiers};
use crossterm::style::{Attribute, Color, Print, ResetColor, SetAttribute, SetForegroundColor};
use crossterm::terminal::{self, Clear, ClearType, EnterAlternateScreen, LeaveAlternateScreen};
use crossterm::{execute, queue};

use crate::game::{self, UnitState};
use crate::paths::{self, Paths};
use crate::save;
use crate::util;

/// What the menu shows, read again every second.
struct Status {
    unit: UnitState,
    session: Option<save::Session>,
    larp_total: i64,
    last: Option<save::Entry>,
    backup: Option<(i64, bool)>,
    owner: bool,
}

impl Status {
    fn load(p: &Paths) -> Self {
        let owner = paths::is_owner();
        let latest = save::backups(p).pop();
        let backup = latest.map(|file| {
            let name = file.file_name().unwrap_or_default().to_string_lossy().into_owned();
            let uploaded = save::upload_status(p).is_some_and(|s| s.ok && s.name == name);
            (util::mtime(&file).unwrap_or(0), uploaded)
        });
        Status {
            unit: game::unit_state(),
            session: save::read_session(p),
            larp_total: save::larp_seconds(p),
            last: save::read_playtime(p).pop(),
            backup,
            owner,
        }
    }

    fn saving(&self) -> bool {
        self.unit == UnitState::Stopping || self.session.as_ref().is_some_and(|s| s.phase == "saving")
    }
}

#[derive(Clone, Copy)]
enum Style {
    Title,
    Key,
    Info,
    Dim,
    Accent,
    Blank,
}

type Line = (Style, String, String);

fn option(key: &str, text: &str) -> Line {
    (Style::Key, key.to_string(), text.to_string())
}

fn text(style: Style, text: impl Into<String>) -> Line {
    (style, String::new(), text.into())
}

fn menu_lines(st: &Status, msg: Option<&str>) -> Vec<Line> {
    let mut lines = vec![text(Style::Title, "GTA VI"), text(Style::Blank, "")];
    match st.unit {
        UnitState::Inactive => {
            lines.push(option("1", "Jugar"));
            lines.push(option("2", "Jugar y cerrar terminal"));
            lines.push(option("3", "Guardar partida"));
            lines.push(option("4", "Ver logs en tiempo real"));
            lines.push(option("q", "Salir"));
        }
        _ => {
            let since = st.session.as_ref().map(|s| util::fmt_dur(util::now() - s.start));
            let state = if st.saving() {
                "● Guardando la partida…".to_string()
            } else {
                match &since {
                    Some(d) => format!("● Jugando · {d}"),
                    None => "● Arrancando…".to_string(),
                }
            };
            lines.push(text(Style::Accent, state));
            lines.push(text(Style::Blank, ""));
            if !st.saving() {
                lines.push(option("1", "Parar el juego"));
            }
            lines.push(option("2", "Pasar a segundo plano"));
            lines.push(option("3", "Ver logs en tiempo real"));
            lines.push(option("q", "Salir del menú"));
        }
    }
    lines.push(text(Style::Blank, ""));
    lines.push(text(Style::Info, format!("Horas: {}", util::fmt_dur(st.larp_total))));
    if let Some(e) = &st.last {
        let date = e.date.get(5..).map(|md| {
            let (m, d) = md.split_once('-').unwrap_or((md, ""));
            format!("{d}/{m}")
        });
        let shown = if e.larp > 0 { e.larp } else { e.wall };
        lines.push(text(
            Style::Dim,
            format!("Última sesión: {} {} · {}", date.unwrap_or_default(), e.start, util::fmt_dur(shown)),
        ));
    }
    match st.backup {
        Some((at, up)) => {
            let where_ = if !st.owner {
                "solo local"
            } else if up {
                "en el brain"
            } else {
                "sin subir"
            };
            lines.push(text(Style::Dim, format!("Último backup: {} · {where_}", util::fmt_short(at))));
        }
        None => lines.push(text(Style::Dim, "Sin backups todavía")),
    }
    if let Some(m) = msg {
        lines.push(text(Style::Blank, ""));
        lines.push(text(Style::Accent, m));
    }
    lines
}

fn width(s: &str) -> u16 {
    s.chars().count() as u16
}

fn draw(out: &mut impl Write, lines: &[Line]) -> io::Result<()> {
    let (cols, rows) = terminal::size()?;
    let w = lines
        .iter()
        .map(|(_, k, t)| if k.is_empty() { width(t) } else { width(t) + 4 })
        .max()
        .unwrap_or(0);
    let x = cols.saturating_sub(w) / 2;
    let y = rows.saturating_sub(lines.len() as u16) / 2;
    queue!(out, Clear(ClearType::All))?;
    for (i, (style, key, txt)) in lines.iter().enumerate() {
        let row = y + i as u16;
        match style {
            Style::Title => {
                let tx = cols.saturating_sub(width(txt)) / 2;
                queue!(out, MoveTo(tx, row), SetAttribute(Attribute::Bold), Print(txt), SetAttribute(Attribute::Reset))?;
            }
            Style::Key => {
                queue!(
                    out,
                    MoveTo(x, row),
                    SetForegroundColor(Color::Magenta),
                    SetAttribute(Attribute::Bold),
                    Print(format!("[{key}]")),
                    SetAttribute(Attribute::Reset),
                    ResetColor,
                    Print(format!(" {txt}"))
                )?;
            }
            Style::Info => {
                queue!(out, MoveTo(x, row), SetAttribute(Attribute::Bold), Print(txt), SetAttribute(Attribute::Reset))?;
            }
            Style::Dim => {
                queue!(out, MoveTo(x, row), SetAttribute(Attribute::Dim), Print(txt), SetAttribute(Attribute::Reset))?;
            }
            Style::Accent => {
                queue!(out, MoveTo(x, row), SetForegroundColor(Color::Cyan), Print(txt), ResetColor)?;
            }
            Style::Blank => {}
        }
    }
    out.flush()
}

/// Strips colors and control characters and keeps what a `\r` progress
/// line would show last.
fn clean(line: &str) -> String {
    let line = line.rsplit('\r').next().unwrap_or(line);
    let mut out = String::new();
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\x1b' {
            if chars.peek() == Some(&'[') {
                chars.next();
                for c in chars.by_ref() {
                    if ('\x40'..='\x7e').contains(&c) {
                        break;
                    }
                }
            } else {
                chars.next();
            }
        } else if c == '\t' {
            out.push_str("    ");
        } else if !c.is_control() {
            out.push(c);
        }
    }
    out
}

fn tail(path: &std::path::Path, n: usize) -> Vec<String> {
    let Ok(mut f) = File::open(path) else { return vec![] };
    let len = f.metadata().map(|m| m.len()).unwrap_or(0);
    let _ = f.seek(SeekFrom::Start(len.saturating_sub(256 * 1024)));
    let mut buf = Vec::new();
    let _ = f.read_to_end(&mut buf);
    let text = String::from_utf8_lossy(&buf);
    let lines: Vec<&str> = text.lines().collect();
    lines[lines.len().saturating_sub(n)..].iter().map(|l| clean(l)).collect()
}

/// Live view of the game's output (what the old command printed). Returns
/// on q / Esc.
fn logs(out: &mut impl Write, p: &Paths) -> io::Result<()> {
    let mut last_size = (u64::MAX, 0, 0);
    loop {
        let (cols, rows) = terminal::size()?;
        let len = std::fs::metadata(&p.game_log).map(|m| m.len()).unwrap_or(0);
        if (len, cols, rows) != last_size {
            last_size = (len, cols, rows);
            let body = rows.saturating_sub(2) as usize;
            let lines = tail(&p.game_log, body);
            queue!(out, Clear(ClearType::All), MoveTo(0, 0))?;
            queue!(
                out,
                SetAttribute(Attribute::Bold),
                Print("Logs del juego"),
                SetAttribute(Attribute::Reset),
                SetAttribute(Attribute::Dim),
                Print("  ·  q para volver"),
                SetAttribute(Attribute::Reset)
            )?;
            if lines.is_empty() {
                queue!(out, MoveTo(0, 2), SetAttribute(Attribute::Dim), Print("Todavía no hay logs."), SetAttribute(Attribute::Reset))?;
            }
            let start = rows.saturating_sub(lines.len() as u16);
            for (i, l) in lines.iter().enumerate() {
                let shown: String = l.chars().take(cols as usize).collect();
                queue!(out, MoveTo(0, start + i as u16), Print(shown))?;
            }
            out.flush()?;
        }
        if event::poll(Duration::from_millis(200))? {
            match event::read()? {
                Event::Key(k) if k.kind == KeyEventKind::Press => match k.code {
                    KeyCode::Char('q') | KeyCode::Esc | KeyCode::Backspace => return Ok(()),
                    KeyCode::Char('c') if k.modifiers.contains(KeyModifiers::CONTROL) => return Ok(()),
                    _ => {}
                },
                Event::Resize(..) => last_size = (u64::MAX, 0, 0),
                _ => {}
            }
        }
    }
}

enum Exit {
    Quit,
    CloseTerminal,
}

struct Screen;

impl Screen {
    fn enter() -> io::Result<Self> {
        terminal::enable_raw_mode()?;
        execute!(io::stdout(), EnterAlternateScreen, Hide)?;
        Ok(Screen)
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        let _ = execute!(io::stdout(), Show, LeaveAlternateScreen);
        let _ = terminal::disable_raw_mode();
    }
}

/// Closes the terminal window: kitty closes it when its shell exits, so
/// hang up the shell we were started from. If we weren't started from a
/// shell, exiting is enough.
fn close_terminal() {
    let ppid = unsafe { libc::getppid() };
    let comm = std::fs::read_to_string(format!("/proc/{ppid}/comm")).unwrap_or_default();
    if ppid > 1 && ["zsh", "bash", "fish", "sh", "nu"].contains(&comm.trim()) {
        unsafe { libc::kill(ppid, libc::SIGHUP) };
    }
}

fn busy(out: &mut impl Write, st: &Status, msg: &str) -> io::Result<()> {
    draw(out, &menu_lines(st, Some(msg)))
}

pub fn run(p: &Paths) -> i32 {
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let _ = execute!(io::stdout(), Show, LeaveAlternateScreen);
        let _ = terminal::disable_raw_mode();
        default_hook(info);
    }));
    match menu(p) {
        Ok(Exit::Quit) => 0,
        Ok(Exit::CloseTerminal) => {
            close_terminal();
            0
        }
        Err(e) => {
            eprintln!("gta6: {e}");
            1
        }
    }
}

fn menu(p: &Paths) -> io::Result<Exit> {
    let screen = Screen::enter()?;
    let mut out = io::stdout();
    let mut st = Status::load(p);
    let mut msg: Option<(String, Instant)> = None;
    let mut confirm_stop: Option<Instant> = None;

    // A session left open with no game running: the last run was cut off.
    if st.unit == UnitState::Inactive && st.session.is_some() {
        if let Ok(Some(_lock)) = util::try_lock(&p.lock) {
            busy(&mut out, &st, "Cerrando la sesión anterior, que se cortó…")?;
            let mut sink = io::sink();
            let summary = save::recover(p, &mut sink).unwrap_or_default();
            msg = Some((format!("Sesión anterior recuperada · {summary}"), Instant::now()));
            st = Status::load(p);
        }
    }

    let mut last_load = Instant::now();
    let mut last_drawn: Vec<String> = vec![];
    let mut last_size = (0, 0);
    loop {
        if last_load.elapsed() >= Duration::from_secs(1) {
            st = Status::load(p);
            last_load = Instant::now();
        }
        if msg.as_ref().is_some_and(|(_, t)| t.elapsed() > Duration::from_secs(8)) {
            msg = None;
        }
        if confirm_stop.is_some_and(|t| t.elapsed() > Duration::from_secs(3)) {
            confirm_stop = None;
            msg = None;
        }
        let lines = menu_lines(&st, msg.as_ref().map(|(m, _)| m.as_str()));
        let key: Vec<String> = lines.iter().map(|(_, k, t)| format!("{k}{t}")).collect();
        let size = terminal::size()?;
        if key != last_drawn || size != last_size {
            draw(&mut out, &lines)?;
            last_drawn = key;
            last_size = size;
        }

        if !event::poll(Duration::from_millis(250))? {
            continue;
        }
        let Event::Key(k) = event::read()? else { continue };
        if k.kind != KeyEventKind::Press {
            continue;
        }
        if k.code == KeyCode::Char('c') && k.modifiers.contains(KeyModifiers::CONTROL) {
            return Ok(Exit::Quit);
        }
        let mut say = |m: String| msg = Some((m, Instant::now()));
        match (st.unit, k.code) {
            (_, KeyCode::Char('q') | KeyCode::Esc) => return Ok(Exit::Quit),

            (UnitState::Inactive, KeyCode::Char(c @ ('1' | '2'))) => {
                match game::start(p, &[]) {
                    Ok(()) if c == '2' => {
                        drop(screen);
                        return Ok(Exit::CloseTerminal);
                    }
                    Ok(()) => say("Arrancando el juego…".into()),
                    Err(e) => say(e),
                }
                st = Status::load(p);
            }
            (UnitState::Inactive, KeyCode::Char('3')) => match util::try_lock(&p.lock) {
                Ok(Some(_lock)) => {
                    busy(&mut out, &st, "Guardando la partida…")?;
                    let summary = save::save_and_upload(p, &mut io::sink());
                    st = Status::load(p);
                    say(summary);
                }
                _ => say("Ya se está guardando la partida".into()),
            },
            (UnitState::Inactive, KeyCode::Char('4' | 'l')) => {
                logs(&mut out, p)?;
                last_drawn.clear();
            }

            (_, KeyCode::Char('1')) if !st.saving() => {
                if confirm_stop.is_some() {
                    confirm_stop = None;
                    match game::stop() {
                        Ok(()) => say("Cerrando el juego y guardando…".into()),
                        Err(e) => say(e),
                    }
                } else {
                    confirm_stop = Some(Instant::now());
                    say("Pulsa 1 otra vez para parar el juego".into());
                }
            }
            (_, KeyCode::Char('2')) => {
                drop(screen);
                return Ok(Exit::CloseTerminal);
            }
            (_, KeyCode::Char('3' | 'l')) => {
                logs(&mut out, p)?;
                last_drawn.clear();
            }
            _ => {}
        }
    }
}
