import XCTest
@testable import PuttingScanner

/// Renders synthetic top-down strokes with known ground truth and checks that the analyzer recovers them.
/// The same scenarios run in the Python reference implementation (python/tests/test_synthetic.py).
final class PuttingScannerTests: XCTestCase {

    /// Smaller frames than the Python tests so the debug build stays quick.
    private func spec(_ edit: (inout StrokeSpec) -> Void = { _ in }) -> StrokeSpec {
        var s = StrokeSpec()
        s.width = 480; s.height = 270; s.pxPerIn = 9
        edit(&s)
        return s
    }

    private func run(_ s: StrokeSpec, targetAngle: Double = 0) -> (StrokeResult, StrokeTruth) {
        let (frames, truth) = SyntheticStroke.render(s)
        var cfg = AnalysisConfig(fps: s.fps)
        cfg.targetAngleDeg = targetAngle
        cfg.rightHanded = s.rightHanded
        return (StrokeAnalyzer.analyze(frames: frames, config: cfg), truth)
    }

    private func check(_ r: StrokeResult, _ t: StrokeTruth,
                       face: Double = 1.0, path: Double = 1.4, ballDir: Double = 1.2, strike: Double = 5.0,
                       speed: Double = 0.1, tempo: Double = 0.05, length: Double = 0.7,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.pxPerIn, t.pxPerIn, accuracy: t.pxPerIn * 0.04, file: file, line: line)
        XCTAssertEqual(r.impactTimeS ?? -1, t.impactTimeS, accuracy: 0.006, file: file, line: line)
        XCTAssertEqual(r.faceDeg ?? .nan, t.faceDeg, accuracy: face, file: file, line: line)
        XCTAssertEqual(r.pathDeg ?? .nan, t.pathDeg, accuracy: path, file: file, line: line)
        XCTAssertEqual(r.ballDirDeg ?? .nan, t.ballDirDeg, accuracy: ballDir, file: file, line: line)
        XCTAssertEqual(r.strikeOffsetMm ?? .nan, t.strikeOffsetMm, accuracy: strike, file: file, line: line)
        XCTAssertEqual(r.putterSpeedMph ?? .nan, t.putterSpeedMph, accuracy: t.putterSpeedMph * speed, file: file, line: line)
        XCTAssertEqual(r.ballSpeedMph ?? .nan, t.ballSpeedMph, accuracy: t.ballSpeedMph * (speed + 0.03), file: file, line: line)
        XCTAssertEqual(r.tempoBackS ?? .nan, t.tempoBackS, accuracy: tempo, file: file, line: line)
        XCTAssertEqual(r.tempoDownS ?? .nan, t.tempoDownS, accuracy: tempo, file: file, line: line)
        XCTAssertEqual(r.backIn ?? .nan, t.backIn, accuracy: length, file: file, line: line)
        XCTAssertEqual(r.followIn ?? .nan, t.followIn, accuracy: length, file: file, line: line)
    }

    func testReferenceStroke() {
        let (r, t) = run(spec())
        check(r, t)
        XCTAssertTrue(r.strikeSideKnown)
        XCTAssertNotNil(r.series)
    }

    func testTargetPointingLeft() {
        let (r, t) = run(spec { $0.forwardDeg = 180; $0.faceDeg = -1.5; $0.pathDeg = -2.0 })
        check(r, t)
        XCTAssertLessThan(r.faceDeg ?? 0, 0)
        XCTAssertLessThan(r.pathDeg ?? 0, 0)
    }

    func testToeStrikeIsPositiveAndHeelStrikeNegative() {
        let (toe, toeTruth) = run(spec { $0.strikeOffsetIn = 0.35; $0.faceDeg = 0; $0.pathDeg = 0 })
        check(toe, toeTruth, strike: 6)
        XCTAssertGreaterThan(toe.strikeOffsetMm ?? 0, 0)
        let (heel, heelTruth) = run(spec { $0.strikeOffsetIn = -0.35; $0.faceDeg = 0; $0.pathDeg = 0 })
        check(heel, heelTruth, strike: 6)
        XCTAssertLessThan(heel.strikeOffsetMm ?? 0, 0)
    }

    func testLeftHandedGolfer() {
        let (r, t) = run(spec { $0.rightHanded = false; $0.strikeOffsetIn = 0.3 })
        check(r, t, strike: 6)
    }

    func testRotatedCameraUsesTargetAngle() {
        let (r, t) = run(spec { $0.forwardDeg = 12; $0.faceDeg = 1; $0.pathDeg = -1 }, targetAngle: 12)
        check(r, t)
    }

    func testLowFrameRateWarns() {
        let (r, _) = run(spec { $0.fps = 30 })
        XCTAssertTrue(r.warnings.contains { $0.contains("fps") })
        XCTAssertNotNil(r.putterSpeedMph)
    }

    func testEmptyMatReportsWarning() {
        let (frames, _) = SyntheticStroke.render(spec())
        let still = [GrayFrame](repeating: frames[0], count: 20)
        let r = StrokeAnalyzer.analyze(frames: still, config: AnalysisConfig(fps: 120))
        XCTAssertNil(r.putterSpeedMph)
        XCTAssertFalse(r.warnings.isEmpty)
    }

    func testLocalFitRecoversQuadratic() throws {
        let t = (0..<20).map { Double($0) * 0.01 }
        let y = t.map { 3 + 2 * $0 + 5 * $0 * $0 }
        let fit = try XCTUnwrap(StrokeAnalyzer.localFit(t: t, y: y, tc: 0.1, half: 0.1, order: 2))
        XCTAssertEqual(fit.value, 3 + 0.2 + 0.05, accuracy: 1e-6)
        XCTAssertEqual(fit.slope, 2 + 1.0, accuracy: 1e-6)
    }

    func testBlobLongAxisOfRotatedBar() throws {
        var m = Mask(width: 80, height: 80)
        let angle = 30.0 * .pi / 180
        for y in 0..<80 {
            for x in 0..<80 {
                let dx = Double(x) - 40, dy = Double(y) - 40
                let along = dx * cos(angle) + dy * sin(angle), across = -dx * sin(angle) + dy * cos(angle)
                if abs(along) < 25 && abs(across) < 6 { m[x, y] = true }
            }
        }
        let blob = try XCTUnwrap(Blob.label(m).first)
        XCTAssertEqual(blob.longAxis().angle, angle, accuracy: 0.03)
    }

    func testVideoRotationQuarterTurns() {
        var f = GrayFrame(width: 3, height: 2)
        f[0, 0] = 1; f[2, 1] = 9
        let r = VideoFrameReader.rotate(f, quarterTurns: 1)
        XCTAssertEqual(r.width, 2); XCTAssertEqual(r.height, 3)
        XCTAssertEqual(r[1, 0], 1)   // top-left moves to top-right
        XCTAssertEqual(r[0, 2], 9)   // bottom-right moves to bottom-left
        let back = VideoFrameReader.rotate(r, quarterTurns: -1)
        XCTAssertEqual(back.pixels, f.pixels)
    }
}

