# Putting Scanner

Putting Scanner reads a top-down video of a putting stroke and measures what the putter did: head speed through the stroke, face angle, path, where the ball met the face, and how the speed changed over time. It is the same set of readouts that systems such as PuttMotion show (tempo, back and follow length, face, path, ball direction, putter and ball speed), computed on-device from ordinary slow-motion video.

This folder holds two implementations of one algorithm.

| Folder | What it is | Status |
| --- | --- | --- |
| `python/` | Reference implementation (numpy + Pillow, ffmpeg for video files), CLI and tests | 11 tests pass against synthetic footage with known truth |
| `ios/` | SwiftUI iPhone app: record at 120/240 fps or import a video, set the ball and target line, analyse, view results | **Not compiled yet.** Written without access to Xcode; build it and run `PuttingScannerTests` first |

## What is measured

All values come from the frames. Positive angles mean "to the right of the target line, as the golfer sees it".

| Metric | Definition |
| --- | --- |
| Putter speed | Speed of the head centre at the moment of impact (mph, or m/s) |
| Velocity over time | Head speed and along-line speed for every frame, zero at impact |
| Face angle | Direction the face points at impact, against the target line |
| Path | Direction the head is travelling at impact, against the target line |
| Face to path | Face minus path |
| Ball direction, ball speed | Fitted from the first frames after the ball leaves |
| Smash factor | Ball speed divided by putter speed |
| Strike position | Where on the face the ball was hit, in mm, positive toward the toe |
| Face rotation at top | Face angle at the top of the backswing minus the angle at impact |
| Tempo | Backswing time and forward time (top of backswing to the end of the follow-through), in seconds, and their ratio, as PuttMotion shows it |
| Backswing : downswing | Backswing time over downswing time to impact. The 2:1 rhythm ratio that scoring targets |
| Back / follow | Distance the head travels back from, and forward past, its position at impact, measured along the target line |

## Beyond a single stroke

- **Confidence.** Every metric carries a 0 to 1 heuristic confidence from how much evidence was seen: head frames around impact, ball detections and their scatter, frame rate. Low values are flagged on the tile. It is not a statistical interval.
- **Scores.** Rhythm (backswing : downswing against a 2:1 target), face, path, face-to-path and strike are scored 0 to 100 with a rating word. The targets are adjustable (the Targets screen in the app, `--backswing-ratio`, `--face-zero-at` and friends in the CLI) and are starting points, not tour data.
- **Sessions.** The app saves every analysed putt to the current session automatically; mark it made, missed or remove it afterwards. A session shows per-metric mean, spread, min/max and trend per putt, a dot plot per metric, and make rate by distance. The CLI takes `--session file.json [--made|--missed] [--distance-ft N]` and `--summary file.json`; the app keeps sessions in a JSON file on the device.
- **Replay.** The app plays the clip at 0.1x to 1x with the head path drawn on it; the CLI writes the same with `--overlay out.mp4`.
- **Metronome.** The app clicks start, top and impact with an adjustable backswing:downswing ratio. The whole cycle is one looping audio buffer, so the clicks are sample-accurate; the on-screen lights can lag by a few tens of milliseconds.
- **Scope.** This is a stroke analyser. Rounds, strokes gained and course data are deliberately out of scope.

## How it works

