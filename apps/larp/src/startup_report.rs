//! Read one launcher log and report startup milestones without running the title.

use std::borrow::Cow;
use std::fmt::Write as _;
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use anyhow::{Context, Result, bail, ensure};

const MAX_LOG_BYTES: u64 = 64 * 1024 * 1024;
const MARKERS: [(&str, &str); 4] = [
    (
        "D3D12 device ready",
        "larp_gpu::host: host device: D3D12 device made",
    ),
    (
        "Earlier pipelines queued",
        "larp_gpu::pipeline::make: pipelines: those of the title's creations in earlier runs are queued",
    ),
    (
        "Menu input released",
        "larp_gpu::pipeline::make: pipelines: every queued one is made, the title gets its input",
    ),
    (
        "Title render phases ready",
        "larp_gpu::pipeline::make: pipelines: the title's render phases are built",
    ),
];

pub(crate) fn run(log: Option<PathBuf>) -> Result<()> {
    let path = match log {
        Some(path) => path,
        None => {
            let cwd = std::env::current_dir().context("locating the current folder")?;
            let exe = std::env::current_exe().context("locating larp.exe")?;
            find_log(&cwd, exe.parent().unwrap_or(&cwd)).context(
                "No logs/play.log found in the current folder, beside the executable or at the package root. Use --log FILE for a custom location.",
            )?
        }
    };
    eprintln!("Reading {}", path.display());
    let mut bytes = Vec::new();
    File::open(&path)
        .context("opening startup log")?
        .take(MAX_LOG_BYTES + 1)
        .read_to_end(&mut bytes)
        .context("reading startup log")?;
    ensure!(
        bytes.len() as u64 <= MAX_LOG_BYTES,
        "startup log is larger than 64 MiB"
    );
    print!("{}", summarize(&crate::ziplogs::decode_text(&bytes))?);
    Ok(())
}

fn find_log(cwd: &Path, bin: &Path) -> Option<PathBuf> {
    let root = bin
        .file_name()
        .is_some_and(|name| name.eq_ignore_ascii_case("bin"))
        .then(|| bin.parent())
        .flatten();
    [root, Some(bin), Some(cwd)]
        .into_iter()
        .flatten()
        .filter_map(|dir| {
            let path = dir.join("logs/play.log");
            let meta = fs::metadata(&path).ok()?;
            meta.is_file()
                .then(|| (meta.modified().unwrap_or(UNIX_EPOCH), path))
        })
        .max_by_key(|(modified, _)| *modified)
        .map(|(_, path)| path)
}

/// The default tracing timestamp is UTC. Convert it to milliseconds on a common day axis.
fn timestamp(s: &str) -> Option<u64> {
    let (date, time) = s.strip_suffix('Z')?.split_once('T')?;
    let (year, rest) = date.split_once('-')?;
    let (month, day) = rest.split_once('-')?;
    let (hour, rest) = time.split_once(':')?;
    let (minute, seconds) = rest.split_once(':')?;
    let (second, fraction) = seconds.split_once('.').unwrap_or((seconds, ""));
    let number = |part: &str, width| {
        (part.len() == width && part.bytes().all(|b| b.is_ascii_digit()))
            .then(|| part.parse::<u64>().ok())
            .flatten()
    };
    let year = number(year, 4)?;
    let month = number(month, 2)?;
    let day = number(day, 2)?;
    let hour = number(hour, 2)?;
    let minute = number(minute, 2)?;
    let second = number(second, 2)?;
    let leap = year.is_multiple_of(4) && (!year.is_multiple_of(100) || year.is_multiple_of(400));
    let months = [
        31,
        28 + u64::from(leap),
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    ];
    let month = usize::try_from(month.checked_sub(1)?).ok()?;
    if !(1..=*months.get(month)?).contains(&day) || hour > 23 || minute > 59 || second > 59 {
        return None;
    }
    let y = year.checked_sub(1)?;
    let days = y * 365 + y / 4 - y / 100 + y / 400 + months[..month].iter().sum::<u64>() + day - 1;
    if !fraction.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let ms = fraction
        .bytes()
        .chain([b'0'; 3])
        .take(3)
        .fold(0, |n, b| n * 10 + u64::from(b - b'0'));
    Some(((days * 24 + hour) * 3600 + minute * 60 + second) * 1000 + ms)
}