final class FeatureTests: XCTestCase {
    private func analyse(_ edit: (inout StrokeSpec) -> Void = { _ in }) -> (StrokeResult, StrokeTruth) {
        var s = StrokeSpec()
        s.width = 480; s.height = 270; s.pxPerIn = 9; s.faceRotationDegPerIn = 0.5
        edit(&s)
        let (frames, truth) = SyntheticStroke.render(s)
        return (StrokeAnalyzer.analyze(frames: frames, config: AnalysisConfig(fps: s.fps)), truth)
    }

    func testTempoIsBackOverForward() {
        let (r, t) = analyse()
        XCTAssertNotNil(r.tempoForwardS)
        XCTAssertGreaterThan(r.tempoForwardS ?? 0, r.tempoDownS ?? .infinity)
        XCTAssertEqual(r.backswingRatio ?? .nan, t.tempoBackS / t.tempoDownS, accuracy: 0.2)
        XCTAssertEqual(r.tempoRatio ?? .nan, (r.tempoBackS ?? 0) / (r.tempoForwardS ?? 1), accuracy: 1e-9)
    }

    @MainActor
    func testTargetsPersist() {
        let defaults = UserDefaults(suiteName: "targets-\(UUID().uuidString)")!
        let store = TargetsStore(defaults: defaults)
        store.targets.faceZeroAt = 5
        store.targets.backswingRatio = 2.2
        let again = TargetsStore(defaults: defaults)
        XCTAssertEqual(again.targets.faceZeroAt, 5)
        XCTAssertEqual(again.targets.backswingRatio, 2.2)
        again.reset()
        XCTAssertEqual(again.targets, Targets())
    }

