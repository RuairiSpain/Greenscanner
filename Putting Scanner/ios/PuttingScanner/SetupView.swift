import SwiftUI

/// Shows the first frame so the ball and the target line can be confirmed before analysis.
struct SetupView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let clip = model.clip, let frame = clip.frames.first, let image = frame.uiImage() {
                    FrameCanvas(image: image, frameWidth: frame.width, frameHeight: frame.height)
                    HStack {
                        Text("\(clip.frames.count) frames at \(Int(clip.fps.rounded())) fps")
                        Spacer()
                        Text("\(frame.width)×\(frame.height)")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if clip.fps < 90 {
                        Label("Low frame rate: impact timing and ball speed will be rough. Use 120 or 240 fps.", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }

                if model.detectedBall == nil {
                    Label("Ball not found. Tap it in the picture.", systemImage: "hand.tap")
                        .font(.footnote).foregroundStyle(.orange)
                } else {
                    Text("Ball found. Tap the picture to pick a different ball.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                GroupBox("Target line") {
                    VStack(alignment: .leading) {
                        Text("Angle of the target line in the picture: \(model.targetAngleDeg, specifier: "%.1f")°")
                            .font(.footnote.monospacedDigit())
                        Slider(value: $model.targetAngleDeg, in: -45...45, step: 0.5)
                        Text("0° means the target line is horizontal. Angles are measured clockwise. Face, path and ball direction are reported against this line.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Picker("Golfer", selection: $model.rightHanded) {
                    Text("Right-handed").tag(true)
                    Text("Left-handed").tag(false)
                }
                .pickerStyle(.segmented)

                Button {
                    model.analyse()
                } label: {
                    Label("Analyse stroke", systemImage: "waveform.path.ecg").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(model.detectedBall == nil)
            }
            .padding()
        }
    }
}

/// The frame with the detected ball and the target line drawn on it. Tapping sets the ball.
struct FrameCanvas: View {
    @EnvironmentObject var model: AppModel
    let image: UIImage
    let frameWidth: Int
    let frameHeight: Int

    var body: some View {
        GeometryReader { geo in
            let scale = geo.size.width / CGFloat(frameWidth)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().interpolation(.medium)
                    .frame(width: geo.size.width, height: CGFloat(frameHeight) * scale)
                if let ball = model.detectedBall {
                    Circle().stroke(Color.yellow, lineWidth: 2)
                        .frame(width: CGFloat(ball.r * 2) * scale, height: CGFloat(ball.r * 2) * scale)
                        .position(x: CGFloat(ball.x) * scale, y: CGFloat(ball.y) * scale)
                    Path { p in
                        let angle = model.targetAngleDeg * .pi / 180
                        let cx = CGFloat(ball.x) * scale, cy = CGFloat(ball.y) * scale
                        let len = geo.size.width
                        p.move(to: CGPoint(x: cx - len * CGFloat(cos(angle)), y: cy - len * CGFloat(sin(angle))))
                        p.addLine(to: CGPoint(x: cx + len * CGFloat(cos(angle)), y: cy + len * CGFloat(sin(angle))))
                    }
                    .stroke(Color.cyan.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                model.setBallHint(CGPoint(x: location.x / scale, y: location.y / scale))
            }
        }
        .aspectRatio(CGFloat(frameWidth) / CGFloat(frameHeight), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
