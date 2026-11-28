"""Result containers for a single analysed putting stroke."""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

IN_PER_S_TO_MPH = 3600.0 / 63360.0
IN_PER_S_TO_MS = 0.0254
MM_PER_IN = 25.4


@dataclass
class StrokeSeries:
    """Per-frame signals. Time is in seconds relative to impact."""
    t: np.ndarray
    along_in: np.ndarray      # head position along the target line, 0 at impact, + toward the target
    lateral_in: np.ndarray    # head position across the line, + golfer's right
    speed_mph: np.ndarray
    along_speed_mph: np.ndarray
    face_deg: np.ndarray      # face angle vs target line, + aimed right
    tracked: np.ndarray       # bool, head found in this frame
    x_px: np.ndarray | None = None   # head centre in working-resolution pixels (for replay overlays)
    y_px: np.ndarray | None = None

    def to_dict(self) -> dict:
        def clean(a: np.ndarray) -> list:
            return [None if not np.isfinite(v) else round(float(v), 4) for v in a]
        d = {
            "t_s": clean(self.t),
            "along_in": clean(self.along_in),
            "lateral_in": clean(self.lateral_in),
            "speed_mph": clean(self.speed_mph),
            "along_speed_mph": clean(self.along_speed_mph),
            "face_deg": clean(self.face_deg),
            "tracked": [bool(v) for v in self.tracked],
        }
        if self.x_px is not None and self.y_px is not None:
            d["x_px"] = clean(self.x_px)
            d["y_px"] = clean(self.y_px)
        return d


@dataclass
class StrokeResult:
    fps: float
    px_per_in: float
    impact_time_s: float | None = None          # seconds from clip start
    tempo_back_s: float | None = None
    tempo_down_s: float | None = None            # top of backswing to impact
    tempo_forward_s: float | None = None         # top of backswing to the end of the follow-through
    back_in: float | None = None
    follow_in: float | None = None
    face_deg: float | None = None                # at impact, + aimed right of target line
    path_deg: float | None = None                # at impact, + travelling right of target line
    ball_dir_deg: float | None = None            # + right of target line
    putter_speed_mph: float | None = None
    ball_speed_mph: float | None = None
    strike_offset_mm: float | None = None        # + toward toe, - toward heel
    strike_side_known: bool = False              # False: toe/heel sign is a guess
    face_rotation_top_deg: float | None = None   # face angle at the top of the backswing minus at impact
    confidence: dict = field(default_factory=dict)   # metric name -> 0..1
    series: StrokeSeries | None = None
    warnings: list[str] = field(default_factory=list)

    @property
    def tempo_ratio(self) -> float | None:
        """Backswing time divided by forward-swing time (top to end of follow-through), as PuttMotion shows it."""
        if self.tempo_back_s and self.tempo_forward_s:
            return self.tempo_back_s / self.tempo_forward_s
        return None

    @property
    def backswing_ratio(self) -> float | None:
        """Backswing time divided by downswing time to impact: the 2:1 rhythm ratio coaches talk about."""
        if self.tempo_back_s and self.tempo_down_s:
            return self.tempo_back_s / self.tempo_down_s
        return None

    @property
    def face_to_path_deg(self) -> float | None:
        if self.face_deg is None or self.path_deg is None:
            return None
        return self.face_deg - self.path_deg

    @property
    def smash_factor(self) -> float | None:
        if self.ball_speed_mph and self.putter_speed_mph:
            return self.ball_speed_mph / self.putter_speed_mph
        return None

    def to_dict(self, include_series: bool = True) -> dict:
        def r(v, n=2):
            return None if v is None else round(float(v), n)
        d = {
            "fps": self.fps,
            "px_per_in": r(self.px_per_in, 3),
            "impact_time_s": r(self.impact_time_s, 4),
            "tempo_back_s": r(self.tempo_back_s, 3),
            "tempo_down_s": r(self.tempo_down_s, 3),
            "tempo_forward_s": r(self.tempo_forward_s, 3),
            "tempo_ratio": r(self.tempo_ratio),
            "backswing_ratio": r(self.backswing_ratio),
            "back_in": r(self.back_in),
            "follow_in": r(self.follow_in),
            "face_deg": r(self.face_deg),
            "path_deg": r(self.path_deg),
            "face_to_path_deg": r(self.face_to_path_deg),
            "ball_dir_deg": r(self.ball_dir_deg),
            "putter_speed_mph": r(self.putter_speed_mph),
            "ball_speed_mph": r(self.ball_speed_mph),
            "smash_factor": r(self.smash_factor),
            "strike_offset_mm": r(self.strike_offset_mm, 1),
            "strike_side_known": self.strike_side_known,
            "face_rotation_top_deg": r(self.face_rotation_top_deg),
            "confidence": {k: round(float(v), 2) for k, v in self.confidence.items()},
            "warnings": list(self.warnings),
        }
        if include_series and self.series is not None:
            d["series"] = self.series.to_dict()
        return d
