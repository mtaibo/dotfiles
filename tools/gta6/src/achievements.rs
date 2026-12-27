//! Achievements: the game's list (bundled, data/achievements.tsv) joined
//! with larp's progress file (7952987A/achievements.txt: `<id>\t<percent>`,
//! the highest the game reported, written live while playing).

use std::collections::BTreeMap;
use std::fs;
use std::path::Path;

const LIST: &str = include_str!("../data/achievements.tsv");
/// "Vice Got a Price!": the all-achievements reward, not counted itself.
const FINAL_ID: u32 = 1000;

pub struct Def {
    pub id: u32,
    pub points: u32,
    pub secret: bool,
    pub rarity: f32,
    pub name: &'static str,
    pub desc: &'static str,
}

pub fn defs() -> Vec<Def> {
    LIST.lines()
        .filter(|l| !l.starts_with('#') && !l.trim().is_empty())
        .filter_map(|l| {
            let f: Vec<&str> = l.split('\t').collect();
            Some(Def {
                id: f.first()?.parse().ok()?,
                points: f.get(1)?.parse().ok()?,
                secret: *f.get(2)? == "1",
                rarity: f.get(3)?.parse().ok()?,
                name: f.get(4)?,
                desc: f.get(5)?,
            })
        })
        .collect()
}

/// Percent per achievement id.
pub type Progress = BTreeMap<u32, u8>;

pub fn read(path: &Path) -> Option<Progress> {
    let text = fs::read_to_string(path).ok()?;
    Some(
        text.lines()
            .filter(|l| !l.starts_with('#'))
            .filter_map(|l| {
                let mut f = l.split_whitespace();
                Some((f.next()?.parse().ok()?, f.next()?.parse::<u8>().ok()?.min(100)))
            })
            .collect(),
    )
}

pub struct Summary {
    pub done: usize,
    pub total: usize,
    pub points: u32,
    pub points_total: u32,
}

pub fn summary(progress: &Progress) -> Summary {
    let defs: Vec<Def> = defs().into_iter().filter(|d| d.id != FINAL_ID).collect();
    let done: Vec<&Def> = defs.iter().filter(|d| progress.get(&d.id) == Some(&100)).collect();
    Summary {
        done: done.len(),
        total: defs.len(),
        points: done.iter().map(|d| d.points).sum(),
        points_total: defs.iter().map(|d| d.points).sum(),
    }
}

pub fn fmt_summary(s: &Summary) -> String {
    format!("Logros: {}/{} · {}/{} G", s.done, s.total, s.points, s.points_total)
}

/// Achievements that reached 100 % between two readings, for notifications.
pub fn newly_done<'a>(before: &Progress, after: &Progress, defs: &'a [Def]) -> Vec<&'a Def> {
    defs.iter()
        .filter(|d| after.get(&d.id) == Some(&100) && before.get(&d.id) != Some(&100))
        .collect()
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Header,
    Done,
    Progress,
    Locked,
    Desc,
    Blank,
}

/// A row of the achievements screen: its kind, the left text and the right
/// text (points and rarity), plus a progress bar's percent.
pub struct Row {
    pub kind: Kind,
    pub left: String,
    pub right: String,
    pub percent: Option<u8>,
}

fn row(kind: Kind, left: impl Into<String>, right: impl Into<String>) -> Row {
    Row { kind, left: left.into(), right: right.into(), percent: None }
}

fn rarity(r: f32) -> String {
    let s = if r < 1.0 { format!("{r:.2}") } else { format!("{r:.1}") };
    format!("{} %", s.replace('.', ","))
}

/// The screen: completed, then in progress (closest first), then not
/// started. A secret one not started shows its name (Miguel wants to see
/// them) but hides its description, which names the story mission.
pub fn rows(progress: &Progress) -> Vec<Row> {
    let defs: Vec<Def> = defs().into_iter().filter(|d| d.id != FINAL_ID).collect();
    let pct = |d: &Def| progress.get(&d.id).copied().unwrap_or(0);
    let mut done: Vec<&Def> = defs.iter().filter(|d| pct(d) == 100).collect();
    let mut going: Vec<&Def> = defs.iter().filter(|d| (1..100).contains(&pct(d))).collect();
    let mut locked: Vec<&Def> = defs.iter().filter(|d| pct(d) == 0).collect();
    done.sort_by_key(|d| d.id);
    going.sort_by(|a, b| pct(b).cmp(&pct(a)).then(a.id.cmp(&b.id)));
    locked.sort_by_key(|d| (d.secret, d.id));

    let mut out = vec![];
    let section = |title: String, list: &[&Def], out: &mut Vec<Row>| {
        if list.is_empty() {
            return;
        }
        out.push(row(Kind::Header, title, ""));
        out.push(row(Kind::Blank, "", ""));
        for d in list {
            let p = pct(d);
            let right = format!("{} G · {}", d.points, rarity(d.rarity));
            if p == 0 && d.secret {
                out.push(row(Kind::Locked, format!("○ Logro secreto · {}", d.name), right));
                out.push(row(Kind::Desc, "  Descripción oculta hasta conseguirlo.", ""));
            } else {
                let (kind, mark) = match p {
                    100 => (Kind::Done, "✓"),
                    0 => (Kind::Locked, "○"),
                    _ => (Kind::Progress, "◐"),
                };
                let mut r = row(kind, format!("{mark} {}", d.name), right);
                if kind == Kind::Progress {
                    r.percent = Some(p);
                }
                out.push(r);
                out.push(row(Kind::Desc, format!("  {}", d.desc), ""));
            }
            out.push(row(Kind::Blank, "", ""));
        }
    };
    section(format!("Completados ({})", done.len()), &done, &mut out);
    section(format!("En progreso ({})", going.len()), &going, &mut out);
    section(format!("Sin empezar ({})", locked.len()), &locked, &mut out);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn list_is_complete() {
        let d = defs();
        assert_eq!(d.len(), 55);
        let total: u32 = d.iter().filter(|d| d.id != FINAL_ID).map(|d| d.points).sum();
        assert_eq!(total, 1000);
    }

    #[test]
    fn summary_counts_done_points() {
        let p: Progress = [(1, 100), (2, 100), (19, 100), (34, 82)].into_iter().collect();
        let s = summary(&p);
        assert_eq!((s.done, s.total, s.points, s.points_total), (3, 54, 35, 1000));
    }

    #[test]
    fn secret_not_started_hides_only_the_description() {
        let r = rows(&Progress::new());
        assert!(r.iter().any(|r| r.left == "○ Logro secreto · You Gotta Know When to Get Off"));
        assert!(!r.iter().any(|r| r.left.contains("Completa la misión final")));
        assert!(r.iter().any(|r| r.left.contains("Cunning Stunts")));
    }
}
