import SwiftUI

private let advancedOptionsPopoverWidth: CGFloat = 380

struct AdvancedOptionsSection: View {
    @ObservedObject var analyzer: AudioAnalyzer
    @Binding var isPopoverPresented: Bool
    @Binding var previewBeatGlowEnabled: Bool
    let isDisabled: Bool

    var body: some View {
        HStack {
            PopoverTriggerButton(
                isPresented: $isPopoverPresented,
                isDisabled: isDisabled,
                popoverWidth: advancedOptionsPopoverWidth
            ) {
                HStack(spacing: 6) {
                    PopoverDisclosureIcon(isPresented: isPopoverPresented)
                    Text("Advanced Options")
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            } popover: {
                popoverContent
            }

            Spacer()
        }
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Preview Beat Glow", isOn: $previewBeatGlowEnabled)
                .toggleStyle(.checkbox)

            HStack(spacing: 16) {
                HybridNumberField(
                    title: "Detection Threshold",
                    value: $analyzer.threshold,
                    range: 0.25...4.0,
                    format: "%.2f",
                    defaultValue: 1.45
                )

                HybridNumberField(
                    title: "Minimum Marker Spacing",
                    value: $analyzer.minimumSpacing,
                    range: 0.04...0.35,
                    format: "%.3f",
                    defaultValue: 0.10
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: advancedOptionsPopoverWidth, alignment: .leading)
    }
}
