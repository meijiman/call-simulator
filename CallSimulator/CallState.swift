import Foundation

enum CallDirection: String {
    case incoming = "Cuộc gọi đến"
    case outgoing = "Cuộc gọi đi"
}

enum CallPhase: String {
    case idle = "Sẵn sàng"
    case ringing = "Đang đổ chuông"
    case connecting = "Đang kết nối"
    case active = "Đang gọi"
    case ended = "Đã kết thúc"
}

struct SimulatedCall: Identifiable {
    let id: UUID
    let direction: CallDirection
    var name: String
    var phase: CallPhase
    var startedAt: Date?
}
