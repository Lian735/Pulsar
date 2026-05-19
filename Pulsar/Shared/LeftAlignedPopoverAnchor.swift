import AppKit
import SwiftUI

struct PopoverDisclosureIcon: View {
    let isPresented: Bool

    var body: some View {
        Image(systemName: isPresented ? "xmark" : "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .contentTransition(.symbolEffect(.replace))
            .animation(.spring(response: 0.32, dampingFraction: 0.68), value: isPresented)
    }
}

/// Plain trigger + popover. Arrow placement and on-screen positioning are left to the system,
/// which keeps the popover inside the window and slides it horizontally when needed.
struct PopoverTriggerButton<Label: View, Popover: View>: View {
    @Binding var isPresented: Bool
    var isDisabled: Bool = false
    let popoverWidth: CGFloat
    @ViewBuilder let label: () -> Label
    @ViewBuilder let popover: () -> Popover

    @State private var clampedPopoverWidth: CGFloat?

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            label()
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { updateClampedWidth(anchorFrame: proxy.frame(in: .global)) }
                            .onChange(of: proxy.frame(in: .global)) { _, frame in
                                updateClampedWidth(anchorFrame: frame)
                            }
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .fixedSize(horizontal: true, vertical: false)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            popover()
                .frame(width: resolvedPopoverWidth, alignment: .leading)
        }
    }

    private var resolvedPopoverWidth: CGFloat {
        min(popoverWidth, clampedPopoverWidth ?? popoverWidth)
    }

    private func updateClampedWidth(anchorFrame: CGRect) {
        clampedPopoverWidth = PopoverWindowBounds.maxWidth(
            preferred: popoverWidth,
            anchorGlobalFrame: anchorFrame
        )
    }
}

private enum PopoverWindowBounds {
    static let edgeMargin: CGFloat = 16
    static let minimumWidth: CGFloat = 240

    static func maxWidth(preferred: CGFloat, anchorGlobalFrame: CGRect) -> CGFloat {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let contentView = window.contentView
        else {
            return preferred
        }

        let anchorInContent = contentView.convert(anchorGlobalFrame, from: nil)
        let contentWidth = contentView.bounds.width
        let trailingSpace = max(contentWidth - anchorInContent.minX - edgeMargin, 0)
        let leadingSpace = max(anchorInContent.maxX - edgeMargin, 0)
        let available = max(trailingSpace, leadingSpace)
        return min(preferred, max(minimumWidth, available))
    }
}
