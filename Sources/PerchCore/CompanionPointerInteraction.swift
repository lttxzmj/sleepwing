import Foundation

public struct CompanionPointerInteraction: Sendable {
    public enum Phase: Equatable, Sendable {
        case pending
        case dragging
        case holding
    }

    public private(set) var phase: Phase = .pending
    private let start: CGPoint
    private let windowOrigin: CGPoint

    public init(start: CGPoint, windowOrigin: CGPoint) {
        self.start = start
        self.windowOrigin = windowOrigin
    }

    public mutating func move(to location: CGPoint) -> CGPoint? {
        let dx = location.x - start.x
        let dy = location.y - start.y
        if phase == .pending, dx * dx + dy * dy >= 25 {
            phase = .dragging
        }
        guard phase == .dragging else { return nil }
        return CGPoint(x: windowOrigin.x + dx, y: windowOrigin.y + dy)
    }

    public mutating func beginHold() -> Bool {
        guard phase == .pending else { return false }
        phase = .holding
        return true
    }
}
