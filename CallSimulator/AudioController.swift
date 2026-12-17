import AVFoundation
import Combine

@MainActor
final class AudioController: NSObject, ObservableObject {
    struct InputOption: Identifiable, Hashable {
        let id: String
        let name: String
    }

    enum RecordingFormat: String, CaseIterable, Identifiable {
        case caf
        case wav

        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
    }

    enum RecordingQuality: String, CaseIterable, Identifiable {
        case standard
        case high

        var id: String { rawValue }
        var title: String {
            switch self {
            case .standard: return "Standard (16-bit)"
            case .high: return "High (32-bit float)"
            }
        }
    }

    @Published private(set) var routeDescription = "Chưa kích hoạt audio"
    @Published private(set) var microphoneLevel: Float = 0
    @Published private(set) var statusDescription = "Audio chưa được CallKit kích hoạt"
    @Published private(set) var isAudioActive = false
    @Published private(set) var isRecording = false
    @Published private(set) var recordingURL: URL?
    @Published private(set) var recordingDescription = "Chưa có bản ghi"
    @Published private(set) var availableInputs: [InputOption] = [InputOption(id: "automatic", name: "Automatic")]
    @Published private(set) var preferredInputID: String
    @Published private(set) var recordingEnabled: Bool
    @Published private(set) var autoRecordEnabled: Bool
    @Published private(set) var recordingFormat: RecordingFormat
    @Published private(set) var recordingQuality: RecordingQuality
    @Published private(set) var isSpeakerEnabled = false
    @Published var isToneEnabled = true {
        didSet { updateToneVolume() }
    }
    @Published var isMuted = false {
        didSet { engine.inputNode.volume = isMuted ? 0 : 1 }
    }

    private let engine = AVAudioEngine()
    private let toneNode = AVAudioPlayerNode()
    private let recordingSink = RecordingSink()
    private var hasInputTap = false
    private var shouldBeActive = false
    private var isRestarting = false
    private var restartTask: Task<Void, Never>?

    private enum SettingKey {
        static let recordingEnabled = "recording.enabled"
        static let autoRecordEnabled = "recording.auto"
        static let preferredInputID = "recording.preferredInputID"
        static let format = "recording.format"
        static let quality = "recording.quality"
    }

