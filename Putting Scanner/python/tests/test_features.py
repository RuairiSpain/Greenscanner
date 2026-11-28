"""Face rotation, confidence, scores, sessions and replay overlay."""
import numpy as np
import pytest

from putting_scanner import AnalysisConfig, analyze_frames
from putting_scanner.report import render_overlay, summary
from putting_scanner.scoring import Targets, rating, score_stroke
from putting_scanner.session import Session, summary_text
from putting_scanner.synth import StrokeSpec, render_stroke


@pytest.fixture(scope="module")
def reference():
    spec = StrokeSpec(width=480, height=270, px_per_in=9.0, face_rotation_deg_per_in=0.5)
    frames, truth = render_stroke(spec)
    return frames, truth, analyze_frames(frames, AnalysisConfig(fps=spec.fps))


def test_face_rotation_at_top(reference):
    _, truth, res = reference
    assert truth.face_rotation_top_deg == pytest.approx(-3.65)
    assert res.face_rotation_top_deg == pytest.approx(truth.face_rotation_top_deg, abs=1.0)


def test_confidence_is_high_for_clean_clip_and_lower_at_30fps(reference):
    _, _, res = reference
    assert res.confidence["putter_speed"] > 0.8
    assert res.confidence["ball_dir"] > 0.8
    assert res.confidence["strike"] > 0.8
    frames, _ = render_stroke(StrokeSpec(width=480, height=270, px_per_in=9.0, fps=30.0))
    slow = analyze_frames(frames, AnalysisConfig(fps=30.0))
    assert slow.confidence["tempo"] < res.confidence["tempo"]
    assert slow.confidence["putter_speed"] < res.confidence["putter_speed"]


def test_confidence_zero_when_ball_not_launched(reference):
    frames, _, _ = reference
    # Cut the clip before the ball is struck.
    short = frames[:100]
    res = analyze_frames(short, AnalysisConfig(fps=120.0))
    assert res.confidence.get("ball_dir", 0.0) == 0.0


def test_scores_and_ratings():
    assert rating(90) == "Very good" and rating(70) == "Good" and rating(50) == "Average" and rating(10) == "Needs work"
    frames, truth = render_stroke(StrokeSpec(width=480, height=270, px_per_in=9.0, face_deg=0.0, path_deg=0.0,
                                             t_back=0.40, t_down=0.20, back_in=6.0, follow_in=6.0))
    res = analyze_frames(frames, AnalysisConfig(fps=120.0))
    sc = score_stroke(res)
    assert sc["face"]["score"] > 80 and sc["path"]["score"] > 80
    assert sc["rhythm"]["score"] > 70         # about 2:1
    assert res.tempo_ratio is not None and res.backswing_ratio == pytest.approx(2.0, abs=0.3)
    loose = score_stroke(res, Targets(face_deg_zero_at=0.5))
    assert loose["face"]["score"] < sc["face"]["score"]


def test_session_summary_roundtrip(tmp_path, reference):
    _, _, res = reference
    s = Session(name="test")
    for i in range(4):
        r = analyze_frames(render_stroke(StrokeSpec(width=480, height=270, px_per_in=9.0, seed=i, path_deg=1.0 + i))[0],
                           AnalysisConfig(fps=120.0)) if i == 0 else res
        s.add(r, made=i % 2 == 0, distance_ft=4 + 4 * i)
    sm = s.summary()
    assert sm["putts"] == 4 and sm["made"] == 2 and sm["make_rate"] == 0.5
    assert sm["metrics"]["face_deg"]["n"] == 4
    assert "face_deg" in sm["metrics"] and sm["metrics"]["face_deg"]["std"] >= 0
    assert sm["make_rate_by_distance"]["<=6.6 ft"] == {"made": 1, "putts": 1}
    path = tmp_path / "s.json"
    s.save(str(path))
    loaded = Session.load(str(path))
    assert loaded.summary() == sm
    assert "Face angle" in summary_text(loaded)


def test_trend_detects_drift():
    from putting_scanner.session import _slope
    assert _slope([1, 2, 3, 4, 5]) == pytest.approx(1.0)
    assert _slope([1, 2]) is None


def test_overlay_frames(reference):
    frames, _, res = reference
    out = render_overlay(frames[:20], res)
    assert len(out) == 20 and out[0].shape == (270, 480, 3)


def test_summary_mentions_scores_and_rotation(reference):
    _, _, res = reference
    text = summary(res)
    assert "Scores:" in text and "Face rotation at top" in text
