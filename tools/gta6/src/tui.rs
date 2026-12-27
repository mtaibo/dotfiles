//! The centered menu.

use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::sync::mpsc;
use std::time::{Duration, Instant};

use crossterm::cursor::{Hide, MoveTo, Show};
use crossterm::event::{self, Event, KeyCode, KeyEventKind, KeyModifiers};
use crossterm::style::{Attribute, Color, Print, ResetColor, SetAttribute, SetForegroundColor};
use crossterm::terminal::{self, Clear, ClearType, EnterAlternateScreen, LeaveAlternateScreen};
use crossterm::{execute, queue};

use crate::achievements::{self, Kind};
use crate::game::{self, UnitState};
use crate::paths::{self, Paths};
use crate::remote;
use crate::save;
use crate::util;

/// What the menu shows, read again every second.
struct Status {
    unit: UnitState,
    session: Option<save::Session>,
    larp_total: i64,
    last: Option<save::Entry>,
    backup: Option<(i64, bool)>,
    achievements: Option<achievements::Progress>,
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
            achievements: save::achievement_progress(p),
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
            lines.push(option("5", "Logros"));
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
            lines.push(option("4", "Logros"));
            lines.push(option("q", "Salir del menú"));
        }
    }
    lines.push(text(Style::Blank, ""));
    lines.push(text(Style::Info, format!("Horas: {}", util::fmt_dur(st.larp_total))));
    if let Some(e) = &st.last {
        lines.push(last_session(e));
    }
    if let Some(a) = &st.achievements {
        lines.push(text(Style::Dim, achievements::fmt_summary(&achievements::summary(a))));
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

fn last_session(e: &save::Entry) -> Line {
    let date = e.date.get(5..).map(|md| {
        let (m, d) = md.split_once('-').unwrap_or((md, ""));
        format!("{d}/{m}")
    });
    let shown = if e.larp > 0 { e.larp } else { e.wall };
    text(
        Style::Dim,
        format!("Última sesión: {} {} · {}", date.unwrap_or_default(), e.start, util::fmt_dur(shown)),
    )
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

fn restore_on_panic() {
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let _ = execute!(io::stdout(), Show, LeaveAlternateScreen);
        let _ = terminal::disable_raw_mode();
        default_hook(info);
    }));
}

pub fn run(p: &Paths) -> i32 {
    restore_on_panic();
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
            (UnitState::Inactive, KeyCode::Char('5')) => {
                achievements_view(&mut out, &save::achievement_progress(p).unwrap_or_default())?;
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
            (_, KeyCode::Char('4')) => {
                achievements_view(&mut out, &save::achievement_progress(p).unwrap_or_default())?;
                last_drawn.clear();
            }
            _ => {}
        }
    }
}

/// A read-only page (the session table). Shows the last lines that fit;
/// returns on q / Esc.
fn page(out: &mut impl Write, title: &str, body: &[String]) -> io::Result<()> {
    let mut redraw = true;
    loop {
        if redraw {
            let (cols, rows) = terminal::size()?;
            let fit = rows.saturating_sub(2) as usize;
            let shown = &body[body.len().saturating_sub(fit)..];
            queue!(
                out,
                Clear(ClearType::All),
                MoveTo(0, 0),
                SetAttribute(Attribute::Bold),
                Print(title),
                SetAttribute(Attribute::Reset),
                SetAttribute(Attribute::Dim),
                Print("  ·  q para volver"),
                SetAttribute(Attribute::Reset)
            )?;
            for (i, l) in shown.iter().enumerate() {
                let l: String = l.chars().take(cols as usize).collect();
                queue!(out, MoveTo(0, 2 + i as u16), Print(l))?;
            }
            out.flush()?;
            redraw = false;
        }
        match event::read()? {
            Event::Key(k) if k.kind == KeyEventKind::Press => match k.code {
                KeyCode::Char('q') | KeyCode::Esc | KeyCode::Backspace => return Ok(()),
                KeyCode::Char('c') if k.modifiers.contains(KeyModifiers::CONTROL) => return Ok(()),
                _ => {}
            },
            Event::Resize(..) => redraw = true,
            _ => {}
        }
    }
}

