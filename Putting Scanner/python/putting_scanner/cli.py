"""Command line interface: analyse a top-down putting video."""
from __future__ import annotations

import argparse
import json
import sys

import numpy as np

from .analyze import AnalysisConfig, analyze_frames
from .report import series_csv, summary


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="putting-scanner", description=__doc__)
    ap.add_argument("video", nargs="?", help="top-down putting video (any format ffmpeg reads)")
    ap.add_argument("--demo", action="store_true", help="analyse a rendered synthetic stroke instead of a file")
    ap.add_argument("--render-demo", metavar="OUT.mp4", help="write a synthetic top-down stroke to a video file and exit")
    ap.add_argument("--fps", type=float, help="override the frame rate (e.g. 240 for slow-motion exports)")
    ap.add_argument("--target-angle", type=float, default=0.0,
                    help="angle of the target line in the image, degrees clockwise from the +x axis (default 0)")
    ap.add_argument("--left-handed", action="store_true")
    ap.add_argument("--ball", type=float, nargs=3, metavar=("X", "Y", "R"),
                    help="ball centre and radius in working-resolution pixels (default: auto-detect)")
    ap.add_argument("--px-per-in", type=float, help="image scale if the ball size should not be used")
    ap.add_argument("--background", help="image of the mat without the putter (improves tracking)")
    ap.add_argument("--max-width", type=int, default=640, help="working resolution (default 640)")
    ap.add_argument("--overlay", metavar="OUT.mp4", help="write the clip with the putter path drawn on it")
    ap.add_argument("--session", metavar="FILE.json", help="append this putt to a session file (created if missing)")
    ap.add_argument("--made", action="store_true", help="with --session: the putt was holed")
    ap.add_argument("--missed", action="store_true", help="with --session: the putt was missed")
    ap.add_argument("--distance-ft", type=float, help="with --session: putt distance in feet")
    ap.add_argument("--tag", help="with --session: free label, e.g. the putter used")
    ap.add_argument("--summary", metavar="FILE.json", help="print the summary of a session file and exit")
    g = ap.add_argument_group("score targets (defaults are starting points, not tour data)")
    g.add_argument("--backswing-ratio", type=float, default=2.0, help="target backswing:downswing ratio (default 2.0)")
    g.add_argument("--backswing-tolerance", type=float, default=1.0, help="ratio error that scores 0 (default 1.0)")
    g.add_argument("--face-zero-at", type=float, default=3.0, help="|face| degrees that score 0 (default 3)")
    g.add_argument("--path-zero-at", type=float, default=4.0, help="|path| degrees that score 0 (default 4)")
    g.add_argument("--face-to-path-zero-at", type=float, default=3.0)
    g.add_argument("--strike-zero-at", type=float, default=15.0, help="|strike| mm that score 0 (default 15)")
    ap.add_argument("--json", help="write the full result, including time series, to this file")
    ap.add_argument("--csv", help="write the per-frame series to this file")
    args = ap.parse_args(argv)

    if args.summary:
        from .session import Session, summary_text
        print(summary_text(Session.load(args.summary)))
        return 0
    if args.render_demo:
        from .synth import StrokeSpec, render_stroke
        from .video import write_rgb
        frames, truth = render_stroke(StrokeSpec())
        write_rgb(args.render_demo, [np.repeat(f.astype(np.uint8)[..., None], 3, axis=2) for f in frames], 120)
        print(f"wrote {args.render_demo}; ground truth: {truth}")
        return 0
    if args.demo:
        from .synth import StrokeSpec, render_stroke
        frames, _ = render_stroke(StrokeSpec())
        fps = args.fps or 120.0
    elif args.video:
        from .video import read_gray
        frames, fps = read_gray(args.video, max_width=args.max_width)
        fps = args.fps or fps
    else:
        ap.error("give a video file or --demo")

    background = None
    if args.background:
        from PIL import Image
        img = Image.open(args.background).convert("L").resize((frames.shape[2], frames.shape[1]))
        background = np.asarray(img, dtype=np.float32)

    cfg = AnalysisConfig(
        fps=fps, target_angle_deg=args.target_angle, right_handed=not args.left_handed,
        ball=tuple(args.ball) if args.ball else None, px_per_in=args.px_per_in, background=background)
    res = analyze_frames(frames, cfg)
    from .scoring import Targets
    targets = Targets(backswing_ratio=args.backswing_ratio, backswing_tolerance=args.backswing_tolerance,
                      face_deg_zero_at=args.face_zero_at, path_deg_zero_at=args.path_zero_at,
                      face_to_path_zero_at=args.face_to_path_zero_at, strike_mm_zero_at=args.strike_zero_at)
    print(summary(res, targets))
    if args.overlay:
        from .report import render_overlay
        from .video import write_rgb
        write_rgb(args.overlay, render_overlay(frames, res), fps)
    if args.session:
        import os
        from .session import Session
        sess = Session.load(args.session) if os.path.exists(args.session) else Session(name=os.path.basename(args.session))
        sess.handed = "left" if args.left_handed else "right"
        sess.add(res, made=True if args.made else False if args.missed else None,
                 distance_ft=args.distance_ft, tag=args.tag)
        sess.save(args.session)
        print(f"\nsession {args.session}: {len(sess.putts)} putts")
    if args.json:
        with open(args.json, "w") as f:
            json.dump(res.to_dict(), f, indent=1)
    if args.csv:
        with open(args.csv, "w") as f:
            f.write(series_csv(res))
    return 0 if res.putter_speed_mph is not None else 1


if __name__ == "__main__":
    sys.exit(main())
