import SwiftUI

struct InputPickerView: View {
    @ObservedObject var runner: DemucsRunner
    @ObservedObject var analyzer: AudioAnalyzer
    @Binding var inputMode: AnalysisInputMode
    @Binding var selectedStemURLs: Set<URL>
    @Binding var isStemMixReadyPopoverPresented: Bool
    let hasSamples: Bool
    let iconName: (URL) -> String
    let onImport: () -> Void
    let onExportStemMix: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                inputModeButton(.source)
                inputModeButton(.stems)
            }
            .padding(4)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))

            if inputMode == .stems {
                HStack {
                    ForEach(runner.stemFiles, id: \.self) { stemURL in
                        stemToggle(for: stemURL)
                    }
                    .transition(.opacity)
                }
                .padding(4)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
            } else if runner.isProcessing {
                Label("Separating Stems...", systemImage: "clock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if inputMode == .stems {
                Button(action: onExportStemMix) {
                    Label("Export Audio", systemImage: "arrow.forward.folder")
                        .frame(height: 30)
                        .padding(.horizontal, 12)
                        .padding(4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(analyzer.isLoading || !hasSamples || selectedStemURLs.isEmpty)
            }

            Button(action: onImport) {
                Label("Import Audio", systemImage: "square.and.arrow.down")
                    .frame(height: 30)
                    .padding(.horizontal, 12)
                    .padding(4)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(runner.isProcessing || analyzer.isLoading)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: inputMode)
        .animation(.easeInOut(duration: 0.2), value: runner.isProcessing)
    }

    private func inputModeButton(_ mode: AnalysisInputMode) -> some View {
        let isSelected = inputMode == mode
        let isDisabled = mode == .stems && (runner.isProcessing || runner.stemFiles.isEmpty)

        return Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                inputMode = mode
                if mode == .stems {
                    isStemMixReadyPopoverPresented = false
                }
            }
        } label: {
            HStack(spacing: 7) {
                Text(mode.rawValue)
                    .font(.callout.weight(.medium))
            }
            .frame(width: 96, height: 28)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .foregroundStyle(isDisabled ? Color.secondary.opacity(0.55) : Color.primary)
        .background(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .disabled(isDisabled)
        .popover(isPresented: Binding(
            get: { mode == .stems && isStemMixReadyPopoverPresented },
            set: { isStemMixReadyPopoverPresented = $0 }
        ), arrowEdge: .bottom) {
            Text("Stem mix is ready")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
    }

    private func stemToggle(for stemURL: URL) -> some View {
        let title = stemURL.deletingPathExtension().lastPathComponent.capitalized
        let isSelected = selectedStemURLs.contains(stemURL)
        let isActive = isSelected && inputMode == .stems
        let isLastSelectedStem = isSelected && selectedStemURLs.count <= 1

        return Toggle(isOn: Binding(
            get: { isSelected },
            set: { newValue in
                inputMode = .stems
                if newValue {
                    selectedStemURLs.insert(stemURL)
                } else {
                    guard selectedStemURLs.count > 1 else { return }
                    selectedStemURLs.remove(stemURL)
                }
            }
        )) {
            HStack(spacing: 7) {
                Label(title, systemImage: iconName(stemURL))
                    .lineLimit(1)
            }
            .frame(height: 30)
            .padding(.horizontal, 12)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .foregroundStyle(
            isActive
            ? Color.primary
            : Color.secondary.opacity(isLastSelectedStem ? 0.65 : 1)
        )
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isActive ? Color.accentColor.opacity(0.22) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: isSelected)
    }
}
