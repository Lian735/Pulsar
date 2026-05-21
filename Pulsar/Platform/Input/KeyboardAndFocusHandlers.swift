import AppKit
import SwiftUI

struct BusyCursorView: NSViewRepresentable {
    let isActive: Bool

    func makeNSView(context: Context) -> BusyCursorNSView {
        let view = BusyCursorNSView()
        view.isActive = isActive
        return view
    }

    func updateNSView(_ nsView: BusyCursorNSView, context: Context) {
        nsView.isActive = isActive
    }
}

final class BusyCursorNSView: NSView {
    var isActive = false {
        didSet {
            window?.invalidateCursorRects(for: self)
            if isActive {
                Self.loadingCursor.set()
            }
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard isActive else { return }
        addCursorRect(bounds, cursor: Self.loadingCursor)
    }

    private static let loadingCursor: NSCursor = {
        let image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: "Loading") ?? NSImage(size: NSSize(width: 24, height: 24))
        image.size = NSSize(width: 24, height: 24)
        return NSCursor(image: image, hotSpot: NSPoint(x: 12, y: 12))
    }()
}

struct SpaceKeyHandler: NSViewRepresentable {
    let onSpace: () -> Void

    func makeNSView(context: Context) -> SpaceKeyNSView {
        let view = SpaceKeyNSView()
        view.onSpace = onSpace

        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }

        return view
    }

    func updateNSView(_ nsView: SpaceKeyNSView, context: Context) {
        nsView.onSpace = onSpace
    }
}

final class SpaceKeyNSView: NSView {
    var onSpace: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            onSpace?()
        } else {
            super.keyDown(with: event)
        }
    }
}

struct TextFocusDismisser: NSViewRepresentable {
    func makeNSView(context: Context) -> TextFocusDismissNSView {
        TextFocusDismissNSView()
    }

    func updateNSView(_ nsView: TextFocusDismissNSView, context: Context) {}
}

final class TextFocusDismissNSView: NSView {
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
                self?.dismissTextFocusIfNeeded(for: event)
                return event
            }
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func dismissTextFocusIfNeeded(for event: NSEvent) {
        guard let window = window,
              event.window === window,
              let contentView = window.contentView,
              let hitView = contentView.hitTest(event.locationInWindow),
              !hitView.isTextInputView
        else {
            return
        }

        window.makeFirstResponder(nil)
    }
}

extension NSView {
    var isTextInputView: Bool {
        if self is NSTextView || self is NSTextField {
            return true
        }

        return superview?.isTextInputView ?? false
    }
}
