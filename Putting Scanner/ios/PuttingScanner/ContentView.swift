import PhotosUI
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .home: HomeView()
                case .loading: ProgressScreen(title: "Reading video…")
                case .setup: SetupView()
                case .analysing: ProgressScreen(title: "Analysing stroke…")
                case .results: ResultsView()
                case .failed(let message): FailureView(message: message)
                }
            }
            .navigationTitle("Putting Scanner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.phase != .home {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Home") { model.reset() }
                    }
                }
            }
        }
    }
}

struct ProgressScreen: View {
    let title: String
    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(title).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FailureView: View {
    @EnvironmentObject var model: AppModel
    let message: String
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
            Text("Couldn't measure this stroke").font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Back") { model.reset() }.buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A video picked from the photo library, copied to a temporary file.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).mov")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var picked: PhotosPickerItem?
    @State private var showRecorder = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Film your putting stroke from directly above, then read the club head's speed, face angle, path and strike position off the frames.")
                    .foregroundStyle(.secondary)

                Button { showRecorder = true } label: {
                    Label("Record a stroke", systemImage: "video.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)

                PhotosPicker(selection: $picked, matching: .videos) {
                    Label("Import a video", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)

                Button { model.loadDemo() } label: {
                    Label("Try a demo stroke", systemImage: "play.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)

                GroupBox("Setup tips") {
                    VStack(alignment: .leading, spacing: 8) {
                        tip("Mount the phone about 1.2–1.5 m above the ball, camera pointing straight down.")
                        tip("Line the phone's long edge up with the target line.")
                        tip("Record at 120 or 240 fps. 30 fps is too slow to time the impact.")
                        tip("Keep the putter out of the frame for a moment before the stroke if you can.")
                        tip("Use a mat or green that contrasts with a white ball and the putter head.")
                    }
                    .font(.footnote)
                }

                HStack(spacing: 12) {
                    NavigationLink(destination: SessionsView()) {
                        Label("Sessions", systemImage: "list.bullet.rectangle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    NavigationLink(destination: MetronomeView()) {
                        Label("Metronome", systemImage: "metronome").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    NavigationLink(destination: SettingsView()) {
                        Label("Targets", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                }

                Picker("Units", selection: $model.units) {
                    ForEach(UnitPreference.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .padding()
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            model.phase = .loading
            Task {
                do {
                    if let movie = try await item.loadTransferable(type: PickedMovie.self) {
                        model.load(url: movie.url)
                    } else {
                        model.phase = .failed("That item could not be loaded as a video.")
                    }
                } catch {
                    model.phase = .failed(error.localizedDescription)
                }
                picked = nil
            }
        }
        .fullScreenCover(isPresented: $showRecorder) {
            RecorderView { url in
                showRecorder = false
                if let url { model.load(url: url) }
            }
        }
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(text)
        }
    }
}

struct RecorderView: View {
    @StateObject private var recorder = CameraRecorder()
    let onFinish: (URL?) -> Void

    var body: some View {
        ZStack {
            CameraPreview(session: recorder.session).ignoresSafeArea()
            // Alignment guide: the target line and a ring where the ball should sit.
            GeometryReader { geo in
                Path { p in
                    p.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                    p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
                }
                .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [6, 6]))
                Circle().stroke(.yellow, lineWidth: 2).frame(width: 34, height: 34)
                    .position(x: geo.size.width * 0.4, y: geo.size.height / 2)
            }
            .allowsHitTesting(false)

            VStack {
                HStack {
                    Button("Cancel") { recorder.stopRecording(); recorder.stopSession(); onFinish(nil) }
                        .padding(8).background(.ultraThinMaterial, in: Capsule())
                    Spacer()
                    if recorder.activeFPS > 0 {
                        Text("\(Int(recorder.activeFPS)) fps")
                            .font(.caption.monospacedDigit()).padding(8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                Spacer()
                if case .failed(let message) = recorder.state {
                    Text(message).font(.footnote).padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                Button {
                    if recorder.state == .recording { recorder.stopRecording() } else { recorder.startRecording() }
                } label: {
                    Circle().fill(recorder.state == .recording ? Color.red : Color.white)
                        .frame(width: 72, height: 72)
                        .overlay(Circle().stroke(.white, lineWidth: 4).frame(width: 84, height: 84))
                }
                .disabled(recorder.state != .ready && recorder.state != .recording)
                .padding(.bottom, 24)
            }
            .padding()
        }
        .task { await recorder.prepare() }
        .onChange(of: recorder.finishedURL) { _, url in
            if let url { recorder.stopSession(); onFinish(url) }
        }
    }
}