1. **Scale.** The resting ball is found as the brightest round blob, and its known 42.67 mm (1.68 in) diameter gives pixels per inch. No ruler or calibration step is needed. The ball can also be tapped or given as `--ball X Y R`.
2. **Background.** A per-pixel median over the clip is the empty mat. The ball is painted out of it. A separate mat frame can be supplied with `--background`.
3. **Ball.** A brightness threshold and an opening that removes thin mat markings leave the ball as a disk. The first frame in which it is displaced from its rest position marks the launch. A line fitted through the first detections after launch gives ball direction, ball speed and, by extrapolating back to the rest position, the impact time to a fraction of a frame.
4. **Putter head.** Difference from the background, a closing to fill holes, then an opening wider than the shaft so only the head remains. The ball is cut out of the mask. The head's centre comes from the blob centroid, its long axis from second moments (or the minimum-area rectangle for squarish heads), and the face centre from the extent of the blob along that axis.
5. **Kinematics.** Local polynomial fits of the head position give velocity. Speed uses a short window. Path direction uses a longer cubic fit (about 0.2 s), because the sideways velocity is small and the outline's centroid has a systematic error of about a degree over a few frames.
6. **Toe or heel.** The shaft leaves from the heel, so the direction of the shaft pixels relative to the face axis says which end is the heel. When the shaft is not visible the side is assumed from handedness and a warning is shown.
7. **Tempo.** Top of backswing is where the along-line velocity crosses zero. Start of backswing is where speed rises past 8 % of its peak walking back from the top.

## Filming

- Camera directly above the ball, about 1.2 to 1.5 m up, long edge of the phone along the target line. In the app, enter the target-line angle if it is not horizontal.
- **120 or 240 fps.** At 30 fps the ball moves several centimetres per frame and the impact time is uncertain by tens of milliseconds. The app warns below 50 fps.
- Fixed focus and short exposure (bright light). The Record screen locks focus and picks the fastest format at 1080p.
- A mat that contrasts with a white ball and the head. A very bright head merges with the ball in the mask.
- If possible, start the clip with the putter still out of frame. The background is a median over time, so a putter resting at address for more than half of the clip becomes part of the "background". Pass `--background` with an empty-mat frame in that case.

## Python

```bash
cd python
pip install numpy pillow pytest
python -m pytest -q                              # about 100 s
python -m putting_scanner --demo                 # analyse a rendered stroke
python -m putting_scanner --render-demo demo.mp4 # write that stroke as a video
python -m putting_scanner clip.mp4 --fps 240 --target-angle 3 --json out.json --csv out.csv
```

Reading video files needs `ffmpeg` and `ffprobe` on the path. Slow-motion exports often carry a 30 fps timebase, so give the true capture rate with `--fps`.

## iOS

```bash
cd ios
python3 generate_xcodeproj.py   # regenerates PuttingScanner.xcodeproj
open PuttingScanner.xcodeproj
```

Pick your Team, change the bundle identifier from `com.example.PuttingScanner`, and run on a device (the simulator has no camera, but Import and Demo work). Requires iOS 17 and Xcode 16. Swift Charts draws the speed, path and face-angle plots.

`SyntheticStroke.swift` mirrors `python/putting_scanner/synth.py`, so the Swift tests in `PuttingScannerTests` run the same scenarios as the Python ones.

## Accuracy and limits

On synthetic footage at 120 fps (noise σ = 2 grey levels, 12 px/in) the Python tests require, and currently reach, roughly: impact time within 4 ms, face and path within 1°, ball direction within 1°, strike position within 4 mm, putter and ball speed within 8 %, tempo within 0.04 s, lengths within 0.6 in. A round trip through H.264 compression moved the path estimate by about 0.8°.

These numbers describe the renderer, not a real green. Things the synthetic footage does not contain, and that will need tuning on real clips:

- **Shadows and reflections.** A soft shadow beside the head enlarges the mask and shifts the centroid.
- **Head shape.** The face angle comes from the head's outline. Blade and mallet heads with sightlines, alignment aids or a curved back will bias it; the face angle is only as good as the assumption that the outline's long axis lies along the face.
- **Heel-side shaft hosel.** It shifts the face centre toward the heel by a few millimetres. Strike position is therefore best read as relative between strokes.
- **Target line.** Face, path and ball direction are measured against the line you give. A camera that is a degree off the line adds a degree to all three.
- **Head under the ball.** Very thin or very bright heads, or a head that touches the ball in the first frame, can merge with it.
- **Impact detection** depends on the ball launching cleanly. A ball that is not seen leaving produces a warning and impact is guessed from peak speed.

Every analysis returns a list of warnings; the CLI prints them and the app shows them above the charts.
