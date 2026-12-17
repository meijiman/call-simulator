import AVKit
import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            ContentView()
                .tabItem { Label("Calls", systemImage: "phone.fill") }
            RecordingsView()
                .tabItem { Label("Recordings", systemImage: "waveform.circle.fill") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
    }
}

private struct RecordingItem: Identifiable {
    let url: URL
    let createdAt: Date
    let byteCount: Int64

    var id: URL { url }
    var title: String { url.deletingPathExtension().lastPathComponent }
    var subtitle: String {
        let date = createdAt.formatted(date: .abbreviated, time: .standard)
        let size = ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
        return "\(date) • \(size) • \(url.pathExtension.uppercased())"
    }
}

private enum PlaybackRoutePreference: String, CaseIterable, Identifiable {
    case automatic
    case speaker
    case receiver

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .speaker: return "iPhone Speaker"
        case .receiver: return "iPhone Receiver"
        }
    }
}

private enum PlaybackGain: String, CaseIterable, Identifiable {
    case normal
    case boost
    case highBoost

    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "Normal (0 dB)"
        case .boost: return "Boost (+6 dB)"
        case .highBoost: return "High boost (+12 dB)"
        }
    }
    var decibels: Float {
        switch self {
        case .normal: return 0
        case .boost: return 6
        case .highBoost: return 12
        }
    }
}

private struct RecordingsView: View {
    @EnvironmentObject private var manager: CallManager
    @StateObject private var player = RecordingPlayer()
    @State private var recordings: [RecordingItem] = []

    var body: some View {
        NavigationStack {
            Group {
                if recordings.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "waveform.slash")
                            .font(.system(size: 44))
                            .foregroundStyle(.secondary)
                        Text("Chưa có bản ghi")
                            .font(.title3.bold())
                        Text("Các file microphone được tự động lưu khi dừng thu hoặc kết thúc cuộc gọi.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                } else {
                    List(recordings) { item in
                        HStack(spacing: 12) {
                            Button {
                                player.toggle(url: item.url)
                            } label: {
                                Image(systemName: player.isPlaying(item.url) ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 34))
                            }
                            .buttonStyle(.plain)
                            .disabled(manager.call != nil)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(item.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ShareLink(item: item.url) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                    .refreshable { loadRecordings() }
                }
            }
            .navigationTitle("Recordings")
            .safeAreaInset(edge: .bottom) {
                if manager.call != nil {
                    Text("Kết thúc cuộc gọi trước khi phát bản ghi")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(.thinMaterial)
                } else if let playbackError = player.errorMessage {
                    Text(playbackError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(.thinMaterial)
                }
            }
            .onAppear { loadRecordings() }
            .onReceive(NotificationCenter.default.publisher(for: .recordingDidSave)) { _ in
                loadRecordings()
            }
        }
    }

    private func loadRecordings() {
        guard let directory = try? FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            recordings = []
            return
        }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )) ?? []
        recordings = urls.compactMap { url in
            guard ["caf", "wav"].contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { return nil }
            return RecordingItem(
                url: url,
                createdAt: values.contentModificationDate ?? .distantPast,
                byteCount: Int64(values.fileSize ?? 0)
            )
        }
        .sorted { $0.createdAt > $1.createdAt }
    }
}

@MainActor
private final class RecordingPlayer: ObservableObject {
    @Published private var playingURL: URL?
    @Published private var playing = false
    @Published private(set) var errorMessage: String?
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let gainUnit = AVAudioUnitEQ(numberOfBands: 0)
    private var audioFile: AVAudioFile?
    private var playbackGeneration = 0

    init() {
        engine.attach(playerNode)
        engine.attach(gainUnit)
    }

