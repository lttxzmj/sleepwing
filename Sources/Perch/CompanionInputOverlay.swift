import AppKit
import PerchCore
import SwiftUI

@MainActor
struct CompanionInputOverlay: NSViewRepresentable {
    var isVisible: Bool
    var onPress: () -> Void
    var onMove: (CGPoint) -> Void
    var onRelease: (Bool) -> Void
    var onClick: () -> Void
    var onDoubleClick: () -> Void
    var onHold: () -> Void
    var onHoldEnd: () -> Void

    func makeNSView(context: Context) -> CompanionInputView {
        CompanionInputView()
    }

    func updateNSView(_ view: CompanionInputView, context: Context) {
        view.actions = self
        if !isVisible { view.cancelPress() }
    }
}

@MainActor
final class CompanionInputView: NSView {
    var actions: CompanionInputOverlay?
    private var press: CompanionPointerInteraction?
    private var holdTask: Task<Void, Never>?
    private var clickTask: Task<Void, Never>?
    private var pressClickCount = 0

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard actions?.isVisible == true, let window, window.isVisible else { return }
        if event.clickCount > 1 { clickTask?.cancel() }
        pressClickCount = event.clickCount
        press = CompanionPointerInteraction(start: NSEvent.mouseLocation, windowOrigin: window.frame.origin)
        actions?.onPress()
        holdTask?.cancel()
        holdTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) }
            catch { return }
            guard let self, self.actions?.isVisible == true, self.window?.isVisible == true,
                  self.press?.beginHold() == true else { return }
            self.actions?.onHold()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        applyPointerLocation()
    }

    private func applyPointerLocation() {
        guard let origin = press?.move(to: NSEvent.mouseLocation) else { return }
        holdTask?.cancel()
        NSCursor.closedHand.set()
        actions?.onMove(origin)
    }

    override func mouseUp(with event: NSEvent) {
        applyPointerLocation()
        guard let phase = press?.phase else { return }
        releasePress()
        guard phase == .pending else { return }
        if pressClickCount > 1 {
            actions?.onDoubleClick()
        } else {
            clickTask?.cancel()
            clickTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval)) }
                catch { return }
                guard let self, self.actions?.isVisible == true else { return }
                self.actions?.onClick()
            }
        }
    }

    func cancelPress() {
        clickTask?.cancel()
        releasePress()
    }

    private func releasePress() {
        holdTask?.cancel()
        guard let phase = press?.phase else { return }
        press = nil
        if phase == .holding { actions?.onHoldEnd() }
        if phase == .dragging, let window {
            let position = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            (bounds.contains(position) ? NSCursor.openHand : NSCursor.arrow).set()
        }
        actions?.onRelease(phase == .dragging)
    }
}