fn uncolor(line: &str) -> Cow<'_, str> {
    if !line.contains("\x1b[") {
        return Cow::Borrowed(line);
    }
    let mut pieces = line.split("\x1b[");
    let mut clean = pieces.next().unwrap_or_default().to_owned();
    for piece in pieces {
        let len = piece
            .bytes()
            .take_while(|b| b.is_ascii_digit() || *b == b';')
            .count();
        if let Some(after) = piece[len..].strip_prefix('m') {
            clean.push_str(after);
        } else {
            clean.push_str("\x1b[");
            clean.push_str(piece);
        }
    }
    Cow::Owned(clean)
}

fn count(message: &str, key: &str) -> Option<u64> {
    message.split_ascii_whitespace().find_map(|field| {
        let (name, value) = field.split_once('=')?;
        (name == key).then(|| value.parse().ok()).flatten()
    })
}

/// Whether a word of `text` holds an `@` (an address such as `name@host`).
/// A lone `@` is not one: Intel brand strings say `CPU @ 2.20GHz`.
fn has_address(text: &str) -> bool {
    text.split_whitespace()
        .any(|word| word != "@" && word.contains('@'))
}

const SYSTEM_FIELDS: [(&str, &str); 6] = [
    ("larp           ", "Build"),
    ("os             ", "Runtime"),
    ("console        ", "Profile"),
    ("cpu            ", "CPU"),
    ("gpu            ", "GPU"),
    ("memory         ", "Memory"),
];
const CACHE_FIELDS: [(&str, &str); 4] = [
    ("loaded_with_blob", "Blobs loaded"),
    (
        "skipped_with_blob",
        "Pipelines skipped (blob already on disk)",
    ),
    ("created_without_blob", "Pipelines made without a blob"),
    ("shader_cache_misses", "Shader cache misses"),
];
// Like the capture tool's world-frame heuristic, not evidence that pixels were visible.
const SCENE_DRAWS: u64 = 500;

struct SceneSample {
    fps: f64,
    draws: u64,
    gpu_busy: Option<u8>,
}

fn scene_sample(message: &str) -> Option<SceneSample> {
    let message = message.strip_prefix("larp_gpu::host: ")?;
    let (fps, rest) = message.split_once(" fps, ")?;
    let (before_draws, _) = rest.split_once(" draws/frame;")?;
    let draws = before_draws
        .split_ascii_whitespace()
        .next_back()?
        .parse()
        .ok()?;
    let fps: f64 = fps.parse().ok()?;
    if draws < SCENE_DRAWS || !fps.is_finite() || fps <= 0.0 {
        return None;
    }
    let gpu_busy = message
        .split_once("; the card about ")
        .and_then(|(_, tail)| tail.strip_suffix("% busy"))
        .and_then(|percent| percent.parse::<u8>().ok())
        .filter(|&percent| percent <= 100);
    Some(SceneSample {
        fps,
        draws,
        gpu_busy,
    })
}