fn viewer_lines(r: &remote::Remote, error: Option<&str>, moonlight: bool, msg: Option<&str>) -> Vec<Line> {
    let mut lines = vec![text(Style::Title, "GTA VI"), text(Style::Blank, "")];
    if let Some(since) = r.playing_since() {
        let state = if util::now() - since < 12 * 3600 {
            format!("● Jugando en el sobremesa desde {}", util::fmt_clock(since))
        } else {
            format!("● Jugando en el sobremesa desde {} (sin noticias)", util::fmt_short(since))
        };
        lines.push(text(Style::Accent, state));
        lines.push(text(Style::Blank, ""));
    }
    lines.push(option("1", "Ver sesiones"));
    lines.push(option("2", "Descargar última partida"));
    if moonlight {
        lines.push(option("3", "Jugar en remoto (Moonlight)"));
    }
    let (update, awards) = if moonlight { ("4", "5") } else { ("3", "4") };
    lines.push(option(update, "Actualizar"));
    lines.push(option(awards, "Logros"));
    lines.push(option("q", "Salir"));
    lines.push(text(Style::Blank, ""));
    if r.has_data() {
        lines.push(text(Style::Info, format!("Horas: {}", util::fmt_dur(r.total()))));
        if let Some(e) = r.entries.last() {
            lines.push(last_session(e));
        }
        if let Some(line) = r.achievement_line() {
            lines.push(text(Style::Dim, line));
        }
        match r.last_backup().and_then(backup_time) {
            Some(t) => lines.push(text(Style::Dim, format!("Último backup: {t}"))),
            None => lines.push(text(Style::Dim, "Sin backups en Store")),
        }
    } else if error.is_none() {
        lines.push(text(Style::Dim, "El sobremesa aún no ha publicado nada en Store:"));
        lines.push(text(Style::Dim, "lo hará la próxima vez que juegues allí con el gta6 nuevo"));
    }
    let fresh = match (error, r.updated()) {
        (None, Some(t)) => format!("Datos de Store · el sobremesa los subió el {}", util::fmt_short(t)),
        (Some(e), Some(t)) => format!("{e} · datos del {}", util::fmt_short(t)),
        (None, None) => "Conectado a Store".to_string(),
        (Some(e), None) => e.to_string(),
    };
    lines.push(text(Style::Dim, fresh));
    if let Some(m) = msg {
        lines.push(text(Style::Blank, ""));
        lines.push(text(Style::Accent, m));
    }
    lines
}

/// "gta6-save-20261221-170955.tar.gz" → "21/12 17:09".
fn backup_time(name: &str) -> Option<String> {
    let stamp = name.strip_prefix("gta6-save-")?.strip_suffix(".tar.gz")?;
    let (date, time) = stamp.split_once('-')?;
    if date.len() != 8 || time.len() < 4 {
        return None;
    }
    Some(format!("{}/{} {}:{}", &date[6..8], &date[4..6], &time[0..2], &time[2..4]))
}

pub fn run_viewer(p: &Paths) -> i32 {
    restore_on_panic();
    match viewer(p) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("gta6: {e}");
            1
        }
    }
}

