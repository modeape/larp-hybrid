# Compare captured frames

Use Python 3.10+ with Pillow installed. Give two directories of PNGs and an
output directory to create. Keep captures and results outside the source tree.

```sh
python tools/frame-compare/compare_frames.py /outside/baseline /outside/candidate /outside/comparison
python -B -m unittest discover -s tools/frame-compare
```

Match the scene, camera, resolution, and rendering configuration before
recording. The tool pairs PNGs by relative filename. Choose matching views
and give them matching names if frame numbers differ across runs.

LARP can write screenshots with `LARP_CAPTURE=/outside/captures`.
By default it saves power-of-two frames at half size. `LARP_CAPTURE_FRAMES`
can list specific frame numbers separated by commas. With an on-demand
capture trigger (F7 in a diagnostics build, or a file named `now` in the
capture directory), a single positive integer also sets the number of
consecutive frames to capture, including the trigger frame. Inspect the
resulting images and select comparable views before running the comparison.

The tool accepts PNGs with up to 8 bits per sample. It rejects 16-bit PNGs
before creating the output directory because normalization to RGBA could
discard differences. The default comparison is exact 8-bit RGBA. `--channel-tolerance` sets the largest
per-channel difference to ignore when counting changed pixels.
`--max-changed-fraction` sets the permitted fraction of changed pixels per
frame. The report treats missing pairs and differing dimensions as failures
independently of these thresholds.

The output contains `frames.json` and image strips with the baseline,
candidate, and an amplified difference column. The report records the
unscaled mean and peak channel errors. Inspect the strips alongside the
numbers when assessing visual regressions. Exit status 0 indicates every
frame passed, 1 indicates a failed comparison, and 2 indicates an input or
tool error.