fn summarize(log: &str) -> Result<String> {
    let mut system: [Option<String>; SYSTEM_FIELDS.len()] = Default::default();
    let mut scene = None;
    let mut exit = None;
    let mut device_lost = false;
    let mut first = None;
    let mut events = [None; MARKERS.len()];
    let mut fields = [None; CACHE_FIELDS.len()];
    let mut render_wait = None;
    for raw in log.lines() {
        let line = uncolor(raw);
        let Some((at, rest)) = line
            .split_once(' ')
            .and_then(|(utc, rest)| Some((timestamp(utc)?, rest)))
        else {
            for ((prefix, _), value) in SYSTEM_FIELDS.into_iter().zip(&mut system) {
                if let Some(text) = line.strip_prefix(prefix).map(str::trim) {
                    if !text.is_empty()
                        && !text.contains(['/', '\\'])
                        && !has_address(text)
                        && !text.chars().any(char::is_control)
                    {
                        value.get_or_insert_with(|| text.to_owned());
                    }
                    break;
                }
            }
            if let Some(code) = line
                .strip_prefix("title exited with ")
                .map(str::trim)
                // `run` prints the `u32` code; older logs may hold it signed.
                .and_then(|code| {
                    code.parse::<u32>()
                        .map(|code| code as i32)
                        .or_else(|_| code.parse::<i32>())
                        .ok()
                })
            {
                exit = Some(code);
            }
            continue;
        };
        first.get_or_insert(at);
        if rest.trim_start().starts_with("ERROR larp_gpu::host: ")
            && (rest.contains("host GPU device removed") || rest.contains("; device removed: "))
        {
            device_lost = true;
        }
        let Some(message) = rest.trim_start().strip_prefix("INFO ") else {
            continue;
        };
        if scene.is_none() && events[3].is_some_and(|render| at >= render) {
            scene = scene_sample(message).map(|sample| (at, sample));
        }
        let Some(index) = MARKERS
            .iter()
            .position(|(_, prefix)| message.starts_with(prefix))
        else {
            continue;
        };
        if events[index].is_some() {
            ensure!(
                index == 3,
                "repeated startup marker; use a log from one launch"
            );
            continue;
        }
        events[index] = Some(at);
        if index == 2 {
            fields = CACHE_FIELDS.map(|(key, _)| count(message, key));
        } else if index == 3 {
            render_wait = count(message, "ms");
        }
    }
    let Some(last) = events.iter().rposition(Option::is_some) else {
        bail!("no timestamped LARP startup markers found (use a launcher log with INFO messages)");
    };
    let first = first.context("no timestamped lines")?;
    let secs = |end: u64, start: u64| (end - start) as f64 / 1000.0;
    let mut lines = String::from("LARP Startup Report\n");
    if system.iter().any(Option::is_some) {
        lines.push_str("\nSystem\n");
        for ((_, label), value) in SYSTEM_FIELDS.into_iter().zip(system) {
            if let Some(value) = value {
                let _ = writeln!(lines, "  {label:8} {value}");
            }
        }
    }
    lines.push_str("\nStartup\n");
    let mut previous = first;
    for ((label, _), at) in MARKERS.into_iter().zip(events) {
        if let Some(at) = at {
            ensure!(at >= previous, "startup timestamps are out of order");
            previous = at;
            let _ = writeln!(lines, "  {label:35} +{:.2} s", secs(at, first));
        }
    }
    if let Some((at, _)) = &scene {
        let _ = writeln!(
            lines,
            "  {:35} +{:.2} s",
            "First 3D activity observed",
            secs(*at, first)
        );
    }
    if events[2].is_some() || render_wait.is_some() {
        lines.push_str("\nPipeline cache\n");
        if let [_, Some(queued), Some(input), _] = events {
            let _ = writeln!(
                lines,
                "  Earlier pipelines queued to menu input release: {:.2} s",
                secs(input, queued)
            );
        }
        for ((_, label), value) in CACHE_FIELDS.into_iter().zip(fields) {
            if let Some(value) = value {
                let _ = writeln!(lines, "  {label}: {value}");
            }
        }
        if let Some(ms) = render_wait {
            let _ = writeln!(lines, "  Pipeline wait during render setup: {ms} ms");
        }
    }
    if let Some((_, sample)) = &scene {
        let _ = write!(
            lines,
            "\nFirst 3D sample\n  {:.1} FPS | {} draws/frame",
            sample.fps, sample.draws
        );
        if let Some(busy) = sample.gpu_busy {
            let _ = write!(lines, " | ~{busy}% GPU busy (estimated)");
        }
        lines.push('\n');
    }
    lines.push_str("\nSummary\n");
    if scene.is_some() {
        lines.push_str("  3D rendering activity was observed.\n");
    } else {
        let _ = writeln!(
            lines,
            "  Last startup marker observed: {}.",
            MARKERS[last].0
        );
        lines.push_str(if events[3].is_none() {
            "  Render phases were not observed; first 3D activity not determined.\n"
        } else {
            "  No qualifying 3D sample after render setup.\n"
        });
    }
    if fields[2] == Some(0) && fields[3] == Some(0) {
        lines.push_str("  No pipelines were made without a blob and no shader cache misses were reported before input release.\n");
    }
    if render_wait == Some(0) {
        lines.push_str("  No pipeline wait was recorded during render setup.\n");
    }
    if let [_, _, Some(input), Some(render)] = events {
        let _ = writeln!(
            lines,
            "  The {:.2} s from input release to render setup may include time in the menu.",
            secs(render, input)
        );
    }
    if device_lost {
        lines.push_str("  GPU device removal was recorded.\n");
    }
    if let Some(exit) = exit {
        let _ = writeln!(lines, "  Title exit code: {exit}.");
    }
    lines.push_str("\nTimes are relative to the first timestamped log line.\nThe first 3D sample (500+ draws/frame after render setup) is not the exact first visible world frame.\n");
    Ok(lines)
}