    override init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: SettingKey.recordingEnabled) == nil {
            defaults.set(true, forKey: SettingKey.recordingEnabled)
        }
        recordingEnabled = defaults.bool(forKey: SettingKey.recordingEnabled)
        autoRecordEnabled = defaults.bool(forKey: SettingKey.autoRecordEnabled)
        preferredInputID = defaults.string(forKey: SettingKey.preferredInputID) ?? "automatic"
        recordingFormat = RecordingFormat(rawValue: defaults.string(forKey: SettingKey.format) ?? "caf") ?? .caf
        recordingQuality = RecordingQuality(rawValue: defaults.string(forKey: SettingKey.quality) ?? "standard") ?? .standard
        super.init()
        engine.attach(toneNode)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(routeDidChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(engineConfigurationDidChange),
            name: .AVAudioEngineConfigurationChange,
            object: engine
        )
    }

    @objc private func routeDidChange() {
        refreshRoute()
        scheduleEngineRestart()
    }

    @objc private func engineConfigurationDidChange() {
        scheduleEngineRestart()
    }

    func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetoothHFP, .allowBluetoothA2DP]
        )
        try session.setPreferredSampleRate(48_000)
        try session.setPreferredIOBufferDuration(0.01)
        refreshAvailableInputs()
        refreshRoute()
    }

    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        // Playback and call audio share one AVAudioSession. Always restore the
        // call configuration so a previous recording playback route (notably
        // Speaker) cannot leak into a new call.
        try configureSession()
        try session.setActive(true)
        // Match the Phone app: let iOS choose Receiver, Bluetooth, or CarPlay.
        // Speaker is only forced after the person taps the Speaker button.
        try session.overrideOutputAudioPort(.none)
        shouldBeActive = true
        refreshAvailableInputs()
        try applyPreferredInput()
        try startEngine()
        isAudioActive = true
        refreshRoute()
        if recordingEnabled, autoRecordEnabled {
            startRecording()
        }
    }

    func deactivate() {
        stopRecording()
        shouldBeActive = false
        isAudioActive = false
        restartTask?.cancel()
        restartTask = nil
        toneNode.stop()
        engine.stop()
        if hasInputTap {
            engine.inputNode.removeTap(onBus: 0)
            hasInputTap = false
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        microphoneLevel = 0
        statusDescription = "Audio đã dừng"
        refreshRoute()
    }

    func setSpeaker(_ enabled: Bool) throws {
        try AVAudioSession.sharedInstance().overrideOutputAudioPort(enabled ? .speaker : .none)
        isSpeakerEnabled = enabled
        refreshRoute()
        scheduleEngineRestart()
    }

    func startRecording() {
        guard recordingEnabled else {
            recordingDescription = "Recording đang bị tắt trong Settings"
            return
        }
        guard engine.isRunning else {
            recordingDescription = "Hãy nhận cuộc gọi trước khi thu âm"
            return
        }
        let inputFormat = engine.inputNode.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else {
            recordingDescription = "Không tìm thấy microphone input"
            return
        }

        do {
            let directory = try FileManager.default.url(
                for: .documentDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let fileExtension = recordingFormat.rawValue
            let url = directory.appendingPathComponent("Call-uplink_\(formatter.string(from: Date())).\(fileExtension)")
            try recordingSink.start(
                url: url,
                format: inputFormat,
                fileFormat: recordingFormat,
                quality: recordingQuality
            )
            recordingURL = url
            isRecording = true
            recordingDescription = "Đang thu • \(currentInputName())"
        } catch {
            recordingDescription = "Lỗi thu âm: \(error.localizedDescription)"
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        recordingSink.stop()
        isRecording = false
        recordingDescription = "Đã lưu • \(recordingURL?.lastPathComponent ?? "bản ghi")"
        if let recordingURL {
            NotificationCenter.default.post(name: .recordingDidSave, object: recordingURL)
        }
    }

    func setRecordingEnabled(_ enabled: Bool) {
        recordingEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: SettingKey.recordingEnabled)
        if !enabled { stopRecording() }
    }

    func setAutoRecordEnabled(_ enabled: Bool) {
        autoRecordEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: SettingKey.autoRecordEnabled)
    }

    func setRecordingFormat(_ format: RecordingFormat) {
        recordingFormat = format
        UserDefaults.standard.set(format.rawValue, forKey: SettingKey.format)
    }

    func setRecordingQuality(_ quality: RecordingQuality) {
        recordingQuality = quality
        UserDefaults.standard.set(quality.rawValue, forKey: SettingKey.quality)
    }

    func setPreferredInput(_ id: String) {
        preferredInputID = id
        UserDefaults.standard.set(id, forKey: SettingKey.preferredInputID)
        guard isAudioActive else { return }
        do {
            if isRecording { stopRecording() }
            try applyPreferredInput()
            refreshRoute()
            scheduleEngineRestart()
        } catch {
            recordingDescription = "Không thể chọn input: \(error.localizedDescription)"
        }
    }

    private func scheduleEngineRestart() {
        guard shouldBeActive, !isRestarting else { return }
        if isRecording {
            stopRecording()
            recordingDescription = "Đã dừng và lưu vì audio route thay đổi"
        }
        restartTask?.cancel()
        statusDescription = "Đang cập nhật audio route…"
        restartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, self.shouldBeActive else { return }
            self.restartEngine()
        }
    }

    private func restartEngine() {
        guard !isRestarting else { return }
        isRestarting = true
        defer { isRestarting = false }
        toneNode.stop()
        engine.stop()
        if hasInputTap {
            engine.inputNode.removeTap(onBus: 0)
            hasInputTap = false
        }
        do {
            try startEngine()
            refreshRoute()
        } catch {
            statusDescription = "Lỗi audio: \(error.localizedDescription)"
        }
    }

    private func startEngine() throws {
        guard !engine.isRunning else { return }
        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        guard let toneFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1) else {
            throw AudioError.invalidToneFormat
        }

        if engine.outputConnectionPoints(for: toneNode, outputBus: 0).isEmpty {
            engine.connect(toneNode, to: engine.mainMixerNode, format: toneFormat)
        }
        updateToneVolume()

        if inputFormat.sampleRate > 0, !hasInputTap {
            let recordingSink = recordingSink
            input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                recordingSink.write(buffer)
                guard let channel = buffer.floatChannelData?.pointee else { return }
                let count = Int(buffer.frameLength)
                guard count > 0 else { return }
                var sum: Float = 0
                for index in 0..<count { sum += channel[index] * channel[index] }
                let rms = sqrt(sum / Float(count))
                Task { @MainActor in self?.microphoneLevel = min(1, rms * 12) }
            }
            hasInputTap = true
        }

        let frameCount = AVAudioFrameCount(toneFormat.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: toneFormat, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?.pointee else {
            throw AudioError.cannotCreateToneBuffer
        }
        buffer.frameLength = frameCount
        for frame in 0..<Int(frameCount) {
            samples[frame] = sin(2 * .pi * 440 * Float(frame) / Float(toneFormat.sampleRate)) * 0.12
        }

        toneNode.scheduleBuffer(buffer, at: nil, options: .loops)
        engine.prepare()
        try engine.start()
        toneNode.play()
        statusDescription = "Audio đang chạy • tone \(isToneEnabled ? "bật" : "tắt")"
    }

    private func updateToneVolume() {
        toneNode.volume = isToneEnabled ? 1 : 0
        if engine.isRunning {
            statusDescription = "Audio đang chạy • tone \(isToneEnabled ? "bật" : "tắt")"
        }
    }

    private func refreshRoute() {
        let route = AVAudioSession.sharedInstance().currentRoute
        let inputs = route.inputs.map(\.portName).joined(separator: ", ")
        let outputs = route.outputs.map(\.portName).joined(separator: ", ")
        isSpeakerEnabled = route.outputs.contains { $0.portType == .builtInSpeaker }
        routeDescription = "In: \(inputs.isEmpty ? "—" : inputs) • Out: \(outputs.isEmpty ? "—" : outputs)"
        refreshAvailableInputs()
    }

    private func currentInputName() -> String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "Microphone"
    }

    private func refreshAvailableInputs() {
        let inputs = AVAudioSession.sharedInstance().availableInputs ?? []
        var options = [InputOption(id: "automatic", name: "Automatic (theo audio route)")]
        options.append(contentsOf: inputs.map { InputOption(id: $0.uid, name: $0.portName) })
        availableInputs = options
        if preferredInputID != "automatic", !options.contains(where: { $0.id == preferredInputID }) {
            recordingDescription = "Input đã chọn chưa được kết nối; đang dùng Automatic"
        }
    }

    private func applyPreferredInput() throws {
        let session = AVAudioSession.sharedInstance()
        guard preferredInputID != "automatic" else {
            try session.setPreferredInput(nil)
            return
        }
        guard let input = session.availableInputs?.first(where: { $0.uid == preferredInputID }) else {
            try session.setPreferredInput(nil)
            return
        }
        try session.setPreferredInput(input)
    }
}

extension Notification.Name {
    static let recordingDidSave = Notification.Name("CallSimulator.recordingDidSave")
}

private final class RecordingSink: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?

    func start(
        url: URL,
        format: AVAudioFormat,
        fileFormat: AudioController.RecordingFormat,
        quality: AudioController.RecordingQuality
    ) throws {
        let isHighQuality = quality == .high
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: isHighQuality ? 32 : 16,
            AVLinearPCMIsFloatKey: isHighQuality,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: fileFormat == .caf
        ]
        let newFile = try AVAudioFile(forWriting: url, settings: settings)
        lock.lock()
        file = newFile
        lock.unlock()
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        try? file?.write(from: buffer)
    }

    func stop() {
        lock.lock()
        file = nil
        lock.unlock()
    }
}

private enum AudioError: LocalizedError {
    case invalidToneFormat
    case cannotCreateToneBuffer

    var errorDescription: String? {
        switch self {
        case .invalidToneFormat: return "Không thể tạo định dạng test tone."
        case .cannotCreateToneBuffer: return "Không thể tạo dữ liệu test tone."
        }
    }
}
