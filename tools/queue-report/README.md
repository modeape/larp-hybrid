# When recording and submission happen

Enable LARP_CARD_TIMES=1 and pass the log and a UTC interval to Python 3.9+.
The start is inclusive and the end is exclusive. A bound with `Z` or an offset
(`2026-01-01T09:00:00-03:00`), as frame-report takes, is moved to UTC. Such a
bound may also carry the seven fractional digits PowerShell writes with
`ToString('o')`; it then selects the lines frame-report selects. Output is
JSON on stdout.
Lines broken by Windows PowerShell's Tee-Object are put back together before
matching.

    python queue_timing.py run.log 2026-01-01T12:00:00 2026-01-01T12:02:00
    python -m unittest

The final bucket in framewaits.rs includes everything from 47 ms after
present onward. Percentages estimate the share of recorded operations or
submissions in that bucket using rounded counts weighted by report size.
These percentages describe timing. Missing totals give null. Call durations
can overlap and have their own frame coverage.
