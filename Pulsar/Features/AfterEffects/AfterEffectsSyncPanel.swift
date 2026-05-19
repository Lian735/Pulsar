import SwiftUI

private let afterEffectsOptionsPopoverWidth: CGFloat = 520

struct AfterEffectsSyncPanel: View {
    @ObservedObject var afterEffectsSync: AfterEffectsSyncController
    @State private var isConnectionStatusPopoverPresented = false
    @Binding var isOptionsPopoverPresented: Bool
    let canPublish: Bool
    let markerLabelColorName: (Int) -> String
    let onPublish: () -> Void
    let onRevealInstalledPlugin: () -> Void
    let onRevealSyncFile: () -> Void
    let onEmergencySetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HStack {
                    Image(systemName: "powerplug.fill")
                    Text("After Effects Integration")
                        .font(.headline)
                    connectionStatusIcon
                }

                Spacer()

                Menu {
                    Button("Sync", action: onPublish)
                        .disabled(!canPublish)
                    Divider()
                    Button("Install / Update Plugin") { afterEffectsSync.installOrUpdatePlugin() }
                        .disabled(!afterEffectsSync.pluginInstallState.canInstall)
                    Button("Reveal Installed Plugin", action: onRevealInstalledPlugin)
                    Button("Reveal Sync File", action: onRevealSyncFile)
                    Divider()
                    Button("Emergency Setup", action: onEmergencySetup)
                } label: {
                    Image(systemName: "ellipsis")
                           .padding(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                           .contentShape(Rectangle())
                           .offset(x: 10) // Optional: Tweak to realign visually in your HStack
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
            }

            if afterEffectsSync.pluginInstallState.needsAttention {
                HStack(spacing: 10) {
                    Label(afterEffectsSync.pluginInstallState.title, systemImage: "puzzlepiece.extension")
                        .foregroundStyle(Color.secondary)

                    Button(afterEffectsSync.pluginInstallState.actionTitle) {
                        afterEffectsSync.installOrUpdatePlugin()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!afterEffectsSync.pluginInstallState.canInstall)

                    Spacer()
                }
                .font(.footnote)
            }

            HStack(spacing: 12) {
                syncPicker(
                    title: "Comp",
                    selection: $afterEffectsSync.settings.compositionSelection,
                    values: AfterEffectsCompositionSelection.allCases
                )

                syncPicker(
                    title: "Target",
                    selection: $afterEffectsSync.settings.markerDestination,
                    values: AfterEffectsMarkerDestination.allCases
                )

                Spacer()

                Toggle("Auto Sync", isOn: $afterEffectsSync.settings.autoPublish)
                    .toggleStyle(.checkbox)

                Toggle("Add Audio", isOn: $afterEffectsSync.settings.addPreviewAudioToComp)
                    .toggleStyle(.checkbox)
            }

            HStack(spacing: 12) {
                Text("Name")
                    .foregroundStyle(.secondary)

                TextField("Pulsar Beat <x>", text: $afterEffectsSync.settings.markerLabelTemplate)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity)
                    .onTapGesture(count: 2) {
                        afterEffectsSync.settings.markerLabelTemplate = "Pulsar Beat <x>"
                    }

                Picker("Color", selection: $afterEffectsSync.settings.markerColorLabel) {
                    ForEach(0...16, id: \.self) { labelIndex in
                        Text(markerLabelColorName(labelIndex)).tag(labelIndex)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 150)
            }

            PopoverTriggerButton(
                isPresented: $isOptionsPopoverPresented,
                popoverWidth: afterEffectsOptionsPopoverWidth
            ) {
                HStack(spacing: 6) {
                    PopoverDisclosureIcon(isPresented: isOptionsPopoverPresented)
                    Text("After Effects Options")
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            } popover: {
                afterEffectsOptionsPopoverContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 7)
        .padding(.top, 7)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: pulsarCornerRadius))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: pulsarCornerRadius))
    }

    private var afterEffectsOptionsPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Toggle("Selected Only", isOn: $afterEffectsSync.settings.includeSelectedMarkersOnly)
                    .toggleStyle(.checkbox)

                Toggle("Replace Pulsar Markers", isOn: $afterEffectsSync.settings.clearExistingPulsarMarkers)
                    .toggleStyle(.checkbox)

                Toggle("Replace Audio Layer", isOn: $afterEffectsSync.settings.replaceExistingPreviewAudio)
                    .toggleStyle(.checkbox)

                Spacer()
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Comp name")
                        .foregroundStyle(.secondary)

                    TextField("Composition name", text: $afterEffectsSync.settings.compositionName)
                        .textFieldStyle(.roundedBorder)
                        .disabled(afterEffectsSync.settings.compositionSelection != .compositionName)
                        .onTapGesture(count: 2) {
                            afterEffectsSync.settings.compositionName = ""
                        }
                }

                GridRow {
                    Text("Marker layer")
                        .foregroundStyle(.secondary)

                    TextField("Layer name", text: $afterEffectsSync.settings.layerName)
                        .textFieldStyle(.roundedBorder)
                        .disabled(afterEffectsSync.settings.markerDestination == .composition)
                        .onTapGesture(count: 2) {
                            afterEffectsSync.settings.layerName = "Pulsar Beat Markers"
                        }
                }

                GridRow {
                    Text("Audio layer")
                        .foregroundStyle(.secondary)

                    TextField("Audio layer name", text: $afterEffectsSync.settings.audioLayerName)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!afterEffectsSync.settings.addPreviewAudioToComp)
                        .onTapGesture(count: 2) {
                            afterEffectsSync.settings.audioLayerName = "Pulsar Preview Audio"
                        }
                }
            }

            HStack(spacing: 16) {
                HybridNumberField(
                    title: "Offset",
                    value: $afterEffectsSync.settings.frameOffset,
                    range: -5.0...5.0,
                    format: "%.3f",
                    defaultValue: 0
                )
                .frame(width: 170)

                HybridNumberField(
                    title: "Marker Duration",
                    value: $afterEffectsSync.settings.markerDuration,
                    range: 0...2.0,
                    format: "%.2f",
                    defaultValue: 0
                )
                .frame(width: 230)

                Spacer()
            }

            Label(afterEffectsSync.status, systemImage: "point.3.connected.trianglepath.dotted")
                .lineLimit(2)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: afterEffectsOptionsPopoverWidth, alignment: .leading)
    }

    private var connectionStatusIcon: some View {
        let connected = afterEffectsSync.isAfterEffectsConnected

        return Image(systemName: connected ? "checkmark.circle" : "xmark.circle")
            .font(.headline)
            .foregroundStyle(connected ? Color.green : Color.red)
            .padding(4)
            .contentShape(Rectangle())
            .onHover { isConnectionStatusPopoverPresented = $0 }
            .popover(isPresented: $isConnectionStatusPopoverPresented, arrowEdge: .bottom) {
                connectionStatusPopoverContent(connected: connected)
            }
    }

    @ViewBuilder
    private func connectionStatusPopoverContent(connected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(connected ? "Connected" : "Not Connected")
                .font(.callout.weight(.semibold))

            Group {
                if connected {
                    Text("After Effects is running with the Pulsar Beat Sync panel open. Sync and Auto Sync are ready.")
                } else {
                    Text("Launch After Effects, then open Window → Extensions → Pulsar Beat Sync. Use Install / Update Plugin in the menu (⋯) if needed, and keep the panel open.")
                }
            }
            .foregroundStyle(.secondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: 300, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func syncPicker<Value: Identifiable & Hashable>(
        title: String,
        selection: Binding<Value>,
        values: [Value]
    ) -> some View where Value.ID == String {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)

            Picker(title, selection: selection) {
                ForEach(values) { value in
                    Text(syncTitle(for: value)).tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 118)
        }
    }

    private func syncTitle<Value>(for value: Value) -> String {
        if let value = value as? AfterEffectsCompositionSelection {
            return value.title
        }

        if let value = value as? AfterEffectsMarkerDestination {
            return value.title
        }

        return String(describing: value)
    }
}
