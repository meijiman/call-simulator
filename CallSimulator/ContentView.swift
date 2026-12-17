import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var manager: CallManager
    @State private var callerName = "Audio Test"
    @State private var speakerEnabled = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    statusCard
                    if manager.call == nil { setupCard } else { activeControls }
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

    private var activeControls: some View {
        VStack(spacing: 16) {
            HStack(spacing: 24) {
                controlButton(title: "Mute", icon: manager.audio.isMuted ? "mic.slash.fill" : "mic.fill", active: manager.audio.isMuted) {
                    manager.setMuted(!manager.audio.isMuted)
                }
                VStack(spacing: 8) {
                    AVRoutePickerViewRepresentable()
                        .frame(width: 52, height: 52)
                    Text("Audio route").font(.caption)
                }
                controlButton(title: "Speaker", icon: "speaker.wave.2.fill", active: speakerEnabled) {
                    speakerEnabled.toggle()
                    try? manager.audio.setSpeaker(speakerEnabled)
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
            Toggle("Phát test tone 440 Hz", isOn: $audio.isToneEnabled)
        }
        .padding()
        .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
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
