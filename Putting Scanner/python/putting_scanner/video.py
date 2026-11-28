"""Video input/output through the ffmpeg command line tools."""
from __future__ import annotations

import json
import shutil
import subprocess
from fractions import Fraction

import numpy as np


def _need(tool: str) -> str:
    path = shutil.which(tool)
    if path is None:
        raise RuntimeError(f"{tool} not found; install ffmpeg to read video files")
    return path


def probe(path: str) -> dict:
    out = subprocess.run(
        [_need("ffprobe"), "-v", "error", "-select_streams", "v:0",
         "-show_entries", "stream=width,height,avg_frame_rate,r_frame_rate,nb_frames,duration",
         "-of", "json", path],
        capture_output=True, text=True, check=True).stdout
    s = json.loads(out)["streams"][0]
    rate = Fraction(s.get("avg_frame_rate") or s["r_frame_rate"])
    if rate == 0:
        rate = Fraction(s["r_frame_rate"])
    return {"width": int(s["width"]), "height": int(s["height"]), "fps": float(rate)}


def read_gray(path: str, max_width: int = 640, max_frames: int | None = None) -> tuple[np.ndarray, float]:
    """Decode a video to a (n, h, w) float32 array of grayscale frames. Returns (frames, fps)."""
    info = probe(path)
    scale = min(1.0, max_width / info["width"])
    w = int(round(info["width"] * scale / 2) * 2)
    h = int(round(info["height"] * scale / 2) * 2)
    cmd = [_need("ffmpeg"), "-v", "error", "-i", path, "-vf", f"scale={w}:{h},format=gray",
           "-f", "rawvideo", "-pix_fmt", "gray"]
    if max_frames:
        cmd += ["-frames:v", str(max_frames)]
    cmd.append("-")
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    n = len(raw) // (w * h)
    frames = np.frombuffer(raw[: n * w * h], dtype=np.uint8).reshape(n, h, w).astype(np.float32)
    return frames, info["fps"]


def write_rgb(path: str, frames: list[np.ndarray], fps: float) -> None:
    """Encode a list of (h, w, 3) uint8 frames to an H.264 mp4."""
    h, w, _ = frames[0].shape
    proc = subprocess.Popen(
        [_need("ffmpeg"), "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}",
         "-r", str(fps), "-i", "-", "-pix_fmt", "yuv420p", "-c:v", "libx264", path],
        stdin=subprocess.PIPE)
    assert proc.stdin is not None
    for f in frames:
        proc.stdin.write(np.ascontiguousarray(f).tobytes())
    proc.stdin.close()
    if proc.wait() != 0:
        raise RuntimeError("ffmpeg failed to encode the overlay video")
