//! The static samplers met outside [`super::TITLE`] under Wine, kept beside
//! the cached blobs ([`FILE`], one line each, in the order first met), so
//! that the next start makes them in that order after the title's.
//!
//! A list may also hold the title's samplers, which [`super::every_run`]
//! passes over; lines that are not a sampler are skipped. Two runs may
//! share the folder: a run holds the file's lock while it reads or appends.
//! Only the first [`MAX_BYTES`] and [`MAX_SAMPLERS`] of a list are read,
//! and nothing is appended past them.

use std::collections::HashSet;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

use super::Words;

/// The list, beside the folders of cached blobs.
const FILE: &str = "static-samplers.txt";

/// The most of a list that is read. The lines written here are at most 90
/// bytes, so a list this long holds more than [`MAX_SAMPLERS`] samplers, or
/// lines that are not samplers.
const MAX_BYTES: u64 = 1 << 20;

/// The most samplers a list holds; those past it are not read.
const MAX_SAMPLERS: usize = 4096;

fn path() -> Option<PathBuf> {
    super::super::blobs::dir().map(|d| d.join(FILE))
}

/// The list's samplers, in its order: none without a pipeline cache folder
/// or a list.
pub(super) fn read() -> Vec<Words> {
    path().map(|p| read_list(&p)).unwrap_or_default()
}

/// Adds `samplers` at the end of the list; said where it cannot.
pub(super) fn append(samplers: &[Words]) {
    let text: String = samplers.iter().map(|w| line(w) + "\n").collect();
    let written = path()
        .ok_or_else(|| std::io::Error::other("no pipeline cache folder"))
        .and_then(|p| append_to(&p, &text));
    match written {
        Ok(()) => tracing::debug!(
            added = samplers.len(),
            "static samplers: new ones added to the list"
        ),
        Err(e) => {
            tracing::warn!(
                error = %e,
                "static samplers: the list was not written; they are placed anew at every start"
            )
        }
    }
}

/// The list at `path`, up to its caps (said where it is cut there): empty
/// where there is none yet, and said where it cannot be read. Waits for a
/// run appending to it; where the file cannot be locked it is read without
/// the lock, which at worst passes over a line being written.
fn read_list(path: &Path) -> Vec<Words> {
    let read = std::fs::File::open(path).and_then(|file| {
        let locked = file.lock_shared().inspect_err(
            |e| tracing::debug!(error = %e, "static samplers: the list is read without its lock"),
        );
        let read = capped(&file);
        if locked.is_ok() {
            // Closing the file releases the lock too, but not always at once.
            let _ = file.unlock();
        }
        read
    });
    match read {
        Ok(read) => {
            if read.over {
                tracing::warn!(
                    bytes = MAX_BYTES,
                    "static samplers: the list is over its size cap, only its start is read"
                );
            }
            let mut samplers = listed(&String::from_utf8_lossy(&read.bytes));
            if samplers.len() > MAX_SAMPLERS {
                tracing::warn!(
                    listed = samplers.len(),
                    cap = MAX_SAMPLERS,
                    "static samplers: the list holds more samplers than its cap, those past it are not read"
                );
                samplers.truncate(MAX_SAMPLERS);
            }
            samplers
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Vec::new(),
        Err(e) => {
            tracing::warn!(
                error = %e,
                "static samplers: the list was not read; the title's order alone"
            );
            Vec::new()
        }
    }
}

/// What [`capped`] read.
struct Capped {
    /// The file's first bytes, at most [`MAX_BYTES`].
    bytes: Vec<u8>,
    /// Whether the file holds more.
    over: bool,
}

/// The first [`MAX_BYTES`] of `file`, from where it is.
fn capped(file: &std::fs::File) -> std::io::Result<Capped> {
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1).read_to_end(&mut bytes)?;
    let over = bytes.len() as u64 > MAX_BYTES;
    bytes.truncate(MAX_BYTES as usize);
    Ok(Capped { bytes, over })
}

/// The samplers of the list's `text`, in its order; lines that are not a
/// sampler, and a last line without its end (cut short by a run killed
/// while it wrote, so possibly another sampler's prefix), are passed over.
fn listed(text: &str) -> Vec<Words> {
    text.split_inclusive('\n')
        .filter(|l| l.ends_with('\n'))
        .filter_map(parse)
        .collect()
}

