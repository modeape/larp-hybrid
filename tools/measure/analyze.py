#!/usr/bin/env python3
"""Turn one ``tools/measure`` run into a redacted, schema-validated report.

The measurement scripts write ``<tag>.summary.json``, ``<tag>.presentmon.csv``
and ``<tag>.log``.  This analyzer reads those files, checks that the evidence
actually supports the run, and writes ``<tag>.report.json`` plus a short
``<tag>.summary.md`` that can be attached to an issue or a pull request.

It uses only the Python standard library.  It never starts the title, and it
never parses or runs a game file.  The identity hashes read whole files, but only
the ones the caller names (``--game``, ``--save``, ...), locally: only the
SHA-256 digests go into the report, never the contents.

Exit codes: 0 pass, 1 fail (crash or GPU device removal), 2 inconclusive
(the evidence does not support a verdict either way).
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import math
import os
import platform
import re
import socket
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path, PureWindowsPath

SCHEMA_ID = "larp-measure-report@1"
EXIT_PASS = 0
EXIT_FAIL = 1
EXIT_INCONCLUSIVE = 2
STATUS_FOR_EXIT = {
    EXIT_PASS: "pass",
    EXIT_FAIL: "fail",
    EXIT_INCONCLUSIVE: "inconclusive",
}
EXIT_FOR_STATUS = {value: key for key, value in STATUS_FOR_EXIT.items()}

CRASH_MARKERS = (
    "fatal exception",
    "unhandled exception",
    "title main thread panicked",
    "panicked",
    # larp-hle's abort and terminate: the CRT's abort exits with 3, which is no crash code.
    "title: aborts",
    "title: calls terminate",
    "title: passed an invalid parameter",
    # larp-hle's SIGABRT handler: the only line an abort inside a host DLL leaves, as stderr text.
    "host abort (",
    # larp ending the process itself, with no exit line: larp-hle's host_gpu_failed (TerminateProcess), and the
    # `abort` (a fail-fast, no SIGABRT) of larp-loader's trapped unimplemented import and larp-hle's
    # hook_return_lost. Each writes this line to stderr.
    "larp: host gpu failure:",
    "larp: unimplemented import ",
    "(its return address is lost); ending",
)
DEVICE_REMOVED_MARKERS = (
    "device removed",
    # larp-gpu's other wordings, whose reason may carry none of the codes below (DXGI_ERROR_DEVICE_RESET,
    # DXGI_ERROR_DRIVER_INTERNAL_ERROR): the removal context, and a removal found while views were made.
    "device removal:",
    "host device: removed",
    "dxgi_error_device_removed",
    "0x887a0005",
    "0x887a0006",
    # DXGI_ERROR_DEVICE_REMOVED and DXGI_ERROR_DEVICE_HUNG as signed exit codes (0x887A0004 is UNSUPPORTED).
    "-2005270523",
    "-2005270522",
)
# NTSTATUS codes a process ends with when an exception kills it, as signed exit codes: the fatal exceptions
# larp-loader's crash handler reports (crash.rs `FATAL`): access violation 0xC0000005, illegal instruction
# 0xC000001D, privileged instruction 0xC0000096, integer divide by zero 0xC0000094, stack overflow 0xC00000FD,
# breakpoint 0x80000003; and the fail-fast 0xC0000409 and heap corruption 0xC0000374.
CRASH_EXIT_CODES = frozenset((
    -1073741819,
    -1073741795,
    -1073741674,
    -1073741676,
    -1073741571,
    -2147483645,
    -1073740791,
    -1073740940,
))
DEVICE_REMOVED_EXIT_CODES = frozenset((-2005270523, -2005270522))
STALE_SECONDS = 24 * 60 * 60

_ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
_CJK_RE = re.compile(r"[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7a3\uf900-\ufaff]")
_CYRILLIC_WORD_RE = re.compile(r"[А-Яа-яЁё]{3,}")
# larp-gpu names the adapter it made its device on: "... adapter adapter=AMD Radeon RX 7600 vendor=0x1002 ...".
_ADAPTER_RE = re.compile(r"host device: selected high-performance adapter adapter=(.+?) vendor=0x")
# larp-gpu's summary line for the card the host device ended up on, on every path (host.rs card_line):
# "gpu            <name> (vendor 0x10de, device 0x2d19), driver 32.0.15.9144 (NVIDIA 591.44), ...", or
# "..., driver version not given by the system, ...".
_CARD_RE = re.compile(r"^gpu {12}(.+?) \(vendor 0x[0-9a-fA-F]+, device 0x[0-9a-fA-F]+\), (driver [^,]*)", re.MULTILINE)
# host.rs say_card's None path: larp does not know its card, and says so instead of naming one.
_CARD_UNKNOWN_RE = re.compile(r"^gpu {12}the adapter of the host device is not named by the system", re.MULTILINE)
_CARD_DRIVER_RE = re.compile(r"^driver (\d+(?:\.\d+){3})(?: \(NVIDIA (\d+\.\d+)\))?$")
_LEVEL_RE = re.compile(r"(?:^|\s)(INFO|WARN|WARNING|ERROR|DEBUG|TRACE)(?=\s|$)", re.IGNORECASE | re.MULTILINE)
_KNOWN_LINES = (
    "fps,",
    "draws/frame",
    "pipelines:",
    "the title gets its input",
    "title exited with",
    "build ",
    "console ",
)
_VERSION_KEYS = frozenset({
    "driver", "windows_build", "presentmon_version", "game_version", "larp_version",
})


def _finite_float(value) -> float | None:
    try:
        num = float(value)
    except (TypeError, ValueError):
        return None
    return num if math.isfinite(num) else None


def _finite_int(value) -> int | None:
    num = _finite_float(value)
    if num is None or num != int(num):
        return None
    return int(num)


def read_text(path: Path) -> str:
    data = path.read_bytes()
    if data.startswith((b"\xff\xfe", b"\xfe\xff")):
        # "utf-16" takes the byte order from the mark and drops it; "utf-16-le" and "-be" keep it as U+FEFF,
        # which json.loads refuses.
        return data.decode("utf-16", errors="replace")
    if data.startswith(b"\xef\xbb\xbf"):
        return data.decode("utf-8-sig", errors="replace")
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        # cmd.exe redirects the log in the console code page, not UTF-8. The code page is unknown, and the
        # candidates are not interchangeable: a wrong single-byte decode mojibakes the [советник] advisor tag
        # (cp1251 text read as cp1252), making its quoted device-removed code read as a real removal. Order:
        # the exact Russian tag in a cp1251 decode first (a DBCS decode could eat the "]" as a trail byte);
        # then strict cp932/cp936/cp949, accepted only with at least two CJK characters, no private-use
        # characters, and most of them not embedded in a Latin word (a Western accent paired with its next
        # letter reads as a CJK character inside that word; first wins when several strictly decode, which
        # no byte-only rule can always separate, and the ASCII log structure survives either way); then a
        # cp1251 decode holding a Cyrillic word of 3+ letters (Western accents read as isolated single
        # Cyrillic letters under cp1251, so they fall through); cp1252 last, as before.
        cp1251 = data.decode("cp1251", errors="replace")
        if "[советник]" in cp1251.lower():
            return cp1251
        for encoding in ("cp932", "cp936", "cp949"):
            try:
                decoded = data.decode(encoding)
            except UnicodeDecodeError:
                continue
            cjk_at = [match.start() for match in _CJK_RE.finditer(decoded)]
            embedded = sum(
                1 for at in cjk_at
                if (at > 0 and decoded[at - 1].isascii() and decoded[at - 1].isalpha())
                or (at + 1 < len(decoded) and decoded[at + 1].isascii() and decoded[at + 1].isalpha())
            )
            if (len(cjk_at) >= 2 and embedded * 2 < len(cjk_at)
                    and not any("\ue000" <= ch <= "\uf8ff" for ch in decoded)):
                return decoded
        if _CYRILLIC_WORD_RE.search(cp1251):
            return cp1251
        return data.decode("cp1252", errors="replace")


def _hostname() -> str | None:
    try:
        return socket.gethostname().split(".")[0]
    except OSError:
        return None


# The rest of a path: everything up to the end of the line, a quote, or the next command-line option: a word
# that starts with "-" or "--" and holds no "/" or "\", so a folder named "-b" inside a path does not end it.
# An apostrophe followed by a letter or digit is part of a name (C:\Users\O'Brien, D:\Bob's Games), not a quote.
_PATH_CHAR = r"""(?:[^"'\r\n]|'(?=\w))"""
_PATH_END = rf"""(?:{_PATH_CHAR}(?!\s+--?[A-Za-z][^\s\\/=]*(?:[\s=]|$)))*{_PATH_CHAR}?"""


def redact(text: str, *, redact_ip: bool = True) -> str:
    """Strip usernames, absolute Windows/UNC/POSIX paths, hostnames, e-mails, IPs."""
    if not isinstance(text, str):
        return text
    out = text
    # Commas, semicolons, brackets and spaces are all valid in folder names, so a path is not cut at them: it
    # runs to the end of the line, a quote, or the next command-line option (" -x" / " --x"). That can take
    # some text after a path with it, which is the safe side for a report meant to be attached publicly.
    end = _PATH_END
    out = re.sub(r"(?i)\b[a-z]:[\\/](?:users|documents and settings)[\\/]" + end, "<USER>", out)
    out = re.sub(r"(?i)\b[a-z]:[\\/]" + end, "<PATH>", out)
    out = re.sub(r"(?i)\\\\[a-z0-9._-]+\\" + end, "<UNC>", out)
    # POSIX: a path starts with "/" that does not follow a word character, ":" or "/", so relative paths
    # (tools/measure), fractions (1/2) and URLs (https://host/path) stay; file:// URLs are paths.
    out = re.sub(r"(?i)\bfile://" + end, "<PATH>", out)
    out = re.sub(r"(?<![\w:/.~-])/(?:home|Users|root|var/home|mnt/[a-z]/Users)(?=/|[\s\"']|$)" + end, "<USER>", out)
    out = re.sub(r"(?<![\w:/.~-])/[\w.-]+/" + end, "<PATH>", out)
    out = re.sub(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", "<EMAIL>", out)
    if redact_ip:
        out = re.sub(r"\b\d{1,3}(?:\.\d{1,3}){3}\b", "<IP>", out)
    hostname = _hostname()
    if hostname:
        # Boundaries keep the substitution out of hex digests and longer names.
        out = re.sub(
            r"(?<![A-Za-z0-9-])" + re.escape(hostname) + r"(?![A-Za-z0-9-])",
            "<HOST>", out, flags=re.IGNORECASE,
        )
    return out


def _sanitize(value, key: str | None = None):
    if key is not None and (key in _VERSION_KEYS or key.endswith("_sha256")):
        # Version strings can look like IPs, and hashes must survive verbatim.
        return value
    if isinstance(value, str):
        return redact(value, redact_ip=key not in _VERSION_KEYS)
    if isinstance(value, dict):
        return {str(k): _sanitize(v, str(k)) for k, v in value.items()}
    if isinstance(value, list):
        return [_sanitize(v, key) for v in value]
    return value


def sha256_file(path: Path | None) -> str | None:
    if path is None:
        return None
    try:
        digest = hashlib.sha256()
        with path.open("rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
        return digest.hexdigest()
    except OSError:
        return None


def _windows_ram_bytes() -> int | None:
    try:
        import ctypes

        class MEMORYSTATUSEX(ctypes.Structure):
            _fields_ = [
                ("dwLength", ctypes.c_ulong),
                ("dwMemoryLoad", ctypes.c_ulong),
                ("ullTotalPhys", ctypes.c_ulonglong),
                ("ullAvailPhys", ctypes.c_ulonglong),
                ("ullTotalPageFile", ctypes.c_ulonglong),
                ("ullAvailPageFile", ctypes.c_ulonglong),
                ("ullTotalVirtual", ctypes.c_ulonglong),
                ("ullAvailVirtual", ctypes.c_ulonglong),
                ("ullAvailExtendedVirtual", ctypes.c_ulonglong),
            ]

        status = MEMORYSTATUSEX()
        status.dwLength = ctypes.sizeof(MEMORYSTATUSEX)
        if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status)):
            return int(status.ullTotalPhys)
    except (AttributeError, OSError, ValueError):
        pass
    return None


def _gpu_info() -> tuple[str | None, str | None]:
    try:
        proc = subprocess.run(
            ["nvidia-smi", "--query-gpu=name,driver_version", "--format=csv,noheader"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if proc.returncode == 0:
            line = proc.stdout.strip().splitlines()[0] if proc.stdout.strip() else ""
            if "," in line:
                name, driver = [part.strip() for part in line.split(",", 1)]
                return name or None, driver or None
    except (OSError, subprocess.SubprocessError, IndexError):
        pass
    return None, None


def _single_cim_gpu(cards: object) -> tuple[str | None, str | None]:
    if not isinstance(cards, list) or len(cards) != 1 or not isinstance(cards[0], dict):
        return None, None
    name, version = cards[0].get("Name"), cards[0].get("DriverVersion")
    if not isinstance(name, str) or not name.strip():
        return None, None
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+)+", version):
        version = None
    return name.strip(), version


def _host_hardware() -> tuple[str | None, str | None, str | None]:
    gpu, driver = _gpu_info()
    query = "[string](Get-CimInstance Win32_Processor | Select-Object -First 1 -ExpandProperty Name)"
    probe_gpu = sys.platform == "win32" and not gpu
    if probe_gpu:
        query += (
            "; ConvertTo-Json -Compress -InputObject @(Get-CimInstance Win32_VideoController"
            r" | Where-Object { $_.PNPDeviceID -like 'PCI\*' -and $_.ConfigManagerErrorCode -eq 0 }"
            " | Select-Object Name,DriverVersion)"
        )
    cpu = None
    try:
        proc = subprocess.run(
            ["powershell", "-NoProfile", "-NonInteractive", "-Command", query],
            capture_output=True,
            text=True,
            timeout=8,
            check=False,
        )
        if proc.returncode == 0:
            first, _, rest = proc.stdout.partition("\n")
            cpu = first.strip()
            if probe_gpu and rest.strip():
                gpu, driver = _single_cim_gpu(json.loads(rest))
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    return cpu or platform.processor() or None, gpu, driver


def host_info() -> dict:
    cpu, gpu, driver = _host_hardware()
    windows_build = None
    try:
        windows_build = platform.version()
    except Exception:  # noqa: BLE001 - host details are optional
        pass
    return {
        "gpu": gpu,
        "driver": driver,
        "cpu": cpu,
        "ram_bytes": _windows_ram_bytes(),
        "os": platform.platform(),
        "windows_build": windows_build,
        "python": platform.python_version(),
    }


def _card_driver(text: str) -> str | None:
    """The driver version of larp's gpu line: NVIDIA's public number when it gives one, else DXGI's own; None when
    the system gave none."""
    m = _CARD_DRIVER_RE.match(text.strip())
    return (m.group(2) or m.group(1)) if m else None


def _with_log_adapter(host: dict, adapter: str | None, card: tuple[str | None, str | None] | None = None) -> dict:
    """The GPU larp ran on, from its log, over what nvidia-smi names: nvidia-smi knows no AMD or Intel card,
    and names its first GPU, which need not be larp's. larp's gpu line names the card and its driver on every
    path, the default-adapter fallback included; without it (older logs), the adapter trace names the card and
    nvidia-smi's driver version is kept only for that same GPU. The "adapter is not named" path is the sentinel
    card (None, None) -- a truthy tuple, so it lands here and clears both fields instead of keeping nvidia-smi's."""
    if card:
        host = dict(host)
        host["gpu"], host["driver"] = card
        return host
    if not adapter:
        return host
    host = dict(host)
    if (host.get("gpu") or "").strip().lower() != adapter.lower():
        host["driver"] = None
    host["gpu"] = adapter
    return host


def load_summary(path: Path) -> tuple[dict | None, str | None]:
    if not path.is_file():
        return None, "summary_missing"
    try:
        data = json.loads(read_text(path))
    except (OSError, json.JSONDecodeError, ValueError):
        return None, "summary_unreadable"
    if not isinstance(data, dict):
        return None, "summary_not_an_object"
    return data, None


def parse_csv_text(text: str):
    """Return (error, intervals_ms, times_s) for a PresentMon CSV.

    PresentMon writes ``NA`` for the first ``MsBetweenPresents`` (there is no
    previous present); those cells are skipped, not treated as errors.
    ``MsBetweenPresents`` is the authoritative frame-time column.  The time
    axis may be ``TimeInSeconds`` (v1 metrics), ``CPUStartTime`` (ms, v2
    default) or ``TimeInMs`` (older); when none is usable the caller falls
    back to the sum of the frame gaps.
    """
    rows = list(csv.reader(io.StringIO(text)))
    rows = [row for row in rows if any(cell.strip() for cell in row)]
    if not rows:
        return "empty", [], []
    header = [head.strip().lower() for head in rows[0]]
    interval_cols = [index for index, name in enumerate(header) if name == "msbetweenpresents"]
    if not interval_cols:
        return "missing_msbetweenpresents", [], []
    if len(interval_cols) > 1:
        return "ambiguous_msbetweenpresents", [], []
    interval_col = interval_cols[0]
    time_col = None
    time_scale = 1.0
    for name, scale in (
        ("timeinseconds", 1.0),
        ("cpustarttimeinms", 0.001),
        ("cpustarttime", 0.001),
        ("timeinms", 0.001),
    ):
        matches = [index for index, head in enumerate(header) if head == name]
        if len(matches) == 1:
            time_col, time_scale = matches[0], scale
            break

    intervals: list[float] = []
    times: list[float] = []
    times_ok = True
    for row in rows[1:]:
        stamp = None
        if time_col is not None and times_ok and time_col < len(row):
            stamp = _finite_float(row[time_col])
            if stamp is None:
                times_ok = False
                times = []
        if interval_col >= len(row):
            continue
        cell = row[interval_col].strip()
        if cell == "" or cell.upper() == "NA":
            # The NA row is still a present: its timestamp bounds the capture.
            if stamp is not None and times_ok:
                times.append(stamp * time_scale)
            continue
        value = _finite_float(cell)
        if value is None:
            return "non_numeric", [], []
        if value <= 0:
            if stamp is not None and times_ok:
                times.append(stamp * time_scale)
            continue
        intervals.append(value)
        if stamp is not None and times_ok:
            times.append(stamp * time_scale)
    if not times_ok:
        times = []
    if not intervals:
        return "no_positive_frames", [], []
    return None, intervals, times


# A physical line starting a new known log line (after ANSI has been stripped): a timestamped tracing line, a
# gpu line, a PowerShell native-command decoration or error block, an advisor line, or a bare level word.
_NEW_LOG_LINE_RE = re.compile(
    r"(?:\d{4}-\d\d-\d\dT|\S+\.exe[ \t]+:[ \t]+|\+ (?:CategoryInfo|FullyQualifiedErrorId)|At line:"
    r"|\[(?:advisor|asesor|советник)\]|\s*(?:INFO|WARN|WARNING|ERROR|DEBUG|TRACE)(?=\s|$)|gpu {12})"
)
# Card/adapter structure a continuation chunk can carry, whatever its length.
_CARD_CONTINUATION_MARKERS = (
    ", driver", "driver ", "(vendor", "vendor 0x", "vendor=0x", ", device", "device 0x", "device=", "vram_mb=",
)


def _is_gpu_or_adapter_line(line: str) -> bool:
    # The adapter phrase itself can be split by the wrap, before "adapter=" appears.
    return (line.startswith("gpu            ") or "host device:" in line
            or "selected high-performance adapter adapter=" in line)


_GPU_WORD_ENDINGS = frozenset({
    "adapter", "amd", "arc", "device", "driver", "geforce", "gpu", "gtx", "high-performance", "host", "intel",
    "laptop", "nvidia", "performance", "radeon", "rx", "rtx", "selected", "ti", "vendor", "xt",
})


def _join_needs_space(previous: str, physical: str) -> bool:
    """Whether a wrapped join lost the space between the chunks (a word wrap), versus a hard break inside a word.

    Tee-Object's own break keeps every character, so a space adjacent to the break survives on one side and this
    never fires for it. A word wrap consumes the breaking space: after ", driver" punctuation a space is owed,
    a number followed by a word owed one, and a letter boundary owed one when the previous chunk ends a whole
    word (a known ending, a contraction like "PC's", or a chunk shorter than the 79 floor that a full-width
    break cannot produce). A break inside a word or number (letter+lowercase, digit+digit) gets none.
    """
    if not previous or not physical or previous[-1].isspace() or physical[0].isspace():
        return False
    before, after = previous[-1], physical[0]
    if before in ",;:":
        return after.isalnum()
    if before.isdigit() and after.isalpha():
        return True
    if previous.endswith("'s") and after.isalnum():
        return True
    if after == "(" and before.isalnum():
        match = re.search(r"[A-Za-z][A-Za-z-]*$", previous)
        return bool(match and (match.group(0).lower() in _GPU_WORD_ENDINGS or len(previous) < 79))
    if before.isalpha() and after.isalnum():
        match = re.search(r"[A-Za-z][A-Za-z-]*$", previous)
        if not match:
            return False
        return match.group(0).lower() in _GPU_WORD_ENDINGS or len(previous) < 79
    return False


def _gpu_or_adapter_complete(line: str) -> bool:
    if line.startswith("gpu            "):
        if _CARD_UNKNOWN_RE.search(line):
            return True
        match = _CARD_RE.search(line)
        return bool(match and (
            _card_driver(match.group(2)) is not None
            or match.group(2).strip().startswith("driver version not given")
        ))
    return bool(_ADAPTER_RE.search(line))


def _rejoin_wrapped_lines(text: str) -> list[str]:
    """Undo Tee-Object's breaks in ANSI-stripped log text, for the gpu/adapter lines only.

    PowerShell's `2>&1 | Tee-Object` breaks a line at the console width without adding anything, so a card or
    adapter line wrapped at 120 or 80 columns splits the name from its vendor/driver and the single-line regexes
    lose it. A chunk joins the previous gpu/adapter logical line when it does not start a new known log line
    and any of: the previous physical line was 79+ visible characters (queue_timing's floor), the chunk carries
    a card/adapter fragment (", driver", "vendor 0x", ...), or the logical line is not complete yet (a word
    wrap can end a chunk short of 79 with neither). splitlines() also normalizes CR-only endings to LF, which
    the multiline card regex needs. Joining is per logical line, before last-wins selection.
    """
    logical: list[str] = []
    previous = ""
    for physical in text.splitlines():
        if (logical and physical.strip() and not _NEW_LOG_LINE_RE.match(physical)
                and _is_gpu_or_adapter_line(logical[-1])
                and (len(previous) >= 79
                     or not _gpu_or_adapter_complete(logical[-1])
                     or any(marker in physical for marker in _CARD_CONTINUATION_MARKERS))):
            if _join_needs_space(previous, physical):
                logical[-1] += " "
            logical[-1] += physical
        else:
            logical.append(physical)
        previous = physical
    return logical


def parse_log_text(text: str) -> dict:
    # The startup advisor prints a possible GPU error code in the user's language before the title runs.
    tag = r"\[(?:advisor|asesor|советник)\] "
    # Windows PowerShell 5.1 wraps the first stderr message and repeats an excerpt in CategoryInfo.
    native = r"\S+\.exe[ \t]+:[ \t]+"
    record = (rf"(?:\r?\n(?:(?!{native})[^\r\n]+\r?\n)*?"
              r"[ \t]+\+ fullyqualifiederrorid[ \t]*:[ \t]*nativecommanderror\b[^\n]*)?")
    lower = re.sub(rf"(?m)^(?:{native}{tag}[^\n]*{record}|{tag}[^\n]*)", "", text.lower())
    recognized = bool(_LEVEL_RE.search(lower)) or any(line in lower for line in _KNOWN_LINES)
    crash = [marker for marker in CRASH_MARKERS if marker in lower]
    device = [marker for marker in DEVICE_REMOVED_MARKERS if marker in lower]
    exit_code = None
    # larp logs the title's exit as a tracing field: "title: exits code=-1073741819 from=..." from the CRT's exit,
    # "title: terminates the process code=3221225477 ..." from TerminateProcess (a u32 there). Colours between
    # the field's name, "=" and its value are taken out first. "title exited with N" is the older wording.
    plain = _ANSI_RE.sub("", lower)
    matches = re.findall(
        r"title: (?:exits|terminates the process) code=(-?\d+)|title exited with(?: code)?\s+(-?\d+)", plain
    )
    if matches:
        exit_code = int("".join(matches[-1]))
        if 2**31 <= exit_code < 2**32:
            # The same NTSTATUS as the signed codes below, e.g. 0xC0000005.
            exit_code -= 2**32
        if exit_code in CRASH_EXIT_CODES:
            crash.append(str(exit_code))
        if exit_code in DEVICE_REMOVED_EXIT_CODES:
            device.append(str(exit_code))
    plain_text = _ANSI_RE.sub("", text)
    joined = "\n".join(_rejoin_wrapped_lines(plain_text))
    adapters = _ADAPTER_RE.findall(joined)
    card_matches = list(_CARD_RE.finditer(joined))
    unknown_matches = list(_CARD_UNKNOWN_RE.finditer(joined))
    card = None
    if card_matches:
        card = (card_matches[-1].group(1).strip(), _card_driver(card_matches[-1].group(2)))
    if unknown_matches and (not card_matches or unknown_matches[-1].start() > card_matches[-1].start()):
        # say_card's not-named path: an explicit "card unknown" sentinel, last gpu line wins as above.
        card = (None, None)
    return {
        "adapter": adapters[-1].strip() if adapters else None,
        "card": card,
        "recognized": recognized,
        "crash": bool(crash),
        "crash_matched": crash,
        "device_removed": bool(device),
        "device_matched": device,
        "title_exit_code": exit_code,
    }


def _percentile(ordered: list[float], p: float) -> float:
    """Nearest-rank percentile, matching Measure-Scene.ps1's Get-Percentile."""
    index = min(len(ordered) - 1, int(round(p / 100.0 * (len(ordered) - 1))))
    return ordered[index]


def _effective_seconds(summary: dict, csv_seconds: float | None) -> tuple[float | None, bool]:
    """Use the duration covered by both the summary and the available CSV.

    Measurement scripts before the PresentMon v2 column fix can write
    ``seconds: 0`` even when the capture is complete.  The CSV is the
    authoritative evidence, so fall back to it and flag the replacement.
    """
    seconds = _finite_float(summary.get("seconds"))
    if seconds is not None and seconds > 0:
        if csv_seconds is not None and csv_seconds > 0:
            return min(seconds, csv_seconds), False
        return seconds, False
    if csv_seconds is not None and csv_seconds > 0:
        return csv_seconds, True
    return seconds, False


def _vram_value(value):
    # The summary carries {min, median, max} objects here; keep numeric ones
    # as-is so a non-finite value inside one reaches the serialization guard.
    if isinstance(value, dict):
        if set(value) <= {"min", "median", "max"} and all(
            isinstance(item, (int, float)) and not isinstance(item, bool) for item in value.values()
        ):
            return value
        return None
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return value
    return None


def compute_metrics(summary: dict, intervals: list[float]) -> dict:
    def num(key: str):
        value = summary.get(key)
        if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
            return value
        return None

    metrics = {
        "fps": num("fps"),
        "median_ms": num("median_ms"),
        "p95_ms": num("p95_ms"),
        "p99_ms": num("p99_ms"),
        "max_ms": num("max_ms"),
        "frames_over_250ms": _finite_int(summary.get("frames_over_250ms")),
        "frames_over_500ms": _finite_int(summary.get("frames_over_500ms")),
        "frames_over_1000ms": _finite_int(summary.get("frames_over_1000ms")),
        "card_vram_mb": _vram_value(summary.get("card_vram_mb")),
        "process_vram_mb": _vram_value(summary.get("process_vram_mb")),
        "working_set_mb": _vram_value(summary.get("working_set_mb")),
        "busy_threads": _vram_value(summary.get("busy_threads")),
    }
    if intervals:
        # The measurement summary normally already contains these values.
        # Sorting a large interval list just to discard the result adds O(n log n)
        # work and a full temporary list to the report step.
        percentile_keys = ("median_ms", "p95_ms", "p99_ms")
        ordered = sorted(intervals) if any(metrics[key] is None for key in percentile_keys) else None
        if ordered is not None:
            for key, p in (("median_ms", 50.0), ("p95_ms", 95.0), ("p99_ms", 99.0)):
                if metrics[key] is None:
                    metrics[key] = round(_percentile(ordered, p), 3)
        if metrics["max_ms"] is None:
            maximum = ordered[-1] if ordered is not None else max(intervals)
            metrics["max_ms"] = round(maximum, 3)

        missing_thresholds = [
            (threshold, key)
            for threshold, key in (
                (250, "frames_over_250ms"),
                (500, "frames_over_500ms"),
                (1000, "frames_over_1000ms"),
            )
            if metrics[key] is None
        ]
        if missing_thresholds:
            counts = {key: 0 for _, key in missing_thresholds}
            for value in intervals:
                for threshold, key in missing_thresholds:
                    if value > threshold:
                        counts[key] += 1
            metrics.update(counts)
        if metrics["fps"] is None:
            metrics["fps"] = round(1000.0 * len(intervals) / sum(intervals), 2)
    return metrics


def decide(
    *,
    summary: dict,
    summary_error: str | None,
    csv_error: str | None,
    log_error: str | None,
    log_signals: dict,
    stale: bool,
    measure_sec: int | None,
    presentmon_exit: int | None,
    csv_seconds: float | None = None,
) -> tuple[str, list[str], list[str]]:
    flags: list[str] = []
    evidence: list[str] = []

    if summary_error:
        flags.append(summary_error)
        evidence.append("the measurement summary could not be read")
        return "inconclusive", flags, evidence

    if stale:
        flags.append("stale_log")
        evidence.append("the log predates the PresentMon capture by more than a day and is considered stale")
        return "inconclusive", flags, evidence

    title_exit = _finite_int(summary.get("title_exit_code"))
    if title_exit in DEVICE_REMOVED_EXIT_CODES:
        flags.append("device_removed")
        evidence.append(f"the title exited with the device-removal code {title_exit}")
        return "fail", flags, evidence
    if title_exit in CRASH_EXIT_CODES:
        flags.append("crash")
        evidence.append(f"the title exited with the crash code {title_exit}")
        return "fail", flags, evidence

    if log_signals.get("device_removed"):
        flags.append("device_removed")
        evidence.append(
            "device removed: " + ", ".join(log_signals.get("device_matched") or ["device removed"])
        )
        return "fail", flags, evidence

    if log_signals.get("crash"):
        flags.append("crash")
        evidence.append(
            "crash: " + ", ".join(log_signals.get("crash_matched") or ["fatal exception"])
        )
        return "fail", flags, evidence

    if log_error:
        flags.append(log_error)
        evidence.append("the larp log could not be read")
        return "inconclusive", flags, evidence

    if not log_signals.get("recognized"):
        flags.append("unknown_log_format")
        evidence.append("the log is empty or not in a recognized larp log format")
        return "inconclusive", flags, evidence

    if presentmon_exit is not None and presentmon_exit != 0:
        flags.append("presentmon_nonzero_exit")
        evidence.append(f"PresentMon exited with code {presentmon_exit}")
        return "inconclusive", flags, evidence

    if not (summary.get("valid") is True):
        flags.append("summary_invalid")
        reason = summary.get("reason")
        if isinstance(reason, str) and reason.strip():
            evidence.append(reason.strip())
        else:
            evidence.append("the measurement script marked the run invalid")
        return "inconclusive", flags, evidence

    samples = _finite_int(summary.get("samples"))
    with_picture = _finite_int(summary.get("samples_with_picture"))
    if samples is not None and with_picture is not None and samples > 0 and with_picture * 2 <= samples:
        flags.append("summary_invalid_picture_count")
        evidence.append(f"only {with_picture} of {samples} samples had a picture")
        return "inconclusive", flags, evidence

    if csv_error:
        flags.append(csv_error)
        evidence.append("the PresentMon capture is not usable")
        return "inconclusive", flags, evidence

    if not measure_sec or measure_sec <= 0:
        flags.append("measure_sec_unknown")
        evidence.append("no requested measurement window was recorded; pass --measure-sec")
        return "inconclusive", flags, evidence

    seconds, duration_replaced = _effective_seconds(summary, csv_seconds)
    if duration_replaced:
        flags.append("summary_duration_replaced")
        evidence.append("the summary reported no duration; used the PresentMon CSV span")
    if measure_sec is not None and measure_sec > 0:
        minimum = max(1.0, float(measure_sec) - 2.0)
        if seconds is None or seconds < minimum:
            flags.append("incomplete_timing")
            evidence.append(
                f"capture covered {seconds if seconds is not None else 0} s, below the required "
                f"{minimum:.1f} s of the requested {measure_sec} s window"
            )
            return "inconclusive", flags, evidence
    if seconds is None or seconds <= 0:
        flags.append("incomplete_timing")
        evidence.append("the capture has no measured duration")
        return "inconclusive", flags, evidence

    evidence.append("valid capture: no crash, device removal, stale log or incomplete timing")
    return "pass", flags, evidence


def _text_or_none(value) -> str | None:
    return value if isinstance(value, str) else None


def build_report(
    *,
    summary: dict,
    summary_path: Path,
    csv_path: Path,
    log_path: Path,
    log_signals: dict,
    intervals: list[float],
    status: str,
    flags: list[str],
    evidence: list[str],
    scene_id: str | None,
    measure_sec: int | None,
    presentmon_exit: int | None,
    presentmon_version: str | None,
    presentmon_path: Path | None,
    game_path: Path | None,
    save_path: Path | None,
    settings_path: Path | None,
    options_path: Path | None,
    csv_seconds: float | None = None,
) -> dict:
    tag = summary.get("tag") if isinstance(summary.get("tag"), str) else summary_path.name.replace(".summary.json", "")
    larp_value = summary.get("larp")
    larp_path = Path(larp_value) if isinstance(larp_value, str) and larp_value else None
    env_value = summary.get("env")
    env: dict = {}
    if isinstance(env_value, dict):
        for key, value in env_value.items():
            if isinstance(value, (str, int, float, bool)) or value is None:
                env[str(key)] = value
            else:
                env[str(key)] = str(value)
    env = _sanitize(env)

    identity = {
        "larp_sha256": sha256_file(larp_path),
        # The capture is from Windows; PureWindowsPath names it the same on any OS the report is made on.
        "larp_name": PureWindowsPath(larp_value).name if larp_path else None,
        "game_sha256": sha256_file(game_path),
        "save_sha256": sha256_file(save_path),
        "settings_sha256": sha256_file(settings_path),
        "options_sha256": sha256_file(options_path),
        "presentmon_sha256": sha256_file(presentmon_path),
        "presentmon_version": presentmon_version,
    }

    seconds, _ = _effective_seconds(summary, csv_seconds)

    title_exit_code = log_signals.get("title_exit_code")
    summary_exit = _finite_int(summary.get("title_exit_code"))
    if summary_exit in CRASH_EXIT_CODES or summary_exit in DEVICE_REMOVED_EXIT_CODES:
        title_exit_code = summary_exit
    elif title_exit_code is None:
        title_exit_code = summary_exit

    metrics = compute_metrics(summary, intervals)
    report = {
        "schema": SCHEMA_ID,
        "tag": tag,
        "utc": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "scene_id": scene_id,
        "console": _text_or_none(summary.get("console")),
        "status": status,
        "exit_code": EXIT_FOR_STATUS[status],
        "identity": identity,
        "host": _with_log_adapter(host_info(), log_signals.get("adapter"), log_signals.get("card")),
        "capture": {
            "valid": summary.get("valid") is True,
            "reason": _text_or_none(summary.get("reason")),
            "load_s": _finite_float(summary.get("load_s")),
            "seconds": seconds,
            "presents": _finite_int(summary.get("presents")),
            "samples": _finite_int(summary.get("samples")),
            "samples_with_picture": _finite_int(summary.get("samples_with_picture")),
            "integrity": _text_or_none(summary.get("integrity")),
            "presentmon_exit": presentmon_exit,
            "title_exit_code": title_exit_code,
        },
        "metrics": metrics,
        "measure_sec": measure_sec,
        "env": env,
        "extra_args": _text_or_none(summary.get("extra_args")),
        "flags": [redact(flag) for flag in flags],
        "evidence": [redact(item) for item in evidence],
        "source": {
            "summary_sha256": sha256_file(summary_path),
            "csv_sha256": sha256_file(csv_path),
            "log_sha256": sha256_file(log_path),
        },
    }
    return _sanitize(report)


def write_report_json(report: dict, path: Path) -> bool:
    try:
        path.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n", encoding="utf-8", newline="\n")
        return True
    except (OSError, TypeError, ValueError):
        return False


def _minimal_report(tag: str, status: str, flags: list[str], evidence: list[str]) -> dict:
    return {
        "schema": SCHEMA_ID,
        "tag": tag,
        "utc": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "scene_id": None,
        "console": None,
        "status": status,
        "exit_code": EXIT_FOR_STATUS[status],
        "identity": {
            "larp_sha256": None,
            "larp_name": None,
            "game_sha256": None,
            "save_sha256": None,
            "settings_sha256": None,
            "options_sha256": None,
            "presentmon_sha256": None,
            "presentmon_version": None,
        },
        "host": {"gpu": None, "driver": None, "cpu": None, "ram_bytes": None, "os": None, "windows_build": None, "python": None},
        "capture": {
            "valid": False,
            "reason": None,
            "load_s": None,
            "seconds": None,
            "presents": None,
            "samples": None,
            "samples_with_picture": None,
            "integrity": None,
            "presentmon_exit": None,
            "title_exit_code": None,
        },
        "metrics": {
            "fps": None,
            "median_ms": None,
            "p95_ms": None,
            "p99_ms": None,
            "max_ms": None,
            "frames_over_250ms": None,
            "frames_over_500ms": None,
            "frames_over_1000ms": None,
            "card_vram_mb": None,
            "process_vram_mb": None,
            "working_set_mb": None,
            "busy_threads": None,
        },
        "measure_sec": None,
        "env": {},
        "extra_args": None,
        "flags": [redact(flag) for flag in flags],
        "evidence": [redact(item) for item in evidence],
        "source": {
            "summary_sha256": None,
            "csv_sha256": None,
            "log_sha256": None,
        },
    }


def write_summary_md(path: Path, report: dict) -> None:
    metrics = report.get("metrics") or {}
    capture = report.get("capture") or {}
    identity = report.get("identity") or {}

    def value(key: str) -> str:
        item = metrics.get(key)
        return "n/a" if item is None else str(item)

    def short(digest: str | None) -> str:
        return "n/a" if not digest else digest[:12]

    lines = [
        "# larp measurement report",
        "",
        f"- tag: {report.get('tag')}",
        f"- scene: {report.get('scene_id') or 'n/a'}",
        f"- status: **{report.get('status')}**",
        f"- reason: {capture.get('reason') or 'n/a'}",
        f"- valid: {capture.get('valid')}",
        f"- duration: {capture.get('seconds')} s",
        f"- larp: {identity.get('larp_name') or 'n/a'} ({short(identity.get('larp_sha256'))})",
        "",
        "## Metrics (observations, not gates)",
        "",
        f"- fps: {value('fps')}",
        f"- median ms: {value('median_ms')}",
        f"- p95 ms: {value('p95_ms')}",
        f"- p99 ms: {value('p99_ms')}",
        f"- max ms: {value('max_ms')}",
        f"- frames over 250 / 500 / 1000 ms: {value('frames_over_250ms')} / "
        f"{value('frames_over_500ms')} / {value('frames_over_1000ms')}",
        "",
    ]
    flags = report.get("flags") or []
    if flags:
        lines += ["## Flags", ""]
        lines += [f"- {flag}" for flag in flags]
        lines.append("")
    evidence = report.get("evidence") or []
    if evidence:
        lines += ["## Evidence", ""]
        lines += [f"- {item}" for item in evidence]
        lines.append("")
    lines += [
        "One machine, one scene. These are observations, not proof that a build is",
        "faster in general. Attach only this reviewed report, not the raw log or CSV.",
        "",
    ]
    path.write_text("\n".join(lines), encoding="utf-8", newline="\n")


def _sibling(summary_path: Path, suffix: str) -> Path:
    name = summary_path.name
    if name.endswith(".summary.json"):
        name = name[: -len(".summary.json")]
    else:
        name = summary_path.stem
    return summary_path.with_name(name + suffix)


def _run(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="analyze.py",
        description=(
            "Read one tools/measure run (summary, PresentMon CSV and larp log), "
            "check the evidence, and write a redacted report.json plus summary.md. "
            "Exits 0 pass, 1 fail, 2 inconclusive."
        ),
    )
    parser.add_argument("--summary", required=True, help="<tag>.summary.json from Measure-Scene.ps1")
    parser.add_argument("--csv", help="PresentMon CSV (default: <tag>.presentmon.csv beside the summary)")
    parser.add_argument("--log", help="larp log (default: <tag>.log beside the summary)")
    parser.add_argument("--report", help="output report.json (default: <tag>.report.json)")
    parser.add_argument("--summary-md", help="output summary.md (default: <tag>.summary.md)")
    parser.add_argument("--scene-id", help="stable scene name for comparable reports")
    parser.add_argument("--measure-sec", type=int, help="requested measurement window in seconds")
    parser.add_argument("--presentmon-exit", type=int, help="PresentMon exit code, when known")
    parser.add_argument("--presentmon-version", help="observed PresentMon version")
    parser.add_argument("--presentmon", help="optional PresentMon executable to hash")
    parser.add_argument("--game", help="optional game executable to hash")
    parser.add_argument("--save", help="optional save file to hash")
    parser.add_argument("--settings", help="optional settings.ini to hash")
    parser.add_argument("--options", help="optional options.ini to hash")
    args = parser.parse_args(argv)

    summary_path = Path(args.summary)
    csv_path = Path(args.csv) if args.csv else _sibling(summary_path, ".presentmon.csv")
    log_path = Path(args.log) if args.log else _sibling(summary_path, ".log")
    report_path = Path(args.report) if args.report else _sibling(summary_path, ".report.json")
    markdown_path = Path(args.summary_md) if args.summary_md else _sibling(summary_path, ".summary.md")

    summary, summary_error = load_summary(summary_path)
    summary = summary or {}

    intervals: list[float] = []
    times: list[float] = []
    csv_seconds: float | None = None
    csv_error = None
    if csv_path.is_file():
        try:
            csv_error, intervals, times = parse_csv_text(read_text(csv_path))
        except csv.Error:
            csv_error = "csv_malformed"
        except OSError:
            csv_error = "csv_unreadable"
        if len(times) >= 2:
            span = times[-1] - times[0]
            if span > 0:
                csv_seconds = span
        if csv_seconds is None and intervals:
            # No usable time axis (or a non-increasing one): the sum of the
            # frame gaps is the measured duration.
            csv_seconds = sum(intervals) / 1000.0
    else:
        csv_error = "csv_missing"

    log_signals = {
        "recognized": False,
        "crash": False,
        "crash_matched": [],
        "device_removed": False,
        "device_matched": [],
        "title_exit_code": None,
    }
    log_error = None
    if log_path.is_file():
        try:
            log_signals = parse_log_text(read_text(log_path))
        except OSError:
            log_error = "log_unreadable"
    else:
        log_error = "log_missing"

    stale = False
    if csv_path.is_file() and log_path.is_file():
        try:
            stale = os.path.getmtime(csv_path) - os.path.getmtime(log_path) > STALE_SECONDS
        except OSError:
            pass

    measure_sec = args.measure_sec if args.measure_sec is not None else _finite_int(summary.get("measure_sec"))
    presentmon_version = args.presentmon_version or _text_or_none(summary.get("presentmon_version"))
    presentmon_exit = args.presentmon_exit if args.presentmon_exit is not None else _finite_int(summary.get("presentmon_exit"))

    status, flags, evidence = decide(
        summary=summary,
        summary_error=summary_error,
        csv_error=csv_error,
        log_error=log_error,
        log_signals=log_signals,
        stale=stale,
        measure_sec=measure_sec,
        presentmon_exit=presentmon_exit,
        csv_seconds=csv_seconds,
    )

    report = build_report(
        summary=summary,
        summary_path=summary_path,
        csv_path=csv_path,
        log_path=log_path,
        log_signals=log_signals,
        intervals=intervals,
        status=status,
        flags=flags,
        evidence=evidence,
        scene_id=args.scene_id,
        measure_sec=measure_sec,
        presentmon_exit=presentmon_exit,
        presentmon_version=presentmon_version,
        presentmon_path=Path(args.presentmon) if args.presentmon else None,
        game_path=Path(args.game) if args.game else None,
        save_path=Path(args.save) if args.save else None,
        settings_path=Path(args.settings) if args.settings else None,
        options_path=Path(args.options) if args.options else None,
        csv_seconds=csv_seconds,
    )

    try:
        report_path.parent.mkdir(parents=True, exist_ok=True)
    except OSError:
        pass
    if not write_report_json(report, report_path):
        fallback_status = "fail" if status == "fail" else "inconclusive"
        fallback_flags = list(flags) + ["report_serialization_failed"]
        fallback_evidence = list(evidence) + [
            "the report contained a non-finite value and could not be serialized"
        ]
        report = _sanitize(_minimal_report(
            str(report.get("tag") or "run"),
            fallback_status,
            fallback_flags,
            fallback_evidence,
        ))
        write_report_json(report, report_path)
        status = fallback_status
    try:
        write_summary_md(markdown_path, report)
    except OSError:
        pass
    return EXIT_FOR_STATUS[status]


def main(argv: list[str]) -> int:
    """Run the analyzer; an unexpected exception is inconclusive (2), not fail."""
    try:
        return _run(argv)
    except SystemExit:
        raise
    except Exception as exc:  # noqa: BLE001 - never report a tool crash as a failed capture
        print(f"analyze.py: {type(exc).__name__}: {exc}", file=sys.stderr)
        return EXIT_INCONCLUSIVE


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