    func testFaceRotationAtTop() {
        let (r, _) = analyse()
        XCTAssertEqual(r.faceRotationTopDeg ?? .nan, -3.65, accuracy: 1.0)
    }

    func testConfidenceDropsAtLowFrameRate() {
        let (good, _) = analyse()
        let (slow, _) = analyse { $0.fps = 30 }
        XCTAssertGreaterThan(good.confidence["putter_speed"] ?? 0, 0.8)
        XCTAssertGreaterThan(good.confidence["ball_dir"] ?? 0, 0.8)
        XCTAssertLessThan(slow.confidence["tempo"] ?? 1, good.confidence["tempo"] ?? 0)
    }

    func testScoringAndRatings() {
        XCTAssertEqual(Scoring.rating(90), "Very good")
        XCTAssertEqual(Scoring.rating(70), "Good")
        XCTAssertEqual(Scoring.rating(50), "Average")
        XCTAssertEqual(Scoring.rating(10), "Needs work")
        var r = StrokeResult(fps: 120)
        r.faceDeg = 0; r.pathDeg = 0; r.tempoBackS = 0.4; r.tempoDownS = 0.2
        let s = Scoring.score(r)
        XCTAssertEqual(s["face"]?.score ?? 0, 100, accuracy: 0.01)
        XCTAssertEqual(s["rhythm"]?.score ?? 0, 100, accuracy: 0.01)
        var loose = Targets(); loose.faceZeroAt = 6
        r.faceDeg = 3
        XCTAssertEqual(Scoring.score(r, targets: loose)["face"]?.score ?? 0, 50, accuracy: 0.01)
        r.faceDeg = 3
        XCTAssertEqual(Scoring.score(r)["face"]?.score ?? -1, 0, accuracy: 0.01)
    }

    func testSessionStatsAndBands() {
        var session = Session(name: "t")
        for (i, face) in [0.0, 1.0, 2.0, 3.0].enumerated() {
            var r = StrokeResult(fps: 120)
            r.faceDeg = face
            session.putts.append(Putt(result: r, made: i % 2 == 0, distanceFt: Double(4 + 4 * i)))
        }
        let st = session.stats { $0.faceDeg }
        XCTAssertEqual(st?.mean ?? .nan, 1.5, accuracy: 1e-9)
        XCTAssertEqual(st?.trendPerPutt ?? .nan, 1.0, accuracy: 1e-9)
        XCTAssertEqual(session.makeRate ?? .nan, 0.5, accuracy: 1e-9)
        XCTAssertEqual(session.makeRateByDistance.first, DistanceBand(label: "≤ 6.6 ft", made: 1, putts: 1))
        XCTAssertNil(Session.slope([1, 2]))
    }

    @MainActor
    func testSessionStorePersists() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SessionStore(url: url)
        var r = StrokeResult(fps: 120); r.faceDeg = 1.5
        store.add(Putt(result: r, made: true))
        let reloaded = SessionStore(url: url)
        XCTAssertEqual(reloaded.sessions.count, 1)
        XCTAssertEqual(reloaded.sessions[0].putts.first?.faceDeg, 1.5)
        XCTAssertEqual(reloaded.sessions[0].putts.first?.made, true)
    }
}

final class MetronomeTests: XCTestCase {
    func testCycleHasThreeClicksAtTheRightTimes() {
        let rate = 44100.0
        let s = StrokeMetronome.cycleSamples(total: 1.2, ratio: 2, pause: 1, sampleRate: rate)
        XCTAssertEqual(s.count, Int(2.2 * rate))
        // Backswing 0.8 s, downswing 0.4 s: clicks at 0, 0.8 and 1.2 s.
        func energy(at t: Double) -> Float {
            let start = Int(t * rate)
            return s[start..<(start + 1000)].reduce(0) { $0 + abs($1) }
        }
        XCTAssertGreaterThan(energy(at: 0.0), 1)
        XCTAssertGreaterThan(energy(at: 0.8), 1)
        XCTAssertGreaterThan(energy(at: 1.2), 1)
        XCTAssertEqual(energy(at: 0.4), 0, accuracy: 1e-6)
        XCTAssertEqual(energy(at: 1.8), 0, accuracy: 1e-6)
    }
}
