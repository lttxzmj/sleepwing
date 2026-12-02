import Foundation
import PerchCore
import Testing

@Test func menuSeparatesAttentionFromRunningAndUnconfirmedSessions() {
    #expect(AgentTaskInbox.menuSection(phase: .waitingForInput, muted: false, stale: false) == .attention)
    #expect(AgentTaskInbox.menuSection(phase: .failed, muted: false, stale: false) == .attention)
    #expect(AgentTaskInbox.menuSection(phase: .working, muted: false, stale: false) == .running)
    #expect(AgentTaskInbox.menuSection(phase: .working, muted: false, stale: true) == .other)
    #expect(AgentTaskInbox.menuSection(phase: .waitingForInput, muted: true, stale: false) == .other)
}

@Test func grabbingCompanionUsesOriginalScreenPositionAndDisarmsHold() {
    var press = CompanionPointerInteraction(
        start: CGPoint(x: -240, y: 680), windowOrigin: CGPoint(x: -290, y: 640)
    )
    #expect(press.move(to: CGPoint(x: -238, y: 682)) == nil)
    #expect(press.phase == .pending)
    #expect(press.move(to: CGPoint(x: -237, y: 684)) == CGPoint(x: -287, y: 644))
    #expect(press.phase == .dragging)
    let didStartHold = press.beginHold()
    #expect(!didStartHold)
    #expect(press.move(to: CGPoint(x: 120, y: 530)) == CGPoint(x: 70, y: 490))
}

@Test func aVoiceHoldCannotMoveTheCompanionWindow() {
    var press = CompanionPointerInteraction(start: .zero, windowOrigin: .zero)
    let didStartHold = press.beginHold()
    #expect(didStartHold)
    #expect(press.move(to: CGPoint(x: 200, y: 200)) == nil)
    #expect(press.phase == .holding)
}
