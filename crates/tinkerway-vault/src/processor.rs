//! Single-pass `Note -> Node` conversion.
//!
//! Storage and UI talk to [`NoteProcessor`]. Swap the default for an LLM pass
//! later without changing `.tw` files or the tree index format.

use crate::error::VaultError;
use crate::note::Note;

/// Output of one conversion pass. Only the title is stored on the derived node;
/// the immutable source note keeps the original text.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProcessOutput {
    pub title: String,
}

/// Pluggable conversion. Implementations must be deterministic for the same note
/// unless they intentionally are not (e.g. a future LLM pass).
pub trait NoteProcessor: Send + Sync {
    fn process(&self, note: &Note) -> Result<ProcessOutput, VaultError>;
}

/// Fast default: collapse whitespace, normalize `YYYY-M-D` / `YYYY/M/D` dates,
/// then take a short title from the first non-empty line.
#[derive(Debug, Default, Clone, Copy)]
pub struct DefaultNoteProcessor;

impl NoteProcessor for DefaultNoteProcessor {
    fn process(&self, note: &Note) -> Result<ProcessOutput, VaultError> {
        Ok(ProcessOutput {
            title: title_from_normalized(&note.raw_text),
        })
    }
}

/// Title from the first line / first ~8 words of the body.
pub fn title_from_body(body: &str) -> String {
    let first_line = body.lines().next().unwrap_or("").trim();
    title_from_line(first_line)
}

fn title_from_normalized(raw: &str) -> String {
    let line = raw
        .lines()
        .map(str::trim)
        .find(|l| !l.is_empty())
        .unwrap_or("");
    let collapsed = collapse_ws(line);
    let dated = normalize_dates(&collapsed);
    title_from_line(&dated)
}

fn title_from_line(first_line: &str) -> String {
    if first_line.is_empty() {
        return "Untitled".into();
    }
    let words: Vec<&str> = first_line.split_whitespace().take(8).collect();
    let mut title = words.join(" ");
    if title.chars().count() > 60 {
        title = title.chars().take(57).collect::<String>() + "…";
    }
    if words.len() == 8 && first_line.split_whitespace().count() > 8 {
        title.push('…');
    }
    title
}

fn collapse_ws(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Turn `YYYY-M-D` or `YYYY/M/D` (month 1–12, day 1–31) into `YYYY-MM-DD`.
fn normalize_dates(s: &str) -> String {
    let chars: Vec<char> = s.chars().collect();
    let mut i = 0;
    let mut out = String::new();
    while i < chars.len() {
        if let Some((consumed, iso)) = match_ymd(&chars, i) {
            let before_ok = i == 0 || !chars[i - 1].is_ascii_digit();
            let after = i + consumed;
            let after_ok = after >= chars.len() || !chars[after].is_ascii_digit();
            if before_ok && after_ok {
                out.push_str(&iso);
                i += consumed;
                continue;
            }
        }
        out.push(chars[i]);
        i += 1;
    }
    out
}

fn match_ymd(chars: &[char], start: usize) -> Option<(usize, String)> {
    let (after_year, year) = take_digits(chars, start, 4, 4)?;
    if after_year >= chars.len() {
        return None;
    }
    let sep = chars[after_year];
    if sep != '-' && sep != '/' {
        return None;
    }
    let (after_month, month) = take_digits(chars, after_year + 1, 1, 2)?;
    if after_month >= chars.len() || chars[after_month] != sep {
        return None;
    }
    let (after_day, day) = take_digits(chars, after_month + 1, 1, 2)?;
    if !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }
    Some((after_day - start, format!("{year:04}-{month:02}-{day:02}")))
}

fn take_digits(chars: &[char], start: usize, min: usize, max: usize) -> Option<(usize, u32)> {
    let mut n = 0u32;
    let mut count = 0usize;
    let mut i = start;
    while i < chars.len() && chars[i].is_ascii_digit() && count < max {
        n = n * 10 + (chars[i] as u32 - '0' as u32);
        count += 1;
        i += 1;
    }
    if count < min {
        None
    } else {
        Some((i, n))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::note::NoteId;

    fn note(raw: &str) -> Note {
        Note {
            id: NoteId::generate(),
            raw_text: raw.into(),
            captured_at: 0,
        }
    }

    #[test]
    fn title_from_first_words() {
        assert_eq!(title_from_body("one two three"), "one two three");
        assert_eq!(title_from_body("a b c d e f g h i j"), "a b c d e f g h…");
        assert_eq!(title_from_body("   \n"), "Untitled");
    }

    #[test]
    fn default_is_deterministic() {
        let p = DefaultNoteProcessor;
        let n = note("  Plan   launch  2024-1-5  next\n\nbody");
        let a = p.process(&n).unwrap();
        let b = p.process(&n).unwrap();
        assert_eq!(a, b);
        assert_eq!(a.title, "Plan launch 2024-01-05 next");
    }

    #[test]
    fn skips_blank_leading_lines_and_collapses_space() {
        let title = DefaultNoteProcessor
            .process(&note("\n\n   Hello    world  \nmore"))
            .unwrap()
            .title;
        assert_eq!(title, "Hello world");
    }

    #[test]
    fn slash_dates_normalize_like_dashes() {
        let title = DefaultNoteProcessor
            .process(&note("Ship 2024/3/9 build"))
            .unwrap()
            .title;
        assert_eq!(title, "Ship 2024-03-09 build");
    }

    #[test]
    fn leaves_non_dates_alone() {
        let title = DefaultNoteProcessor
            .process(&note("Version 1.2.3 stays"))
            .unwrap()
            .title;
        assert_eq!(title, "Version 1.2.3 stays");
    }

    struct PrefixProcessor;

    impl NoteProcessor for PrefixProcessor {
        fn process(&self, note: &Note) -> Result<ProcessOutput, VaultError> {
            Ok(ProcessOutput {
                title: format!("P:{}", collapse_ws(note.raw_text.trim())),
            })
        }
    }

    #[test]
    fn custom_processor_can_replace_default() {
        let title = PrefixProcessor.process(&note("  hi there ")).unwrap().title;
        assert_eq!(title, "P:hi there");
    }
}
