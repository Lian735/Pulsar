import AppKit
import SwiftUI

struct TimelineScrubber: View {
    let duration: Double
    let currentTime: Double
    let markers: [Double]
    let onTogglePlayback: () -> Void
    let onSeek: (Double) -> Void

    var body: some View {
        ZStack {
            Canvas(rendersAsynchronously: true) { context, size in
                drawTimeline(in: &context, size: size)
            }

            TimelineScrubLayer(
                duration: duration,
                onSeek: onSeek,
                onTogglePlayback: onTogglePlayback
            )
        }
    }

    private func drawTimeline(in context: inout GraphicsContext, size: CGSize) {
        guard duration > 0 else { return }

        let handleInset: CGFloat = 13
        let usableWidth = max(0, size.width - (handleInset * 2))

        let trackY = size.height / 2
        let trackRect = CGRect(
            x: handleInset,
            y: trackY - 3,
            width: usableWidth,
            height: 6
        )
        context.fill(Path(roundedRect: trackRect, cornerRadius: 3), with: .color(.primary.opacity(0.12)))

        var markerPath = Path()
        for marker in markers {
            let x = handleInset + (CGFloat(marker / duration) * usableWidth)
            markerPath.move(to: CGPoint(x: x, y: 10))
            markerPath.addLine(to: CGPoint(x: x, y: size.height - 10))
        }
        context.stroke(
            markerPath,
            with: .color(.green.opacity(0.55)),
            style: StrokeStyle(lineWidth: 1, lineCap: .round)
        )

        let x = handleInset + (CGFloat(min(max(currentTime / duration, 0), 1)) * usableWidth)
        var playheadPath = Path()
        playheadPath.move(to: CGPoint(x: x, y: 4))
        playheadPath.addLine(to: CGPoint(x: x, y: size.height - 4))

        let handleHeight: CGFloat = 28
        let handle = CGRect(
            x: x - 13,
            y: (size.height - handleHeight) / 2,
            width: 26,
            height: handleHeight
        )

        context.fill(Path(roundedRect: handle, cornerRadius: 6), with: .color(.white))
    }
}

struct TimelineScrubLayer: NSViewRepresentable {
    let duration: Double
    let onSeek: (Double) -> Void
    let onTogglePlayback: () -> Void

    func makeNSView(context: Context) -> TimelineScrubNSView {
        let view = TimelineScrubNSView()
        view.onSeek = onSeek
        view.onTogglePlayback = onTogglePlayback
        return view
    }

    func updateNSView(_ nsView: TimelineScrubNSView, context: Context) {
        nsView.duration = duration
        nsView.onSeek = onSeek
        nsView.onTogglePlayback = onTogglePlayback
    }
}

final class TimelineScrubNSView: NSView {
    var duration: Double = 0
    var onSeek: ((Double) -> Void)?
    var onTogglePlayback: (() -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            onTogglePlayback?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        seek(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        seek(with: event)
    }

    private func seek(with event: NSEvent) {
        guard duration > 0, bounds.width > 0 else { return }

        let handleInset: CGFloat = 13
        let usableWidth = max(0, bounds.width - (handleInset * 2))

        let point = convert(event.locationInWindow, from: nil)
        let adjustedX = min(max(point.x - handleInset, 0), usableWidth)
        let normalized = adjustedX / usableWidth

        onSeek?(Double(normalized) * duration)
    }
}
