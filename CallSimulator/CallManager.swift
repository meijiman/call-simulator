import AVFoundation
import CallKit
import Combine

@MainActor
final class CallManager: NSObject, ObservableObject {
    @Published private(set) var call: SimulatedCall?
    @Published private(set) var recentCalls: [RecentCall] = []
    @Published private(set) var errorMessage: String?
    let audio = AudioController()

    private let controller = CXCallController()
    private let provider: CXProvider
    private let recentCallsKey = "calls.recents"

    override init() {
        let configuration = CXProviderConfiguration(localizedName: "Call Simulator")
        configuration.supportsVideo = false
        configuration.maximumCallsPerCallGroup = 1
        configuration.maximumCallGroups = 1
        configuration.supportedHandleTypes = [.generic]
        configuration.includesCallsInRecents = false
        provider = CXProvider(configuration: configuration)
        super.init()
        loadRecentCalls()
        provider.setDelegate(self, queue: nil)
        do { try audio.configureSession() } catch { errorMessage = error.localizedDescription }
    }

    func startOutgoing(name: String) {
        guard call == nil else { return }
        let id = UUID()
        call = SimulatedCall(id: id, direction: .outgoing, name: normalized(name), phase: .connecting)
        let handle = CXHandle(type: .generic, value: normalized(name))
        request(CXStartCallAction(call: id, handle: handle))
    }

    func simulateIncoming(name: String, delay: TimeInterval = 0) {
        guard call == nil else { return }
        let id = UUID()
        let displayName = normalized(name)
        call = SimulatedCall(id: id, direction: .incoming, name: displayName, phase: .ringing)
        Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard self.call?.id == id else { return }
            let update = CXCallUpdate()
            update.remoteHandle = CXHandle(type: .generic, value: displayName)
            update.localizedCallerName = displayName
            update.hasVideo = false
            provider.reportNewIncomingCall(with: id, update: update) { [weak self] error in
                Task { @MainActor in
                    if let error { self?.fail(error) }
                }
            }
        }
    }

    func endCall() {
        guard let id = call?.id else { return }
        request(CXEndCallAction(call: id))
    }

    func setMuted(_ muted: Bool) {
        guard let id = call?.id else { return }
        request(CXSetMutedCallAction(call: id, muted: muted))
    }

    func clearError() { errorMessage = nil }

    func callRecent(_ recent: RecentCall) {
        startOutgoing(name: recent.name)
    }

    func deleteRecents(at offsets: IndexSet, from displayedCalls: [RecentCall]) {
        let ids = offsets.map { displayedCalls[$0].id }
        recentCalls.removeAll { ids.contains($0.id) }
        saveRecentCalls()
    }

    private func normalized(_ name: String) -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "Audio Test" : value
    }

    private func request(_ action: CXAction) {
        controller.request(CXTransaction(action: action)) { [weak self] error in
            Task { @MainActor in
                if let error { self?.fail(error) }
            }
        }
    }

    private func fail(_ error: Error) {
        errorMessage = error.localizedDescription
        call = nil
    }

    private func addToRecents(_ simulatedCall: SimulatedCall) {
        guard !recentCalls.contains(where: { $0.id == simulatedCall.id }) else { return }
        let recent = RecentCall(
            id: simulatedCall.id,
            name: simulatedCall.name,
            direction: simulatedCall.direction,
            date: simulatedCall.startedAt ?? Date(),
            wasMissed: simulatedCall.direction == .incoming && simulatedCall.phase == .ringing
        )
        recentCalls.insert(recent, at: 0)
        recentCalls = Array(recentCalls.prefix(100))
        saveRecentCalls()
    }

    private func saveRecentCalls() {
        if let data = try? JSONEncoder().encode(recentCalls) {
            UserDefaults.standard.set(data, forKey: recentCallsKey)
        }
    }

    private func loadRecentCalls() {
        guard let data = UserDefaults.standard.data(forKey: recentCallsKey),
              let saved = try? JSONDecoder().decode([RecentCall].self, from: data) else { return }
        recentCalls = saved.sorted { $0.date > $1.date }
    }
}

extension CallManager: CXProviderDelegate {
    nonisolated func providerDidReset(_ provider: CXProvider) {
        Task { @MainActor in
            audio.deactivate()
            call = nil
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        Task { @MainActor in
            provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
            call?.phase = .connecting
            action.fulfill()
            provider.reportOutgoingCall(with: action.callUUID, connectedAt: Date())
            call?.phase = .active
            call?.startedAt = Date()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        Task { @MainActor in
            call?.phase = .active
            call?.startedAt = Date()
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        Task { @MainActor in
            if let currentCall = call { addToRecents(currentCall) }
            call?.phase = .ended
            audio.deactivate()
            action.fulfill()
            try? await Task.sleep(for: .milliseconds(400))
            call = nil
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        Task { @MainActor in
            audio.isMuted = action.isMuted
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        Task { @MainActor in
            do { try audio.activate() } catch { errorMessage = error.localizedDescription }
        }
    }

    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        Task { @MainActor in audio.deactivate() }
    }
}