/// What a background Store job sends back: why Store didn't answer, and a
/// message for the menu.
type JobResult = (Option<&'static str>, Option<String>);

/// Runs Store work on a thread so the menu keeps answering keys (q
/// included) while the CLI talks to Store.
fn spawn_job(tx: &mpsc::Sender<JobResult>, download: bool) {
    let tx = tx.clone();
    std::thread::spawn(move || {
        let p = Paths::new();
        let error = remote::refresh(&p).err();
        // The menu already shows the error.
        let msg = (download && error.is_none()).then(|| remote::download_latest(&p, &remote::load(&p)));
        let _ = tx.send((error, msg));
    });
}

fn viewer(p: &Paths) -> io::Result<()> {
    let _screen = Screen::enter()?;
    let mut out = io::stdout();
    let mut r = remote::load(p);
    let mut error = None;
    let moonlight = remote::has_moonlight();
    let (tx, rx) = mpsc::channel::<JobResult>();
    spawn_job(&tx, false);
    let mut busy: Option<&str> = Some("Actualizando desde Store…");
    let mut msg: Option<(String, Instant)> = None;
    let mut last_drawn: Vec<String> = vec![];
    let mut last_size = (0, 0);
    loop {
        if let Ok((e, m)) = rx.try_recv() {
            error = e;
            r = remote::load(p);
            busy = None;
            msg = m.map(|m| (m, Instant::now()));
        }
        if msg.as_ref().is_some_and(|(_, t)| t.elapsed() > Duration::from_secs(8)) {
            msg = None;
        }
        let shown = busy.map(str::to_string).or_else(|| msg.as_ref().map(|(m, _)| m.clone()));
        let lines = viewer_lines(&r, error, moonlight, shown.as_deref());
        let key: Vec<String> = lines.iter().map(|(_, k, t)| format!("{k}{t}")).collect();
        let size = terminal::size()?;
        if key != last_drawn || size != last_size {
            draw(&mut out, &lines)?;
            last_drawn = key;
            last_size = size;
        }
        if !event::poll(Duration::from_millis(100))? {
            continue;
        }
        let Event::Key(k) = event::read()? else { continue };
        if k.kind != KeyEventKind::Press {
            continue;
        }
        if k.code == KeyCode::Char('c') && k.modifiers.contains(KeyModifiers::CONTROL) {
            return Ok(());
        }
        // Without Moonlight the options after it move up one number.
        let code = match k.code {
            KeyCode::Char('3') if !moonlight => KeyCode::Char('4'),
            KeyCode::Char('4') if !moonlight => KeyCode::Char('5'),
            KeyCode::Char('5') if !moonlight => KeyCode::Null,
            code => code,
        };
        match code {
            KeyCode::Char('q') | KeyCode::Esc => return Ok(()),
            KeyCode::Char('1') => {
                let mut body: Vec<String> = r.entries.iter().map(save::fmt_entry).collect();
                if body.is_empty() {
                    body.push("Todavía no hay sesiones.".into());
                }
                page(&mut out, "Sesiones", &body)?;
                last_drawn.clear();
            }
            KeyCode::Char(c @ ('2' | '4')) if busy.is_none() => {
                spawn_job(&tx, c == '2');
                busy = Some(if c == '2' { "Descargando la última partida…" } else { "Actualizando desde Store…" });
                msg = None;
            }
            KeyCode::Char('5') => {
                achievements_view(&mut out, &r.progress.clone().unwrap_or_default())?;
                last_drawn.clear();
            }
            KeyCode::Char('3') => {
                let m = match remote::moonlight() {
                    Ok(()) => format!("Abriendo Moonlight · {}", remote::MOONLIGHT_APP),
                    Err(e) => e,
                };
                msg = Some((m, Instant::now()));
            }
            _ => {}
        }
    }
}

fn bar(percent: u8, cells: usize) -> String {
    let full = (percent as usize * cells + 50) / 100;
    format!("{}{}", "█".repeat(full), "░".repeat(cells - full.min(cells)))
}

fn cut(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        let mut t: String = s.chars().take(max.saturating_sub(1)).collect();
        t.push('…');
        t
    }
}

