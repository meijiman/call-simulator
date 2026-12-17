import AVFoundation
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var manager: CallManager

    var body: some View {
        TabView {
            ContentView()
                .tabItem { Label("Calls", systemImage: "phone.fill") }
            RecentsView()
                .tabItem { Label("Recents", systemImage: "clock.fill") }
            RecordingsView()
                .tabItem { Label("Recordings", systemImage: "waveform.circle.fill") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .fullScreenCover(isPresented: Binding(
            get: { manager.call?.direction == .outgoing },
            set: { _ in }
        )) {
            OutgoingCallView(manager: manager, audio: manager.audio)
                .interactiveDismissDisabled()
        }
    }
}
private struct OutgoingCallView: View {
    @ObservedObject var manager: CallManager
    @ObservedObject var audio: AudioController

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.15, green: 0.17, blue: 0.21), .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Text(manager.call?.name ?? "Audio Test")
                        .font(.system(size: 34, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    outgoingCallStatus
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.top, 58)

                Spacer()

                AudioDiagnosticsView(audio: audio)
                    .colorScheme(.dark)

                Text("Mở Dynamic Island hoặc thanh trạng thái để dùng điều khiển cuộc gọi của iOS.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.top, 14)

                Spacer()
            }
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private var outgoingCallStatus: some View {
        if let startedAt = manager.call?.startedAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(duration(from: startedAt, to: context.date))
            }
        } else {
            Text(manager.call?.phase.rawValue ?? "Đang gọi…")
        }
    }

    private func duration(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

private struct RecentsView: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case missed = "Missed"
        var id: String { rawValue }
    }

    @EnvironmentObject private var manager: CallManager
    @State private var filter: Filter = .all
    @State private var selectedRecent: RecentCall?

    private var displayedCalls: [RecentCall] {
        switch filter {
        case .all: return manager.recentCalls
        case .missed: return manager.recentCalls.filter(\.isMissed)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Recents filter", selection: $filter) {
                    ForEach(Filter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
                .padding(.vertical, 8)

                if displayedCalls.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Text(filter == .missed ? "No Missed Calls" : "No Recents")
                            .font(.title3.bold())
                        Text(filter == .missed
                             ? "Missed calls will appear here."
                             : "Your simulated call history will appear here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Spacer()
                    }
                    .padding()
                } else {
                    List {
                        ForEach(displayedCalls) { recent in
                            HStack(spacing: 10) {
                                Button {
                                    manager.callRecent(recent)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: recent.direction == .incoming
                                              ? "phone.arrow.down.left"
                                              : "phone.arrow.up.right")
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(recent.isMissed ? Color.red : Color.secondary)
                                            .frame(width: 20)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(recent.name)
                                                .font(.body.weight(.semibold))
                                                .foregroundStyle(recent.isMissed ? Color.red : Color.primary)
                                                .lineLimit(1)
                                            Text("Call Simulator Audio")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(recentDateLabel(recent.date))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(manager.call != nil)

                                Button {
                                    selectedRecent = recent
                                } label: {
                                    Image(systemName: "info.circle")
                                        .font(.title3)
                                        .foregroundStyle(.blue)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Call information")
                            }
                            .padding(.vertical, 3)
                        }
                        .onDelete { offsets in
                            manager.deleteRecents(at: offsets, from: displayedCalls)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Recents")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    EditButton()
                        .disabled(displayedCalls.isEmpty)
                }
            }
            .sheet(item: $selectedRecent) { recent in
                RecentCallInfoView(recent: recent) {
                    selectedRecent = nil
                    manager.callRecent(recent)
                }
            }
        }
    }

    private func recentDateLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.month(.defaultDigits).day())
    }
}

private struct RecentCallInfoView: View {
    let recent: RecentCall
    let callBack: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 82))
                    .foregroundStyle(.secondary)
                Text(recent.name)
                    .font(.title2.bold())
                Button(action: callBack) {
                    VStack(spacing: 6) {
                        Image(systemName: "phone.fill")
                            .font(.title2)
                        Text("call").font(.caption)
                    }
                    .frame(width: 72, height: 62)
                }
                .buttonStyle(.bordered)

                Form {
                    LabeledContent("Direction", value: recent.direction.rawValue)
                    LabeledContent("Date", value: recent.date.formatted(date: .long, time: .shortened))
                    LabeledContent("Service", value: "Call Simulator Audio")
                }
                .scrollContentBackground(.hidden)
            }
            .padding(.top, 24)
            .navigationTitle("Call Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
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
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        try session.overrideOutputAudioPort(.speaker)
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
                CallSimulationSettingsSection(audio: manager.audio)
                RecordingSettingsSection(audio: manager.audio)
                PlaybackSettingsSection()
                Section("Lưu ý") {
                    Text("Recording luôn dùng microphone của audio route hiện tại: iPhone hoặc Head Unit qua Bluetooth HFP.")
                    Text("Đổi audio route trong lúc thu sẽ dừng và lưu file hiện tại để tránh hỏng bản ghi.")
                }
            }
            .navigationTitle("Settings")
        }
    }
}

private struct CallSimulationSettingsSection: View {
    @ObservedObject var audio: AudioController

    var body: some View {
        Section("Call Simulation") {
            Toggle("Phát âm thanh mô phỏng", isOn: $audio.isToneEnabled)
            Text("Phát test tone 440 Hz để mô phỏng giọng nói hoặc âm thanh nhận được từ người ở đầu dây bên kia. Dùng tùy chọn này để kiểm tra đường downlink từ cuộc gọi tới loa iPhone hoặc Head Unit.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct PlaybackSettingsSection: View {
    @AppStorage("playback.gain") private var gain = PlaybackGain.normal.rawValue

    var body: some View {
        Section("Playback") {
            Picker("Playback gain", selection: $gain) {
                ForEach(PlaybackGain.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
            Text("Bản ghi luôn phát qua loa ngoài iPhone để kiểm tra nhanh âm thanh đã thu.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct RecordingSettingsSection: View {
    @ObservedObject var audio: AudioController

    var body: some View {
        Section("Recording") {
            Toggle("Thu âm cuộc gọi", isOn: Binding(
                get: { audio.recordingEnabled },
                set: { audio.setRecordingEnabled($0) }
            ))
            Text("Khi bật, app tự động thu input của audio route hiện tại và lưu file khi cuộc gọi kết thúc.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