    func toggle(url: URL) {
        if playingURL == url, playing {
            playerNode.pause()
            playing = false
            return
        }
        if playingURL == url, engine.isRunning {
            playerNode.play()
            playing = true
            return
        }
        do {
            stopPlayback()
            try configurePlaybackSession()
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            engine.connect(playerNode, to: gainUnit, format: format)
            engine.connect(gainUnit, to: engine.mainMixerNode, format: format)
            gainUnit.globalGain = selectedGain().decibels
            audioFile = file
            playbackGeneration += 1
            let generation = playbackGeneration
            playerNode.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in self?.playbackDidFinish(generation: generation) }
            }
            engine.prepare()
            try engine.start()
            playerNode.play()
            playingURL = url
            playing = true
            errorMessage = nil
        } catch {
            playingURL = nil
            playing = false
            errorMessage = "Không thể phát bản ghi: \(error.localizedDescription)"
        }
    }

    func isPlaying(_ url: URL) -> Bool {
        playingURL == url && playing
    }

    private func playbackDidFinish(generation: Int) {
        guard generation == playbackGeneration else { return }
        playing = false
        engine.stop()
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopPlayback() {
        playbackGeneration += 1
        playerNode.stop()
        engine.stop()
        engine.disconnectNodeOutput(playerNode)
        engine.disconnectNodeOutput(gainUnit)
        audioFile = nil
        playing = false
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
    }

    private func selectedGain() -> PlaybackGain {
        let rawValue = UserDefaults.standard.string(forKey: "playback.gain") ?? PlaybackGain.normal.rawValue
        return PlaybackGain(rawValue: rawValue) ?? .normal
    }

    private func configurePlaybackSession() throws {
        let session = AVAudioSession.sharedInstance()
        let rawValue = UserDefaults.standard.string(forKey: "playback.route") ?? PlaybackRoutePreference.automatic.rawValue
        let preference = PlaybackRoutePreference(rawValue: rawValue) ?? .automatic
        switch preference {
        case .automatic:
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        case .speaker:
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            try session.overrideOutputAudioPort(.speaker)
        case .receiver:
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            try session.setActive(true)
            try session.overrideOutputAudioPort(.none)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var manager: CallManager
    @State private var callerName = "Audio Test"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    statusCard
                    if manager.call == nil {
                        setupCard
                    } else {
                        ActiveCallControls(audio: manager.audio)
                    }
                    AudioDiagnosticsView(audio: manager.audio)
                }
                .padding()
            }
            .navigationTitle("Call Simulator")
            .alert("Không thể thực hiện", isPresented: errorBinding) {
                Button("OK") { manager.clearError() }
            } message: {
                Text(manager.errorMessage ?? "Lỗi không xác định")
            }
        }
    }

    private var statusCard: some View {
        VStack(spacing: 10) {
            Image(systemName: manager.call == nil ? "phone.connection" : "phone.fill")
                .font(.system(size: 42))
                .foregroundStyle(manager.call == nil ? Color.secondary : Color.green)
            Text(manager.call?.name ?? "Sẵn sàng test")
                .font(.title2.bold())
            Text(manager.call.map { "\($0.direction.rawValue) • \($0.phase.rawValue)" } ?? "Không cần SIM hoặc số điện thoại thứ hai")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
    }

    private var setupCard: some View {
        VStack(spacing: 14) {
            TextField("Tên người gọi", text: $callerName)
                .textFieldStyle(.roundedBorder)
            Button { manager.startOutgoing(name: callerName) } label: {
                Label("Bắt đầu cuộc gọi đi", systemImage: "phone.arrow.up.right.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Button { manager.simulateIncoming(name: callerName) } label: {
                Label("Giả lập cuộc gọi đến", systemImage: "phone.arrow.down.left.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button { manager.simulateIncoming(name: callerName, delay: 5) } label: {
                Label("Cuộc gọi đến sau 5 giây", systemImage: "timer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { manager.errorMessage != nil }, set: { if !$0 { manager.clearError() } })
    }
}

private struct ActiveCallControls: View {
    @EnvironmentObject private var manager: CallManager
    @ObservedObject var audio: AudioController

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 24) {
                controlButton(title: "Mute", icon: audio.isMuted ? "mic.slash.fill" : "mic.fill", active: audio.isMuted) {
                    manager.setMuted(!audio.isMuted)
                }
                VStack(spacing: 8) {
                    AVRoutePickerViewRepresentable()
                        .frame(width: 52, height: 52)
                    Text("Audio route").font(.caption)
                }
                controlButton(title: "Speaker", icon: "speaker.wave.2.fill", active: audio.isSpeakerEnabled) {
                    try? audio.setSpeaker(!audio.isSpeakerEnabled)
                }
            }
            Button(role: .destructive) { manager.endCall() } label: {
                Label("Kết thúc", systemImage: "phone.down.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
    }

    private func controlButton(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).frame(width: 52, height: 52)
                    .background(active ? Color.accentColor : Color.secondary.opacity(0.15), in: Circle())
                    .foregroundStyle(active ? .white : .primary)
                Text(title).font(.caption)
            }
        }
        .buttonStyle(.plain)
    }

}

private struct AudioDiagnosticsView: View {
    @ObservedObject var audio: AudioController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Audio diagnostics", systemImage: "waveform")
                .font(.headline)
            Text(audio.statusDescription)
                .font(.footnote.bold())
            Text(audio.routeDescription)
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
            ProgressView(value: Double(audio.microphoneLevel)) {
                Text("Microphone uplink")
            }
            Toggle("Phát test tone 440 Hz", isOn: $audio.isToneEnabled)
            Text(audio.recordingDescription)
                .font(.caption)
                .foregroundStyle(audio.isRecording ? Color.red : Color.secondary)
        }
        .padding()
        .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var manager: CallManager

    var body: some View {
        NavigationStack {
            Form {
                RecordingSettingsSection(audio: manager.audio)
                PlaybackSettingsSection()
                Section("Lưu ý") {
                    Text("Automatic dùng microphone của audio route hiện tại. Khi Head Unit kết nối bằng Bluetooth HFP, tên thiết bị sẽ xuất hiện trong danh sách Input.")
                    Text("Đổi input hoặc audio route trong lúc thu sẽ dừng và lưu file hiện tại để tránh hỏng bản ghi.")
                }
            }
            .navigationTitle("Settings")
        }
    }
}

private struct PlaybackSettingsSection: View {
    @AppStorage("playback.route") private var route = PlaybackRoutePreference.automatic.rawValue
    @AppStorage("playback.gain") private var gain = PlaybackGain.normal.rawValue

    var body: some View {
        Section("Playback") {
            Picker("Audio route", selection: $route) {
                ForEach(PlaybackRoutePreference.allCases) { preference in
                    Text(preference.title).tag(preference.rawValue)
                }
            }
            Picker("Playback gain", selection: $gain) {
                ForEach(PlaybackGain.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bluetooth / HU / AirPlay")
                    Text("Chọn bằng bảng route của iOS")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                AVRoutePickerViewRepresentable()
                    .frame(width: 44, height: 44)
            }
            Text("Automatic là mặc định và sử dụng output hệ thống đang chọn.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct RecordingSettingsSection: View {
    @ObservedObject var audio: AudioController

    var body: some View {
        Section("Recording") {
            Toggle("Cho phép thu âm", isOn: Binding(
                get: { audio.recordingEnabled },
                set: { audio.setRecordingEnabled($0) }
            ))
            Toggle("Tự động thu khi kết nối", isOn: Binding(
                get: { audio.autoRecordEnabled },
                set: { audio.setAutoRecordEnabled($0) }
            ))
            .disabled(!audio.recordingEnabled)

            Picker("Input", selection: Binding(
                get: { audio.preferredInputID },
                set: { audio.setPreferredInput($0) }
            )) {
                ForEach(audio.availableInputs) { input in
                    Text(input.name).tag(input.id)
                }
            }
            .disabled(!audio.recordingEnabled)

            Picker("Định dạng", selection: Binding(
                get: { audio.recordingFormat },
                set: { audio.setRecordingFormat($0) }
            )) {
                ForEach(AudioController.RecordingFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .disabled(!audio.recordingEnabled || audio.isRecording)

            Picker("Chất lượng", selection: Binding(
                get: { audio.recordingQuality },
                set: { audio.setRecordingQuality($0) }
            )) {
                ForEach(AudioController.RecordingQuality.allCases) { quality in
                    Text(quality.title).tag(quality)
                }
            }
            .disabled(!audio.recordingEnabled || audio.isRecording)

        }
    }
}

private struct AVRoutePickerViewRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.activeTintColor = .systemBlue
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
