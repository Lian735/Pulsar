import AppKit
import SwiftUI

struct EditableWaveformView: View {
    let peaks: [Float]
    let markers: [Double]
    let selectedMarkerIndices: Set<Int>
    let pendingMarkerDragDelta: Double
    let duration: Double
    let playheadTime: Double
    let selectionRect: CGRect?
    let deletionSelectionRect: CGRect?
    let deletionMarkerIndices: Set<Int>
    let onSelectionChanged: (Set<Int>) -> Void
    let onSelectionRectChanged: (CGRect?) -> Void
    let onDeletionSelectionChanged: (Set<Int>) -> Void
    let onDeletionSelectionRectChanged: (CGRect?) -> Void
    let onDeleteMarkers: (Set<Int>) -> Void
    let onMarkerDragChanged: (Double) -> Void
    let onMarkerDragEnded: (Double) -> Void
    let onDeleteMarkerNear: (Double) -> Void
    let onTogglePlayback: () -> Void

    var body: some View {
        ZStack {
            Canvas(rendersAsynchronously: true) { context, size in
                drawWaveform(in: &context, size: size)
                drawMarkers(in: &context, size: size)
                drawPlayhead(in: &context, size: size)
                drawSelectionRect(in: &context)
                drawDeletionSelectionRect(in: &context)
            }

            MarkerInteractionLayer(
                markers: markers,
                duration: duration,
                selectedMarkerIndices: selectedMarkerIndices,
                deletionMarkerIndices: deletionMarkerIndices,
                onSelectionChanged: onSelectionChanged,
                onSelectionRectChanged: onSelectionRectChanged,
                onDeletionSelectionChanged: onDeletionSelectionChanged,
                onDeletionSelectionRectChanged: onDeletionSelectionRectChanged,
                onDeleteMarkers: onDeleteMarkers,
                onMarkerDragChanged: onMarkerDragChanged,
                onMarkerDragEnded: onMarkerDragEnded,
                onDeleteMarkerNear: onDeleteMarkerNear,
                onTogglePlayback: onTogglePlayback
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
//        .clipShape(RoundedRectangle(cornerRadius: pulsarCornerRadius))
//        .overlay(
//            RoundedRectangle(cornerRadius: pulsarCornerRadius)
//                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
//        )
    }

    private func drawBackground(in context: inout GraphicsContext, size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        context.fill(
            Path(roundedRect: rect, cornerRadius: pulsarCornerRadius),
            with: .color(Color(nsColor: .textBackgroundColor))
        )


    }

    private func drawWaveform(in context: inout GraphicsContext, size: CGSize) {
        guard peaks.count > 1, size.width > 0 else { return }

        var path = Path()
        let centerY = size.height / 2
        let xScale = size.width / CGFloat(peaks.count - 1)
        let amplitudeScale = size.height * 0.42

        for index in peaks.indices {
            let x = CGFloat(index) * xScale
            let amplitude = max(1, CGFloat(peaks[index]) * amplitudeScale)

            path.move(to: CGPoint(x: x, y: centerY - amplitude))
            path.addLine(to: CGPoint(x: x, y: centerY + amplitude))
        }

        context.stroke(path, with: .color(.accentColor.opacity(0.82)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
    }

    private func drawMarkers(in context: inout GraphicsContext, size: CGSize) {
        guard duration > 0 else { return }

        for index in markers.indices {
            var timestamp = markers[index]
            if selectedMarkerIndices.contains(index) {
                timestamp += pendingMarkerDragDelta
            }

            let x = xPosition(for: timestamp, width: size.width)
            let isSelected = selectedMarkerIndices.contains(index)
            let isQueuedForDeletion = deletionMarkerIndices.contains(index)
            var markerPath = Path()
            markerPath.move(to: CGPoint(x: x, y: 0))
            markerPath.addLine(to: CGPoint(x: x, y: size.height))

            context.stroke(
                markerPath,
                with: .color(markerColor(isSelected: isSelected, isQueuedForDeletion: isQueuedForDeletion)),
                style: StrokeStyle(lineWidth: isSelected || isQueuedForDeletion ? 2 : 1.4, lineCap: .round)
            )
        }
    }

    private func drawPlayhead(in context: inout GraphicsContext, size: CGSize) {
        guard duration > 0 else { return }

        let x = xPosition(for: playheadTime, width: size.width)
        var path = Path()
        path.move(to: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: x, y: size.height))

        context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    private func drawSelectionRect(in context: inout GraphicsContext) {
        guard let selectionRect else { return }

        context.fill(
            Path(selectionRect),
            with: .color(.yellow.opacity(0.16))
        )
        context.stroke(
            Path(selectionRect),
            with: .color(.yellow.opacity(0.75)),
            style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [5, 4])
        )
    }

    private func drawDeletionSelectionRect(in context: inout GraphicsContext) {
        guard let deletionSelectionRect else { return }

        context.fill(
            Path(deletionSelectionRect),
            with: .color(.red.opacity(0.14))
        )
        context.stroke(
            Path(deletionSelectionRect),
            with: .color(.red.opacity(0.78)),
            style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [5, 4])
        )
    }

    private func markerColor(isSelected: Bool, isQueuedForDeletion: Bool) -> Color {
        if isQueuedForDeletion {
            return .red.opacity(0.92)
        }

        if isSelected {
            return .yellow.opacity(0.95)
        }

        return .green.opacity(0.86)
    }

    private func xPosition(for timestamp: Double, width: CGFloat) -> CGFloat {
        guard duration > 0 else { return 0 }
        let normalized = min(max(timestamp / duration, 0), 1)
        return CGFloat(normalized) * width
    }
}

struct MarkerInteractionLayer: NSViewRepresentable {
    let markers: [Double]
    let duration: Double
    let selectedMarkerIndices: Set<Int>
    let deletionMarkerIndices: Set<Int>
    let onSelectionChanged: (Set<Int>) -> Void
    let onSelectionRectChanged: (CGRect?) -> Void
    let onDeletionSelectionChanged: (Set<Int>) -> Void
    let onDeletionSelectionRectChanged: (CGRect?) -> Void
    let onDeleteMarkers: (Set<Int>) -> Void
    let onMarkerDragChanged: (Double) -> Void
    let onMarkerDragEnded: (Double) -> Void
    let onDeleteMarkerNear: (Double) -> Void
    let onTogglePlayback: () -> Void

    func makeNSView(context: Context) -> MarkerInteractionNSView {
        let view = MarkerInteractionNSView()
        view.onSelectionChanged = onSelectionChanged
        view.onSelectionRectChanged = onSelectionRectChanged
        view.onDeletionSelectionChanged = onDeletionSelectionChanged
        view.onDeletionSelectionRectChanged = onDeletionSelectionRectChanged
        view.onDeleteMarkers = onDeleteMarkers
        view.onMarkerDragChanged = onMarkerDragChanged
        view.onMarkerDragEnded = onMarkerDragEnded
        view.onDeleteMarkerNear = onDeleteMarkerNear
        view.onTogglePlayback = onTogglePlayback
        return view
    }

    func updateNSView(_ nsView: MarkerInteractionNSView, context: Context) {
        nsView.markers = markers
        nsView.duration = duration
        nsView.selectedMarkerIndices = selectedMarkerIndices
        nsView.deletionMarkerIndices = deletionMarkerIndices
        nsView.onSelectionChanged = onSelectionChanged
        nsView.onSelectionRectChanged = onSelectionRectChanged
        nsView.onDeletionSelectionChanged = onDeletionSelectionChanged
        nsView.onDeletionSelectionRectChanged = onDeletionSelectionRectChanged
        nsView.onDeleteMarkers = onDeleteMarkers
        nsView.onMarkerDragChanged = onMarkerDragChanged
        nsView.onMarkerDragEnded = onMarkerDragEnded
        nsView.onDeleteMarkerNear = onDeleteMarkerNear
        nsView.onTogglePlayback = onTogglePlayback
    }
}

final class MarkerInteractionNSView: NSView {
    var markers: [Double] = []
    var duration: Double = 0
    var selectedMarkerIndices: Set<Int> = []
    var deletionMarkerIndices: Set<Int> = []
    var onSelectionChanged: ((Set<Int>) -> Void)?
    var onSelectionRectChanged: ((CGRect?) -> Void)?
    var onDeletionSelectionChanged: ((Set<Int>) -> Void)?
    var onDeletionSelectionRectChanged: ((CGRect?) -> Void)?
    var onDeleteMarkers: ((Set<Int>) -> Void)?
    var onMarkerDragChanged: ((Double) -> Void)?
    var onMarkerDragEnded: ((Double) -> Void)?
    var onDeleteMarkerNear: ((Double) -> Void)?
    var onTogglePlayback: (() -> Void)?

    private enum DragMode {
        case none
        case selection(origin: CGPoint)
        case deletionSelection(origin: CGPoint)
        case markerMove(origin: CGPoint)
    }

    private var dragMode: DragMode = .none
    private var isUsingEraserCursor = false

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            onTogglePlayback?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard duration > 0 else { return }

        let point = convert(event.locationInWindow, from: nil)

        if let markerIndex = nearestMarkerIndex(to: point) {
            if !selectedMarkerIndices.contains(markerIndex) {
                onSelectionChanged?(Set([markerIndex]))
            }

            dragMode = .markerMove(origin: point)
        } else {
            dragMode = .selection(origin: point)
            onSelectionRectChanged?(CGRect(origin: point, size: .zero))
            onSelectionChanged?([])
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard duration > 0 else { return }

        let point = clamped(convert(event.locationInWindow, from: nil))

        switch dragMode {
        case .none:
            break
        case let .selection(origin):
            let rect = rect(from: origin, to: point)
            onSelectionRectChanged?(rect)
            onSelectionChanged?(markerIndices(in: rect))
        case let .deletionSelection(origin):
            let rect = rect(from: origin, to: point)
            onDeletionSelectionRectChanged?(rect)
            onDeletionSelectionChanged?(markerIndices(in: rect))
        case let .markerMove(origin):
            let delta = time(forX: point.x) - time(forX: origin.x)
            onMarkerDragChanged?(delta)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard duration > 0 else { return }

        let point = clamped(convert(event.locationInWindow, from: nil))

        switch dragMode {
        case .none:
            break
        case .selection:
            onSelectionRectChanged?(nil)
        case .deletionSelection:
            break
        case let .markerMove(origin):
            let delta = time(forX: point.x) - time(forX: origin.x)
            onMarkerDragEnded?(delta)
        }

        dragMode = .none
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard duration > 0 else { return }
        pushEraserCursor()

        let point = clamped(convert(event.locationInWindow, from: nil))
        dragMode = .deletionSelection(origin: point)
        onDeletionSelectionRectChanged?(CGRect(origin: point, size: .zero))

        if let markerIndex = nearestMarkerIndex(to: point) {
            onDeletionSelectionChanged?(Set([markerIndex]))
        } else {
            onDeletionSelectionChanged?([])
        }
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard duration > 0 else { return }
        let point = clamped(convert(event.locationInWindow, from: nil))

        if case let .deletionSelection(origin) = dragMode {
            let rect = rect(from: origin, to: point)
            onDeletionSelectionRectChanged?(rect)
            onDeletionSelectionChanged?(markerIndices(in: rect))
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        guard duration > 0 else {
            popEraserCursor()
            return
        }

        let point = clamped(convert(event.locationInWindow, from: nil))
        var indicesToDelete = deletionMarkerIndices

        if case let .deletionSelection(origin) = dragMode {
            let rect = rect(from: origin, to: point)
            indicesToDelete = rect.width < 3 && rect.height < 3
                ? nearestMarkerIndex(to: point).map { Set([$0]) } ?? []
                : markerIndices(in: rect)
        }

        onDeleteMarkers?(indicesToDelete)
        onDeletionSelectionChanged?([])
        onDeletionSelectionRectChanged?(nil)
        dragMode = .none
        popEraserCursor()
    }

    private func nearestMarkerIndex(to point: CGPoint) -> Int? {
        guard duration > 0, bounds.width > 0 else { return nil }

        let tolerance: CGFloat = 9
        let xPositions = markers.enumerated().map { index, marker in
            (index, CGFloat(marker / duration) * bounds.width)
        }

        return xPositions
            .filter { abs($0.1 - point.x) <= tolerance }
            .min { abs($0.1 - point.x) < abs($1.1 - point.x) }?
            .0
    }

    private func markerIndices(in rect: CGRect) -> Set<Int> {
        guard duration > 0, bounds.width > 0 else { return [] }

        return Set(markers.enumerated().compactMap { index, marker in
            let x = CGFloat(marker / duration) * bounds.width
            return (rect.minX...rect.maxX).contains(x) ? index : nil
        })
    }

    private func time(forX x: CGFloat) -> Double {
        guard bounds.width > 0 else { return 0 }
        return Double(min(max(x / bounds.width, 0), 1)) * duration
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 0), bounds.width),
            y: min(max(point.y, 0), bounds.height)
        )
    }

    private func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    private func pushEraserCursor() {
        guard !isUsingEraserCursor else { return }
        NSCursor.operationNotAllowed.push()
        isUsingEraserCursor = true
    }

    private func popEraserCursor() {
        guard isUsingEraserCursor else { return }
        NSCursor.pop()
        isUsingEraserCursor = false
    }
}
