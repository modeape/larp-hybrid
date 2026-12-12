//! Lines for the console that cannot fail.
//!
//! The standard `println!` and `eprintln!` panic when the write fails: a
//! launcher that closed its end of the pipe, or a log file on a disk that
//! filled up (the pipeline cache grows by gigabytes). Most of our lines
//! are said from hooks the title calls, which cannot unwind, so that
//! panic ended the game (`failed printing to stdout`, then `panic in a
//! function that cannot unwind`). A line that cannot be written is not
//! worth the run: here it is dropped.
//!
//! The crates that run beside the title define `println!` and `eprintln!`
//! of their own over [`stdout`] and [`stderr`] (and `eprint!` over
//! [`stderr_text`], where the crash report uses it), so every line they
//! say goes through here. Two crates that do not depend on this one
//! (`larp-shader`, `larp-tracy`) define the same over `writeln!` directly.

use std::fmt::Arguments;
use std::io::Write;

/// `line` and a line end to `to`; a failure is dropped. Formatted
/// straight into `to`, with no text made first, as `println!` does: the
/// callers hold the stream's lock, so two threads' lines do not mix.
pub fn line(to: &mut impl Write, line: Arguments<'_>) {
    let _ = to.write_fmt(format_args!("{line}\n"));
}

/// `text` to `to`, with no line end; a failure is dropped.
pub fn text(to: &mut impl Write, text: Arguments<'_>) {
    let _ = to.write_fmt(text);
}

/// A line to the standard output, as `println!` writes it, without its
/// panic when the write fails.
pub fn stdout(line_: Arguments<'_>) {
    line(&mut std::io::stdout().lock(), line_);
}

/// A line to the standard error, as `eprintln!` writes it, without its
/// panic when the write fails.
pub fn stderr(line_: Arguments<'_>) {
    line(&mut std::io::stderr().lock(), line_);
}

/// Text to the standard error, as `eprint!` writes it, without its panic
/// when the write fails.
pub fn stderr_text(text_: Arguments<'_>) {
    text(&mut std::io::stderr().lock(), text_);
}

#[cfg(test)]
mod tests {
    use super::{line, text};
    use std::io::{Error, ErrorKind, Write};

    /// A pipe whose reader is gone, or a file on a full disk.
    struct Closed;

    impl Write for Closed {
        fn write(&mut self, _: &[u8]) -> std::io::Result<usize> {
            Err(Error::new(ErrorKind::BrokenPipe, "the pipe is being closed"))
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Err(Error::new(ErrorKind::BrokenPipe, "the pipe is being closed"))
        }
    }

    /// `writeln!(..).unwrap()`, what `println!` amounts to, panics on such
    /// a writer; a line said here is dropped and the caller goes on.
    #[test]
    fn a_line_that_cannot_be_written_is_dropped() {
        assert!(std::panic::catch_unwind(|| writeln!(Closed, "settings menu: {}", 1).unwrap()).is_err());
        line(&mut Closed, format_args!("settings menu: {}", 1));
        text(&mut Closed, format_args!("larp: unhandled exception {:#x}", 0xc000_0005u32));
    }

    /// A line goes out whole with its line end; text as it is.
    #[test]
    fn a_line_has_its_line_end_and_text_has_none() {
        let mut to = Vec::new();
        line(&mut to, format_args!("console        {}", "Series S"));
        line(&mut to, format_args!(""));
        text(&mut to, format_args!("  #{:<2} {}", 0, "larp.exe+0x10"));
        assert_eq!(String::from_utf8(to).unwrap(), "console        Series S\n\n  #0  larp.exe+0x10");
    }
}
