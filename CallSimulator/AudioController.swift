import AVFoundation
import Combine

@MainActor
final class AudioController: NSObject, ObservableObject {
    @Published private(set) var routeDescription = "Chưa kích hoạt audio"
    @Published private(set) var microphoneLevel: Float = 0
    @Published private(set) var statusDescription = "Audio chưa được CallKit kích hoạt"
    @Published var isToneEnabled = true {
        didSet { updateToneVolume() }
    }
    @Published var isMuted = false {
        didSet { engine.inputNode.volume = isMuted ? 0 : 1 }
    }

    private let engine = AVAudioEngine()
    private let toneNode = AVAudioPlayerNode()
    private var hasInputTap = false
    private var shouldBeActive = false
    private var isRestarting = false
    private var restartTask: Task<Void, Never>?

    override init() {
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
            options: [.allowBluetooth, .allowBluetoothA2DP]
        )
        try session.setPreferredSampleRate(48_000)
        try session.setPreferredIOBufferDuration(0.01)
        refreshRoute()
    }

    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setActive(true)
        shouldBeActive = true
        try startEngine()
        refreshRoute()
    }

    func deactivate() {
        shouldBeActive = false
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
        refreshRoute()
        scheduleEngineRestart()
    }

    private func scheduleEngineRestart() {
        guard shouldBeActive, !isRestarting else { return }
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
            input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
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
        routeDescription = "In: \(inputs.isEmpty ? "—" : inputs) • Out: \(outputs.isEmpty ? "—" : outputs)"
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
