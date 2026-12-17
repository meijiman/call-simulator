import AVFoundation
import Combine

@MainActor
final class AudioController: NSObject, ObservableObject {
    @Published private(set) var routeDescription = "Chưa kích hoạt audio"
    @Published private(set) var microphoneLevel: Float = 0
    @Published var isToneEnabled = true {
        didSet { updateToneVolume() }
    }
    @Published var isMuted = false {
        didSet { engine.inputNode.volume = isMuted ? 0 : 1 }
    }

    private let engine = AVAudioEngine()
    private let toneNode = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let sampleRate = 48_000.0
        let frequency = 440.0
        for frame in 0..<Int(frameCount) {
            let sample = Float(sin(2 * .pi * frequency * Double(frame) / sampleRate)) * 0.12
            for buffer in buffers {
                buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
            }
        }
        return noErr
    }

    override init() {
        super.init()
        engine.attach(toneNode)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(routeDidChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    @objc private func routeDidChange() {
        refreshRoute()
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
        startEngine()
        refreshRoute()
    }

    func deactivate() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        microphoneLevel = 0
        refreshRoute()
    }

    func setSpeaker(_ enabled: Bool) throws {
        try AVAudioSession.sharedInstance().overrideOutputAudioPort(enabled ? .speaker : .none)
        refreshRoute()
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)

        if engine.outputConnectionPoints(for: toneNode, outputBus: 0).isEmpty {
            engine.connect(toneNode, to: engine.mainMixerNode, format: outputFormat)
        }
        updateToneVolume()

        if inputFormat.sampleRate > 0 {
            input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                guard let channel = buffer.floatChannelData?.pointee else { return }
                let count = Int(buffer.frameLength)
                guard count > 0 else { return }
                var sum: Float = 0
                for index in 0..<count { sum += channel[index] * channel[index] }
                let rms = sqrt(sum / Float(count))
                Task { @MainActor in self?.microphoneLevel = min(1, rms * 12) }
            }
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            print("Unable to start audio engine: \(error)")
        }
    }

    private func updateToneVolume() {
        engine.mainMixerNode.outputVolume = isToneEnabled ? 1 : 0
    }

    private func refreshRoute() {
        let route = AVAudioSession.sharedInstance().currentRoute
        let inputs = route.inputs.map(\.portName).joined(separator: ", ")
        let outputs = route.outputs.map(\.portName).joined(separator: ", ")
        routeDescription = "In: \(inputs.isEmpty ? "—" : inputs) • Out: \(outputs.isEmpty ? "—" : outputs)"
    }
}
