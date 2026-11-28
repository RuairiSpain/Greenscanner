"""End-to-end checks: render synthetic top-down strokes with known truth and recover the metrics."""
import numpy as np
import pytest

from putting_scanner import AnalysisConfig, analyze_frames
from putting_scanner.synth import StrokeSpec, render_stroke


def run(spec: StrokeSpec, **cfg):
    frames, truth = render_stroke(spec)
    res = analyze_frames(frames, AnalysisConfig(fps=spec.fps, **cfg))
    return res, truth


def check(res, truth, *, face=0.8, path=1.2, ball_dir=1.0, strike=4.0, speed=0.08, tempo=0.04, length=0.6):
    assert res.px_per_in == pytest.approx(truth.px_per_in, rel=0.03)
    assert res.impact_time_s == pytest.approx(truth.impact_time_s, abs=0.004)
    assert res.face_deg == pytest.approx(truth.face_deg, abs=face)
    assert res.path_deg == pytest.approx(truth.path_deg, abs=path)
    assert res.ball_dir_deg == pytest.approx(truth.ball_dir_deg, abs=ball_dir)
    assert res.strike_offset_mm == pytest.approx(truth.strike_offset_mm, abs=strike)
    assert res.putter_speed_mph == pytest.approx(truth.putter_speed_mph, rel=speed)
    assert res.ball_speed_mph == pytest.approx(truth.ball_speed_mph, rel=speed + 0.02)
    assert res.tempo_back_s == pytest.approx(truth.tempo_back_s, abs=tempo)
    assert res.tempo_down_s == pytest.approx(truth.tempo_down_s, abs=tempo)
    assert res.tempo_forward_s == pytest.approx(truth.tempo_forward_s, abs=0.07)
    assert res.back_in == pytest.approx(truth.back_in, abs=length)
    assert res.follow_in == pytest.approx(truth.follow_in, abs=length)


def test_reference_stroke():
    res, truth = run(StrokeSpec())
    check(res, truth)
    assert res.strike_side_known
    assert res.series is not None and res.series.t.shape == res.series.speed_mph.shape


def test_target_pointing_left_mirrors_nothing():
    # Same stroke filmed with the target on the left of the image (as in the reference videos).
    res, truth = run(StrokeSpec(forward_deg=180.0, face_deg=-1.5, path_deg=-2.0), target_angle_deg=0.0)
    check(res, truth)
    assert res.face_deg < 0 and res.path_deg < 0


@pytest.mark.parametrize("offset_in,expected_sign", [(0.35, 1), (-0.35, -1)])
def test_toe_and_heel_strikes(offset_in, expected_sign):
    res, truth = run(StrokeSpec(strike_offset_in=offset_in, face_deg=0.0, path_deg=0.0))
    check(res, truth, strike=4.5)
    assert np.sign(res.strike_offset_mm) == expected_sign


def test_left_handed_golfer():
    res, truth = run(StrokeSpec(right_handed=False, strike_offset_in=0.3))
    check(res, truth, strike=4.5)


def test_fast_stroke_and_open_face():
    spec = StrokeSpec(back_in=9.0, follow_in=7.0, t_back=0.55, t_down=0.30, face_deg=-2.5, path_deg=2.5)
    res, truth = run(spec)
    check(res, truth, speed=0.1)
    assert res.face_to_path_deg == pytest.approx(-5.0, abs=1.5)


def test_rotated_camera_with_target_angle():
    # Camera not aligned with the target line: the user supplies the line angle.
    res, truth = run(StrokeSpec(forward_deg=12.0, face_deg=1.0, path_deg=-1.0), target_angle_deg=12.0)
    check(res, truth)


def test_240fps():
    res, truth = run(StrokeSpec(fps=240.0, width=480, height=270, px_per_in=9.0))
    check(res, truth, speed=0.1, strike=5.0)


def test_low_fps_warns_but_still_runs():
    res, truth = run(StrokeSpec(fps=30.0))
    assert any("fps" in w for w in res.warnings)
    assert res.putter_speed_mph is not None
    assert res.putter_speed_mph == pytest.approx(truth.putter_speed_mph, rel=0.25)


def test_no_putter_reports_warning():
    frames, _ = render_stroke(StrokeSpec())
    still = np.repeat(frames[:1], 20, axis=0)
    res = analyze_frames(still, AnalysisConfig(fps=120))
    assert res.putter_speed_mph is None
    assert res.warnings


def test_velocity_profile_shape():
    res, truth = run(StrokeSpec())
    s = res.series
    # Along-line velocity is negative on the backswing, positive after the transition.
    assert np.nanmin(s.along_speed_mph) < -0.3
    assert np.nanmax(s.along_speed_mph) > 1.0
    # The speed trace passes through the impact speed at t = 0.
    k = int(np.argmin(np.abs(s.t)))
    assert s.speed_mph[k] == pytest.approx(truth.putter_speed_mph, rel=0.2)
    assert s.tracked.mean() > 0.9