#[cfg(test)]
mod tests {
    use super::*;

    const LOG: &str = concat!(
        "2026-12-08T11:46:21.180225Z INFO larp::mods: C:\\Users\\private\\winmm.dll\r\n",
        "2026-12-08T11:46:22.100225Z INFO larp_gpu::host: host device: D3D12 device made\r\n",
        "\x1b[2m2026-12-08T11:46:23.317866Z\x1b[0m \x1b[32m INFO\x1b[0m \x1b[2mlarp_gpu::pipeline::make\x1b[0m: pipelines: those of the title's creations in earlier runs are queued queued=88599\r\n",
        "2026-12-08T12:04:57.590264Z INFO larp_gpu::pipeline::make: pipelines: every queued one is made, the title gets its input created_without_blob=90274 shader_cache_misses=0\r\n",
        "2026-12-08T12:05:20.548661Z INFO larp_gpu::pipeline::make: pipelines: the title's render phases are built, it was held until every queued pipeline was made ms=0\r\n",
    );

    #[test]
    fn reports_intervals_and_counters_without_copying_log_text() {
        let report = summarize(LOG).unwrap();
        assert!(
            report
                .lines()
                .any(|line| line.trim_start().starts_with("D3D12 device ready")
                    && line.ends_with("+0.92 s"))
        );
        assert!(report.contains("Earlier pipelines queued to menu input release: 1114.27 s"));
        assert!(report.contains("The 22.96 s from input release to render setup"));
        assert!(report.contains("Pipelines made without a blob: 90274"));
        assert!(report.contains("Pipeline wait during render setup: 0 ms"));
        assert!(!report.contains("private"));
    }

    #[test]
    fn incomplete_or_unusable_logs_do_not_invent_milestones() {
        let partial = LOG.lines().take(3).collect::<Vec<_>>().join("\n");
        let report = summarize(&partial).unwrap();
        assert!(report.contains("Last startup marker observed: Earlier pipelines queued"));
        assert!(!report.contains("Menu input released"));
        assert!(!report.contains("Title exit code"));
        assert!(!report.contains("Shader cache misses"));
        assert!(summarize("").is_err());
        assert!(summarize(&LOG.repeat(2)).is_err());
        let without_hold = LOG
            .lines()
            .filter(|line| !line.contains("title gets its input"))
            .collect::<Vec<_>>()
            .join("\n");
        assert!(
            summarize(&without_hold)
                .unwrap()
                .contains("Title render phases ready")
        );
    }

    #[test]
    fn reads_the_unsigned_exit_code_run_prints() {
        // `run` prints the title's `u32` exit code, so crash and DXGI codes
        // are above `i32::MAX` in the log.
        for (printed, shown) in [
            ("2289696773", "-2005270523"),
            ("3221225477", "-1073741819"),
            ("0", "0"),
            ("-2005270523", "-2005270523"),
        ] {
            let report = summarize(&format!("{LOG}title exited with {printed}\n")).unwrap();
            assert!(
                report.contains(&format!("Title exit code: {shown}.")),
                "{printed}: {report}"
            );
        }
    }

