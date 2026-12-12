# analyze.py: a redacted report of one measurement run

`analyze.py` reads the files one `tools/measure/Measure-Scene.ps1` run writes (`<tag>.summary.json`,
`<tag>.presentmon.csv`, `<tag>.log`; the scripts are in #664) and needs nothing else: Python 3.10+, standard
library only, no title, GPU or PresentMon.

`analyze.py` (optional, Python 3.10+, standard library only) checks one run's evidence and writes a redacted
`<tag>.report.json` (schema `larp-measure-report@1`, see `report.schema.json`) plus a short `<tag>.summary.md`
that is safe to review before attaching. It never starts the title and never parses or runs a game file. The
identity hashes (`--game`, `--save`, ...) read the whole files you name, locally; only their SHA-256 digests go into
the report.

If you plan to share a Windows capture, run `analyze.py` on the PC that recorded it.
`host.cpu` and `host.ram_bytes` describe the PC running the analyzer. Copying the same
three input files to another PC can therefore change those fields while the captured frame
times stay the same. For a log you received from someone else, its startup `cpu` line
names the original processor. The first number on its `memory` line gives physical RAM
in whole MiB. The later commit-limit number includes the page file.
`host.gpu` and `host.driver` come from the log's `gpu` line, so they name the card larp ran
on and its driver even on another PC (NVIDIA's public driver number when the line gives one).
Only for an older log without that line does the analyzer fall back to `nvidia-smi`.

```powershell
python tools\measure\analyze.py --summary measure-out\main-1.summary.json `
  --scene-id town --measure-sec 300 --presentmon-exit 0 `
  --game D:\game\<title>.exe --save D:\larp-measure\data\<title id>\saves\<save> `
  --presentmon C:\tools\PresentMon.exe
```

The CSV and log are inferred beside the summary (`--csv` / `--log` override). PresentMon v2 (`TimeInMs` /
`CPUStartTimeInMs` / `CPUStartTime`), v1 (`TimeInSeconds`) and older CSVs are all read; without a usable time
column the duration is the sum of the frame gaps. When both the summary and the CSV give a duration,
the report uses the shorter one to check how much of the requested window was captured. Exit code and `status`:

- **pass (0)** — summary `valid`, usable PresentMon capture, recognized log, no crash or device removal,
  log not stale, full timing versus `--measure-sec`.
- **fail (1)** — a confirmed crash or GPU device removal in the log or exit code.
- **inconclusive (2)** — the evidence does not support a verdict: unreadable/invalid summary, black/menu
  run, missing or unusable CSV/log, unknown or stale log, incomplete timing, non-zero PresentMon exit.

Usernames, absolute paths, hostnames, e-mails and IPs are stripped from the report; version fields and
hashes are kept. Metrics are observations, not gates. Tests: `python -m unittest discover -s tools/measure/tests -v`.

## Memory-pressure correlation

**sample_memory.py** records the running process's private bytes and working set together with
system commit headroom, available physical memory, page-in rates, and disk-read counters.
It uses Windows' English PDH counter API, so its CSV headers stay stable on localized Windows
installations. Python 3.10+ and Windows 10+ are required.

Get the PID of the intended larp.exe process from Task Manager's **Details** tab, then capture
during the same run as the log:

```powershell
python tools/measure/sample_memory.py --pid 12345 --duration-sec 300 --interval-ms 1000 --out measure-out/run.memory.csv
python tools/measure/correlate_memory.py path/to/play.log measure-out/run.memory.csv --window-seconds 2 --output measure-out/run.memory.correlation.json
```

The sampler also writes a .summary.json beside the CSV. The correlator redacts log messages
before writing JSON and attaches only the nearest sample inside the requested time window.
Missing counters and out-of-window samples remain null; they are never treated as zero.

Standard PDH/PerfMon CSV input recognizes English counter names and the German names covered
by the regression fixture. Other translated headers are not inferred; if no supported names
match, the file is rejected with a collection hint. Use sample_memory.py on other localized
Windows installations for its stable, language-independent schema. PDH's recorded Windows
timezone bias is honored; other CSVs with naive local timestamps require an explicit
--timezone-offset such as +03:00.
