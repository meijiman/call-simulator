import Foundation

enum CallDirection: String, Codable {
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

struct RecentCall: Identifiable, Codable {
    let id: UUID
    let name: String
    let direction: CallDirection
    let date: Date
    let wasMissed: Bool?

    var isMissed: Bool { wasMissed ?? false }
}