    #[test]
    fn takes_a_3d_sample_after_render_setup_and_shows_observed_outcome() {
        let log = format!(
            "cpu            Intel Core i9-14900K\ngpu            Test GPU, 16376 MB of its own memory\nmemory         /home/private\nlaunch         --execute; LARP_CACHE_DIR=/tmp/secret\n{LOG}{}",
            concat!(
                "2026-12-08T12:05:21Z INFO larp_gpu::host: 30.0 fps, 33.3 ms/frame (0.0 ms preparing), 10 draws/frame; the card about 15% busy\n",
                "\x1b[2m2026-12-08T12:05:29Z\x1b[0m INFO larp_gpu::host: 26.4 fps, 37.8 ms/frame (8.6 ms preparing), 6934 draws/frame; dropped per frame: 0; the card about 64% busy\n",
                "2026-12-08T12:05:34Z INFO larp_gpu::host: 30.0 fps, 33.3 ms/frame (5.4 ms preparing), 10391 draws/frame; the card about 92% busy\n",
                "2026-12-08T12:05:35Z ERROR larp_gpu::host: host GPU device removed after a submission\n",
                "title exited with -2005270523\n",
            )
        );
        let log = log.replace("2026-12-08T12:05:20.548661Z", concat!(
            "2026-12-08T12:05:19Z INFO larp_gpu::host: 60.0 fps, 16.7 ms/frame, 700 draws/frame; the card about 30% busy\n",
            "2026-12-08T12:05:20.548661Z",
        ));
        let report = summarize(&log).unwrap();
        assert!(report.contains("Intel Core i9-14900K"));
        assert!(!report.contains("private"));
        assert!(!report.contains("LARP_CACHE_DIR"));
        assert!(!report.contains("secret"));
        assert!(!report.contains("700 draws/frame"));
        assert!(report.contains("Test GPU, 16376 MB"));
        assert!(report.lines().any(|line| {
            line.trim_start().starts_with("First 3D activity observed")
                && line.ends_with("+1147.82 s")
        }));
        assert!(report.contains("26.4 FPS | 6934 draws/frame | ~64% GPU busy"));
        assert!(report.contains("GPU device removal was recorded"));
        assert!(report.contains("Title exit code: -2005270523"));
        let copy_failure = log.replace(
            "host GPU device removed after a submission",
            "copy queue: submission failed; device removed: DXGI_ERROR_DEVICE_REMOVED",
        );
        assert!(
            summarize(&copy_failure)
                .unwrap()
                .contains("GPU device removal was recorded")
        );
        let no_render = log
            .lines()
            .filter(|line| !line.contains("render phases are built"))
            .collect::<Vec<_>>()
            .join("\n");
        let partial = summarize(&no_render).unwrap();
        assert!(partial.contains("first 3D activity not determined"));
        assert!(!partial.contains("First 3D sample"));
    }

    #[test]
    fn keeps_an_intel_brand_string_and_drops_an_address() {
        let header = concat!(
            "cpu            Intel(R) Core(TM) i7-8750H CPU @ 2.20GHz, 12 logical processors\n",
            "gpu            name@example.com\n",
        );
        let report = summarize(&format!("{header}{LOG}")).unwrap();
        assert!(
            report.contains(
                "CPU      Intel(R) Core(TM) i7-8750H CPU @ 2.20GHz, 12 logical processors"
            )
        );
        assert!(!report.contains("example.com"));
    }

    #[test]
    fn timestamp_crosses_midnight_and_leap_day() {
        let before = timestamp("2024-02-29T23:59:59.899999999Z").unwrap();
        let after = timestamp("2024-03-01T00:00:00.1Z").unwrap();
        assert_eq!(after - before, 201);
        assert!(timestamp("2100-02-29T00:00:00Z").is_none());
    }

    #[test]
    fn finds_newest_log_in_current_folder_or_package() {
        let root = std::env::temp_dir().join(format!("larp-startup-report-{}", std::process::id()));
        let bin = root.join("package/bin");
        let cwd = root.join("current");
        let package_log = root.join("package/logs/play.log");
        let cwd_log = cwd.join("logs/play.log");
        for path in [&package_log, &cwd_log] {
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, "").unwrap();
        }
        for (path, seconds) in [(&cwd_log, 10), (&package_log, 20)] {
            let file = File::options().write(true).open(path).unwrap();
            file.set_modified(UNIX_EPOCH + std::time::Duration::from_secs(seconds))
                .unwrap();
        }
        assert_eq!(find_log(&cwd, &bin), Some(package_log.clone()));
        fs::remove_file(package_log).unwrap();
        assert_eq!(find_log(&cwd, &bin), Some(cwd_log));
        fs::remove_dir_all(root).unwrap();
    }
}