/// The achievements screen: a summary and every achievement with a short
/// description under its name. Scrolls with the arrows, j/k, PgUp/PgDn.
fn achievements_view(out: &mut impl Write, progress: &achievements::Progress) -> io::Result<()> {
    let rows = achievements::rows(progress);
    let s = achievements::summary(progress);
    let summary = format!("{}/{} · {}/{} G", s.done, s.total, s.points, s.points_total);
    // Points and rarity right-aligned in one column, so the bars line up.
    let col = rows.iter().map(|r| r.right.chars().count()).max().unwrap_or(0);
    let mut top = 0usize;
    loop {
        let (cols, height) = terminal::size()?;
        let body = height.saturating_sub(4) as usize;
        let max_top = rows.len().saturating_sub(body);
        top = top.min(max_top);
        let w = (cols as usize).min(78);
        let x = (cols as usize - w) / 2;

        queue!(out, Clear(ClearType::All), MoveTo(x as u16, 0))?;
        queue!(out, SetAttribute(Attribute::Bold), Print("Logros"), SetAttribute(Attribute::Reset))?;
        queue!(out, Print("  "), SetForegroundColor(Color::Cyan), Print(&summary), ResetColor)?;
        let hint = "↑↓ mover · q volver";
        let hx = (x + w).saturating_sub(hint.chars().count());
        if hx > x + 10 + summary.chars().count() {
            queue!(out, MoveTo(hx as u16, 0), SetAttribute(Attribute::Dim), Print(hint), SetAttribute(Attribute::Reset))?;
        }

        for (i, r) in rows.iter().skip(top).take(body).enumerate() {
            let y = (2 + i) as u16;
            let points = format!("{:>col$}", r.right);
            let right = match r.percent {
                Some(p) => format!("{} {p:>3} %   {points}", bar(p, 10)),
                None if r.right.is_empty() => String::new(),
                None => points.clone(),
            };
            let right_w = right.chars().count();
            let left = cut(&r.left, w.saturating_sub(right_w + 2));
            queue!(out, MoveTo(x as u16, y))?;
            match r.kind {
                Kind::Header => queue!(
                    out,
                    SetForegroundColor(Color::Magenta),
                    SetAttribute(Attribute::Bold),
                    Print(&left),
                    SetAttribute(Attribute::Reset),
                    ResetColor
                )?,
                Kind::Done => queue!(out, SetForegroundColor(Color::Green), Print(&left), ResetColor)?,
                Kind::Progress => queue!(out, SetForegroundColor(Color::Cyan), Print(&left), ResetColor)?,
                Kind::Locked => queue!(out, Print(&left))?,
                Kind::Desc => queue!(out, SetAttribute(Attribute::Dim), Print(&left), SetAttribute(Attribute::Reset))?,
                Kind::Blank => {}
            }
            if !right.is_empty() {
                let rx = (x + w).saturating_sub(right_w) as u16;
                queue!(out, MoveTo(rx, y))?;
                if let Some(p) = r.percent {
                    let b = bar(p, 10);
                    queue!(
                        out,
                        SetForegroundColor(Color::Cyan),
                        Print(&b),
                        Print(format!(" {p:>3} %")),
                        ResetColor,
                        SetAttribute(Attribute::Dim),
                        Print(format!("   {points}")),
                        SetAttribute(Attribute::Reset)
                    )?;
                } else {
                    queue!(out, SetAttribute(Attribute::Dim), Print(&right), SetAttribute(Attribute::Reset))?;
                }
            }
        }
        if top < max_top {
            let more = "▼ más abajo";
            queue!(out, MoveTo(x as u16, height.saturating_sub(1)), SetAttribute(Attribute::Dim), Print(more), SetAttribute(Attribute::Reset))?;
        }
        out.flush()?;

        match event::read()? {
            Event::Key(k) if k.kind == KeyEventKind::Press => match k.code {
                KeyCode::Char('q') | KeyCode::Esc | KeyCode::Backspace => return Ok(()),
                KeyCode::Char('c') if k.modifiers.contains(KeyModifiers::CONTROL) => return Ok(()),
                KeyCode::Up | KeyCode::Char('k') => top = top.saturating_sub(1),
                KeyCode::Down | KeyCode::Char('j') => top = (top + 1).min(max_top),
                KeyCode::PageUp => top = top.saturating_sub(body),
                KeyCode::PageDown | KeyCode::Char(' ') => top = (top + body).min(max_top),
                KeyCode::Home | KeyCode::Char('g') => top = 0,
                KeyCode::End | KeyCode::Char('G') => top = max_top,
                _ => {}
            },
            _ => {}
        }
    }
}