/// Appends `text` (whole lines) to the file at `path`, in place of a last
/// line without its end: [`listed`] never reads that one, and the next
/// sampler must not be glued to it. Holds the file's lock throughout, so
/// that another run's append is neither cut nor overwritten, and passes over
/// a sampler already listed (another run may have listed it since this one
/// read the list) or met earlier in `text`. Appends nothing where the file
/// cannot be locked, or to a list the new samplers in `text` would take
/// past [`MAX_BYTES`] or [`MAX_SAMPLERS`].
fn append_to(path: &Path, text: &str) -> std::io::Result<()> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .open(path)?;
    file.lock()?;
    let appended = append_locked(&mut file, text);
    // Closing the file releases the lock too, but not always at once.
    if let Err(e) = file.unlock() {
        tracing::debug!(error = %e, "static samplers: the list was not unlocked before closing");
    }
    appended
}

/// [`append_to`]'s work, on the locked `file`.
fn append_locked(file: &mut std::fs::File, text: &str) -> std::io::Result<()> {
    let Capped { bytes: old, over } = capped(file)?;
    if over {
        return Err(std::io::Error::other(format!(
            "the list is over its size cap of {MAX_BYTES} bytes"
        )));
    }
    let had = listed(&String::from_utf8_lossy(&old));
    let before = had.len();
    let NewLines { text, count } = new_lines(had, text);
    if text.is_empty() {
        return Ok(());
    }
    if count > MAX_SAMPLERS {
        return Err(std::io::Error::other(format!(
            "the list holds {before} samplers, its cap is {MAX_SAMPLERS}"
        )));
    }
    let whole = old.iter().rposition(|&c| c == b'\n').map_or(0, |i| i + 1);
    if (whole + text.len()) as u64 > MAX_BYTES {
        return Err(std::io::Error::other(format!(
            "the list would pass its size cap of {MAX_BYTES} bytes"
        )));
    }
    file.set_len(whole as u64)?;
    file.seek(SeekFrom::Start(whole as u64))?;
    file.write_all(text.as_bytes())
}

/// What [`new_lines`] finds an append adds.
#[derive(Debug, PartialEq, Eq)]
struct NewLines {
    /// The lines to append, whole.
    text: String,
    /// How many samplers the list holds with them.
    count: usize,
}

/// The lines of `text` (whole lines) that an append adds to a list of
/// `had`: those that are not a sampler, and each sampler in neither `had`
/// nor earlier in `text`.
fn new_lines(had: Vec<Words>, text: &str) -> NewLines {
    let mut count = had.len();
    let mut seen: HashSet<Words> = had.into_iter().collect();
    let text = text
        .split_inclusive('\n')
        .filter(|l| match parse(l) {
            Some(w) => {
                let new = seen.insert(w);
                count += usize::from(new);
                new
            }
            None => true,
        })
        .collect();
    NewLines { text, count }
}

fn line(w: &Words) -> String {
    w.iter()
        .map(|v| format!("{v:x}"))
        .collect::<Vec<_>>()
        .join(" ")
}

