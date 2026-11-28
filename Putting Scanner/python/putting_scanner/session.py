"""A practice session: several putts, with spread, consistency and trend per metric."""
from __future__ import annotations

import json
import statistics
from dataclasses import dataclass, field
from datetime import datetime, timezone

from .models import StrokeResult

METRICS = {
    "face_deg": "Face angle (deg)",
    "path_deg": "Path (deg)",
    "face_to_path_deg": "Face to path (deg)",
    "ball_dir_deg": "Ball direction (deg)",
    "putter_speed_mph": "Putter speed (mph)",
    "ball_speed_mph": "Ball speed (mph)",
    "backswing_ratio": "Backswing ratio (back:down)",
    "tempo_ratio": "Tempo (back / forward)",
    "back_in": "Backswing length (in)",
    "follow_in": "Follow-through (in)",
    "strike_offset_mm": "Strike offset (mm, + toe)",
    "face_rotation_top_deg": "Face rotation at top (deg)",
}


@dataclass
class Putt:
    metrics: dict[str, float | None]
    made: bool | None = None
    distance_ft: float | None = None
    tag: str | None = None
    timestamp: str = field(default_factory=lambda: datetime.now(timezone.utc).isoformat(timespec="seconds"))

    def to_dict(self) -> dict:
        return {"metrics": self.metrics, "made": self.made, "distance_ft": self.distance_ft,
                "tag": self.tag, "timestamp": self.timestamp}

    @staticmethod
    def from_dict(d: dict) -> "Putt":
        return Putt(metrics=d["metrics"], made=d.get("made"), distance_ft=d.get("distance_ft"),
                    tag=d.get("tag"), timestamp=d.get("timestamp", ""))


def _slope(values: list[float]) -> float | None:
    """Least-squares change per putt."""
    n = len(values)
    if n < 3:
        return None
    xm = (n - 1) / 2
    ym = sum(values) / n
    den = sum((i - xm) ** 2 for i in range(n))
    return sum((i - xm) * (v - ym) for i, v in enumerate(values)) / den


@dataclass
class Session:
    name: str = ""
    handed: str = "right"
    putts: list[Putt] = field(default_factory=list)

    def add(self, res: StrokeResult, made: bool | None = None, distance_ft: float | None = None,
            tag: str | None = None) -> Putt:
        d = res.to_dict(include_series=False)
        putt = Putt(metrics={k: d.get(k) for k in METRICS}, made=made, distance_ft=distance_ft, tag=tag)
        self.putts.append(putt)
        return putt

    def values(self, metric: str) -> list[float]:
        return [p.metrics[metric] for p in self.putts if p.metrics.get(metric) is not None]

    def summary(self) -> dict:
        stats: dict[str, dict] = {}
        for key in METRICS:
            v = self.values(key)
            if not v:
                continue
            stats[key] = {
                "n": len(v),
                "mean": round(statistics.fmean(v), 3),
                "std": round(statistics.pstdev(v), 3) if len(v) > 1 else 0.0,
                "min": round(min(v), 3),
                "max": round(max(v), 3),
                "trend_per_putt": None if _slope(v) is None else round(_slope(v), 4),
            }
        made = [p.made for p in self.putts if p.made is not None]
        return {
            "name": self.name,
            "putts": len(self.putts),
            "made": sum(made) if made else None,
            "make_rate": round(sum(made) / len(made), 3) if made else None,
            "make_rate_by_distance": self._make_rate_by_distance(),
            "metrics": stats,
        }

    def _make_rate_by_distance(self) -> dict[str, dict]:
        bands = [("<=6.6 ft", 0, 6.6), ("6.6-16.4 ft", 6.6, 16.4), (">16.4 ft", 16.4, 1e9)]
        out = {}
        for label, lo, hi in bands:
            sel = [p for p in self.putts if p.made is not None and p.distance_ft is not None
                   and (lo < p.distance_ft <= hi or (lo == 0 and p.distance_ft <= hi))]
            if sel:
                out[label] = {"made": sum(bool(p.made) for p in sel), "putts": len(sel)}
        return out

    def to_dict(self) -> dict:
        return {"name": self.name, "handed": self.handed, "putts": [p.to_dict() for p in self.putts]}

    @staticmethod
    def from_dict(d: dict) -> "Session":
        return Session(name=d.get("name", ""), handed=d.get("handed", "right"),
                       putts=[Putt.from_dict(p) for p in d.get("putts", [])])

    def save(self, path: str) -> None:
        with open(path, "w") as f:
            json.dump(self.to_dict(), f, indent=1)

    @staticmethod
    def load(path: str) -> "Session":
        with open(path) as f:
            return Session.from_dict(json.load(f))


def summary_text(s: Session) -> str:
    sm = s.summary()
    lines = [f"{sm['name'] or 'Session'}: {sm['putts']} putts"
             + (f", {sm['made']} made ({sm['make_rate']:.0%})" if sm["made"] is not None else "")]
    w = max(len(v) for v in METRICS.values())
    lines.append(f"{'':<{w}}  {'mean':>8} {'std':>7} {'min':>8} {'max':>8} {'trend/putt':>11}")
    for key, st in sm["metrics"].items():
        tr = "" if st["trend_per_putt"] is None else f"{st['trend_per_putt']:+.3f}"
        lines.append(f"{METRICS[key]:<{w}}  {st['mean']:>8.2f} {st['std']:>7.2f} {st['min']:>8.2f} {st['max']:>8.2f} {tr:>11}")
    for band, c in sm["make_rate_by_distance"].items():
        lines.append(f"  {band}: {c['made']}/{c['putts']}")
    return "\n".join(lines)