fn parse(line: &str) -> Option<Words> {
    let mut words = [0u32; 10];
    let mut given = line.split_ascii_whitespace();
    for w in &mut words {
        *w = u32::from_str_radix(given.next()?, 16).ok()?;
    }
    given.next().is_none().then_some(words)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_reads_back_as_its_sampler() {
        let w: Words = [0x15, 3, 3, 3, 0, 1, 1, 0, 0, 0x4140_0000];
        assert_eq!(parse(&line(&w)), Some(w));
        assert_eq!(parse("15 3 3"), None);
        assert_eq!(parse("15 3 3 3 0 1 1 0 0 41400000 7"), None);
        assert_eq!(parse(""), None);
    }

    /// A sampler that differs from the others by its least LOD.
    fn w(n: u32) -> Words {
        [0x15, 3, 3, 3, 0, 1, 1, 0, n, 0x4140_0000]
    }

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("larp-samplers-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir.join(FILE)
    }

    #[test]
    fn the_list_reads_back_in_its_order_past_lines_that_are_not_samplers() {
        let text = format!(
            "{}\nnot a sampler\n{}\n{}\n15 3 3",
            line(&w(2)),
            line(&w(1)),
            line(&w(3))
        );
        assert_eq!(listed(&text), [w(2), w(1), w(3)]);
    }

    #[test]
    fn a_list_with_a_byte_that_is_not_text_keeps_its_samplers() {
        let path = scratch("bytes");
        std::fs::write(
            &path,
            [
                line(&w(1)).as_bytes(),
                b"\n\xff\n",
                line(&w(2)).as_bytes(),
                b"\n",
            ]
            .concat(),
        )
        .unwrap();
        assert_eq!(read_list(&path), [w(1), w(2)]);
        assert!(read_list(&path.with_extension("missing")).is_empty());
    }

    /// A last line cut short inside its last word still has ten words: it
    /// is no sampler, and an append replaces it.
    #[test]
    fn a_torn_last_line_is_not_read_and_an_append_replaces_it() {
        let path = scratch("torn");
        let torn = format!("{}\n15 3 3 3 0 1 1 0 0 4140", line(&w(1)));
        std::fs::write(&path, &torn).unwrap();
        assert_eq!(read_list(&path), [w(1)]);
        append_to(&path, &(line(&w(2)) + "\n")).unwrap();
        assert_eq!(read_list(&path), [w(1), w(2)]);
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            format!("{}\n{}\n", line(&w(1)), line(&w(2)))
        );
        // A torn line longer than what replaces it, and one with no line
        // before it, are cut, not overwritten in part.
        let long = "ffffffff ".repeat(9) + "fff";
        std::fs::write(&path, format!("{}\n{long}", line(&w(1)))).unwrap();
        append_to(&path, "1\n").unwrap();
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            format!("{}\n1\n", line(&w(1)))
        );
        std::fs::write(&path, &long).unwrap();
        append_to(&path, &(line(&w(2)) + "\n")).unwrap();
        assert_eq!(std::fs::read_to_string(&path).unwrap(), line(&w(2)) + "\n");
        // Control: a whole list gets no empty line.
        std::fs::write(&path, line(&w(1)) + "\n").unwrap();
        append_to(&path, &(line(&w(2)) + "\n")).unwrap();
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            format!("{}\n{}\n", line(&w(1)), line(&w(2)))
        );
    }

    /// Two runs appending at once, each through its own handle: every
    /// sampler either adds is in the list once.
    #[test]
    fn appends_from_two_handles_at_once_are_all_kept() {
        const EACH: u32 = 200;
        let path = scratch("two");
        let start = std::sync::Barrier::new(2);
        std::thread::scope(|s| {
            for first in [0, EACH] {
                let (path, start) = (&path, &start);
                s.spawn(move || {
                    start.wait();
                    for n in first..first + EACH {
                        append_to(path, &(line(&w(n)) + "\n")).unwrap();
                    }
                });
            }
        });
        let mut read = read_list(&path);
        assert_eq!(read.len(), 2 * EACH as usize);
        read.sort_by_key(|s| s[8]);
        assert_eq!(read, (0..2 * EACH).map(w).collect::<Vec<_>>());
    }

    /// An append keeps the lines that are not samplers and the samplers new
    /// to the list and to its own text, and counts the list's samplers as
    /// they are read, a sampler listed twice twice.
    #[test]
    fn new_lines_are_the_samplers_listed_nowhere_yet() {
        let text = format!(
            "{}\nnot a sampler\n{}\n{}\n{}\n",
            line(&w(2)),
            line(&w(3)),
            line(&w(3)),
            line(&w(4))
        );
        assert_eq!(
            new_lines(vec![w(1), w(1), w(2)], &text),
            NewLines {
                text: format!("not a sampler\n{}\n{}\n", line(&w(3)), line(&w(4))),
                count: 5
            }
        );
        assert_eq!(
            new_lines(vec![w(1)], ""),
            NewLines {
                text: String::new(),
                count: 1
            }
        );
    }

    /// A sampler another run listed since this one read the list is not
    /// listed again.
    #[test]
    fn a_sampler_listed_meanwhile_is_not_appended_again() {
        let path = scratch("again");
        append_to(&path, &(line(&w(1)) + "\n")).unwrap();
        append_to(&path, &format!("{}\n{}\n", line(&w(1)), line(&w(2)))).unwrap();
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            format!("{}\n{}\n", line(&w(1)), line(&w(2)))
        );
    }

    /// An append with nothing new, or a sampler twice, adds each sampler
    /// once; one with nothing new is no error, even past the sampler cap.
    #[test]
    fn an_append_adds_each_new_sampler_once_and_nothing_new_is_no_error() {
        let path = scratch("once");
        append_to(&path, &format!("{0}\n{1}\n{0}\n", line(&w(1)), line(&w(2)))).unwrap();
        assert_eq!(read_list(&path), [w(1), w(2)]);
        let full: String = (0..=MAX_SAMPLERS as u32)
            .map(|n| line(&w(n)) + "\n")
            .collect();
        std::fs::write(&path, &full).unwrap();
        append_to(&path, &(line(&w(7)) + "\n")).unwrap();
        assert_eq!(std::fs::read_to_string(&path).unwrap(), full);
    }

    /// A list read while another run appends to it is read once that one
    /// is done, not refused for its lock: the read started before the
    /// append's lines were written returns them all, and not before the
    /// lock is released.
    #[test]
    fn a_read_waits_for_an_append() {
        use std::sync::atomic::{AtomicBool, Ordering};
        const LINES: u32 = 200;
        let path = scratch("wait");
        std::fs::write(&path, line(&w(0)) + "\n").unwrap();
        let mut writer = std::fs::OpenOptions::new()
            .read(true)
            .append(true)
            .open(&path)
            .unwrap();
        writer.lock().unwrap();
        let read_done = AtomicBool::new(false);
        let (reading, started) = std::sync::mpsc::channel();
        std::thread::scope(|s| {
            let reader = s.spawn(|| {
                reading.send(()).unwrap();
                let read = read_list(&path);
                read_done.store(true, Ordering::SeqCst);
                read
            });
            started.recv().unwrap();
            // Each line its own write: a read the lock does not hold back
            // returns in the meantime, or misses some of them.
            for n in 1..=LINES {
                writer.write_all((line(&w(n)) + "\n").as_bytes()).unwrap();
            }
            assert!(
                !read_done.load(Ordering::SeqCst),
                "the read returned while the list was locked"
            );
            writer.unlock().unwrap();
            assert_eq!(
                reader.join().unwrap(),
                (0..=LINES).map(w).collect::<Vec<_>>()
            );
        });
    }

    /// A list over its size cap is read up to the cap, and nothing is
    /// appended to it.
    #[test]
    fn a_list_over_its_size_cap_reads_its_start_and_takes_no_more() {
        let path = scratch("bytes-cap");
        let junk = "not a sampler\n".repeat((MAX_BYTES as usize - 100) / 14);
        let start = format!("{}\n{junk}", line(&w(1)));
        assert!(start.len() as u64 <= MAX_BYTES);
        // A whole sampler line whose end is the first byte past the cap.
        let past = format!(
            "{}\n{}\n",
            "x".repeat(MAX_BYTES as usize - start.len() - line(&w(2)).len() - 1),
            line(&w(2))
        );
        assert_eq!((start.len() + past.len()) as u64, MAX_BYTES + 1);
        std::fs::write(&path, start.clone() + &past).unwrap();
        assert_eq!(read_list(&path), [w(1)]);
        assert!(append_to(&path, &(line(&w(3)) + "\n")).is_err());
        assert_eq!(std::fs::read_to_string(&path).unwrap(), start + &past);
        // A list the append would take past the cap takes nothing; one it
        // fills to the cap exactly takes it, and is read whole.
        let add = line(&w(3)) + "\n";
        let head = line(&w(2)) + "\n";
        let short = format!(
            "{head}{}\n",
            "y".repeat(MAX_BYTES as usize - head.len() - 1 - add.len())
        );
        let one_over = short.replacen('y', "yy", 1);
        std::fs::write(&path, &one_over).unwrap();
        assert!(append_to(&path, &add).is_err());
        assert_eq!(std::fs::read_to_string(&path).unwrap(), one_over);
        assert_eq!(read_list(&path), [w(2)]);
        std::fs::write(&path, &short).unwrap();
        append_to(&path, &add).unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().len(), MAX_BYTES);
        assert_eq!(read_list(&path), [w(2), w(3)]);
    }

    /// Only the first [`MAX_SAMPLERS`] of a list are read, and an append
    /// that would take it past them adds nothing.
    #[test]
    fn a_list_reads_and_takes_samplers_up_to_its_cap() {
        let path = scratch("samplers-cap");
        let text = |n: u32| -> String { (0..n).map(|n| line(&w(n)) + "\n").collect() };
        let cap = MAX_SAMPLERS as u32;
        std::fs::write(&path, text(cap + 2)).unwrap();
        assert_eq!(read_list(&path), (0..cap).map(w).collect::<Vec<_>>());
        std::fs::write(&path, text(cap - 1)).unwrap();
        let two = format!("{}\n{}\n", line(&w(cap - 1)), line(&w(cap)));
        assert!(append_to(&path, &two).is_err());
        assert_eq!(std::fs::read_to_string(&path).unwrap(), text(cap - 1));
        append_to(&path, &(line(&w(cap - 1)) + "\n")).unwrap();
        assert_eq!(read_list(&path).len(), MAX_SAMPLERS);
        assert!(append_to(&path, &(line(&w(cap)) + "\n")).is_err());
        assert_eq!(std::fs::read_to_string(&path).unwrap(), text(cap));
    }

    /// A list that holds the title's samplers too reads back for the order
    /// of every run: the title's samplers stay in the title's places.
    #[test]
    fn an_older_list_reads_into_the_title_then_its_others() {
        let path = scratch("older");
        let text: String = [super::super::TITLE[5], w(9), super::super::TITLE[0]]
            .iter()
            .map(|s| line(s) + "\n")
            .collect();
        std::fs::write(&path, text).unwrap();
        let order = super::super::every_run(&read_list(&path));
        assert_eq!(order, [&super::super::TITLE[..], &[w(9)]].concat());
    }
}
