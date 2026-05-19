import Combine
import CryptoKit
import Foundation

enum AfterEffectsCompositionSelection: String, CaseIterable, Codable, Identifiable {
    case activeComposition
    case compositionName

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activeComposition:
            "Active Comp"
        case .compositionName:
            "Named Comp"
        }
    }
}

enum AfterEffectsMarkerDestination: String, CaseIterable, Codable, Identifiable {
    case composition
    case nullLayer
    case namedLayer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .composition:
            "Comp Markers"
        case .nullLayer:
            "Null Layer"
        case .namedLayer:
            "Named Layer"
        }
    }
}

struct AfterEffectsSyncSettings: Codable, Equatable {
    var compositionSelection: AfterEffectsCompositionSelection = .activeComposition
    var compositionName = ""
    var markerDestination: AfterEffectsMarkerDestination = .composition
    var layerName = "Pulsar Beat Markers"
    var markerPrefix = "Pulsar Beat"
    var markerLabelTemplate = "Pulsar Beat <x>"
    var frameOffset: Double = 0
    var markerDuration: Double = 0
    var markerColorLabel: Int = 10
    var clearExistingPulsarMarkers = true
    var includeSelectedMarkersOnly = false
    var autoPublish = true
    var addPreviewAudioToComp = false
    var audioLayerName = "Pulsar Preview Audio"
    var replaceExistingPreviewAudio = true
}

struct AfterEffectsSyncPayload: Codable, Equatable {
    struct Marker: Codable, Equatable {
        let index: Int
        let time: Double
        let label: String
        let duration: Double
    }

    let schemaVersion: Int
    let generatedAt: Date
    let sourceName: String
    let audioDuration: Double
    let audioFilePath: String?
    let settings: AfterEffectsSyncSettings
    let markers: [Marker]
}

enum AfterEffectsPluginInstallState: Equatable {
    case checking
    case sourceMissing
    case notInstalled(currentVersion: String)
    case installed(version: String)
    case updateAvailable(installedVersion: String, currentVersion: String)
    case installedNewer(installedVersion: String, currentVersion: String)
    case broken(reason: String)

    var title: String {
        switch self {
        case .checking:
            "Plugin: checking"
        case .sourceMissing:
            "Plugin: source missing"
        case let .notInstalled(currentVersion):
            "Plugin: not installed (\(currentVersion))"
        case let .installed(version):
            "Plugin: current (\(version))"
        case let .updateAvailable(installedVersion, currentVersion):
            "Plugin: update \(installedVersion) -> \(currentVersion)"
        case let .installedNewer(installedVersion, currentVersion):
            "Plugin: newer installed (\(installedVersion), app \(currentVersion))"
        case .broken:
            "Plugin: repair needed"
        }
    }

    var actionTitle: String {
        switch self {
        case .notInstalled:
            "Install"
        case .updateAvailable:
            "Update"
        case .broken, .installedNewer, .installed:
            "Reinstall"
        case .checking, .sourceMissing:
            "Install"
        }
    }

    var canInstall: Bool {
        switch self {
        case .checking, .sourceMissing:
            false
        case .notInstalled, .installed, .updateAvailable, .installedNewer, .broken:
            true
        }
    }

    var isCurrent: Bool {
        if case .installed = self { return true }
        return false
    }

    var needsAttention: Bool {
        switch self {
        case .checking, .installed:
            false
        case .sourceMissing, .notInstalled, .updateAvailable, .installedNewer, .broken:
            true
        }
    }
}

@MainActor
final class AfterEffectsSyncController: ObservableObject {
    @Published var settings: AfterEffectsSyncSettings {
        didSet { saveSettings() }
    }

    @Published private(set) var status = "Ready for After Effects."
    @Published private(set) var isAfterEffectsConnected = false
    @Published private(set) var pluginInstallState: AfterEffectsPluginInstallState = .checking
    @Published private(set) var lastPublishDate: Date?

    let syncFileURL: URL
    let pluginFolderURL: URL
    let installedPluginFolderURL: URL

    private static let settingsKey = "AfterEffectsSyncSettings"
    private static let pluginFolderName = "PulsarAEMarkerSync"

    init(
        syncFileURL: URL? = nil,
        pluginFolderURL: URL? = nil
    ) {
        self.syncFileURL = syncFileURL ?? Self.defaultSyncFileURL
        self.pluginFolderURL = pluginFolderURL ?? Self.defaultPluginFolderURL
        self.installedPluginFolderURL = Self.defaultInstalledPluginFolderURL
        settings = Self.loadSettings()
        if settings.markerDuration == 0.08 {
            settings.markerDuration = 0
        }
        if settings.markerLabelTemplate.isEmpty {
            settings.markerLabelTemplate = "Pulsar Beat <x>"
        }
        refreshPluginInstallState()
    }

    func publish(
        markers: [Double],
        selectedMarkerIndices: Set<Int>,
        audioDuration: Double,
        sourceName: String,
        audioFileURL: URL?
    ) {
        let syncMarkers = makeMarkers(
            from: markers,
            selectedMarkerIndices: selectedMarkerIndices
        )

        guard !syncMarkers.isEmpty else {
            status = settings.includeSelectedMarkersOnly
                ? "Select markers or disable Selected Only."
                : "No beat markers to sync yet."
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: syncFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            let payload = AfterEffectsSyncPayload(
                schemaVersion: 1,
                generatedAt: Date(),
                sourceName: sourceName,
                audioDuration: audioDuration,
                audioFilePath: audioFileURL?.path(percentEncoded: false),
                settings: settings,
                markers: syncMarkers
            )

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(payload)
            try data.write(to: syncFileURL, options: .atomic)

            lastPublishDate = Date()
            status = "Synced \(syncMarkers.count) markers for After Effects."
        } catch {
            status = "Sync failed: \(error.localizedDescription)"
        }
    }

    func refreshAfterEffectsConnectionStatus() {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: heartbeatFileURL.path),
              let modificationDate = attributes[.modificationDate] as? Date
        else {
            isAfterEffectsConnected = false
            return
        }

        isAfterEffectsConnected = Date().timeIntervalSince(modificationDate) < 4
    }

    func refreshPluginInstallState() {
        guard FileManager.default.fileExists(atPath: pluginFolderURL.path) else {
            pluginInstallState = .sourceMissing
            return
        }

        let currentVersion = Self.pluginVersion(in: pluginFolderURL) ?? "unknown"
        guard FileManager.default.fileExists(atPath: installedPluginFolderURL.path) else {
            pluginInstallState = .notInstalled(currentVersion: currentVersion)
            return
        }

        guard let installedVersion = Self.pluginVersion(in: installedPluginFolderURL) else {
            pluginInstallState = .broken(reason: "Installed plugin has no readable manifest.")
            return
        }

        do {
            let currentFingerprint = try Self.folderFingerprint(pluginFolderURL)
            let installedFingerprint = try Self.folderFingerprint(installedPluginFolderURL)

            if currentVersion == installedVersion, currentFingerprint == installedFingerprint {
                pluginInstallState = .installed(version: installedVersion)
            } else if Self.compareVersion(installedVersion, currentVersion) == .orderedDescending {
                pluginInstallState = .installedNewer(
                    installedVersion: installedVersion,
                    currentVersion: currentVersion
                )
            } else {
                pluginInstallState = .updateAvailable(
                    installedVersion: installedVersion,
                    currentVersion: currentVersion
                )
            }
        } catch {
            pluginInstallState = .broken(reason: error.localizedDescription)
        }
    }

    func installOrUpdatePlugin() {
        guard pluginInstallState.canInstall else { return }

        do {
            try FileManager.default.createDirectory(
                at: installedPluginFolderURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            if FileManager.default.fileExists(atPath: installedPluginFolderURL.path) {
                try FileManager.default.removeItem(at: installedPluginFolderURL)
            }

            try FileManager.default.copyItem(at: pluginFolderURL, to: installedPluginFolderURL)
            try enableUnsignedCEPDebugLoading()
            refreshPluginInstallState()

            status = "AE plugin installed. Restart After Effects, then open Window > Extensions > Pulsar Beat Sync."
        } catch {
            refreshPluginInstallState()
            status = "Plugin install failed: \(error.localizedDescription)"
        }
    }

    var emergencySetupGuide: String {
        """
        Pulsar AE plugin emergency setup

        1. Quit After Effects.
        2. Find the bundled plugin folder inside the Pulsar app:
        Pulsar.app/Contents/Resources/AfterEffectsPlugin/PulsarAEMarkerSync

        to:
        ~/Library/Application Support/Adobe/CEP/extensions/

        The final folder must be:
        ~/Library/Application Support/Adobe/CEP/extensions/PulsarAEMarkerSync

        3. Enable unsigned CEP extensions in Terminal:
        defaults write com.adobe.CSXS.9 PlayerDebugMode 1
        defaults write com.adobe.CSXS.10 PlayerDebugMode 1
        defaults write com.adobe.CSXS.11 PlayerDebugMode 1
        defaults write com.adobe.CSXS.12 PlayerDebugMode 1
        defaults write com.adobe.CSXS.13 PlayerDebugMode 1
        defaults write com.adobe.CSXS.14 PlayerDebugMode 1
        defaults write com.adobe.CSXS.15 PlayerDebugMode 1

        4. Start After Effects.
        5. Open Window > Extensions > Pulsar Beat Sync.
        6. In Pulsar, enable Auto Sync or press Sync.

        If the panel is still missing, check After Effects version support and make sure the folder contains CSXS/manifest.xml directly inside PulsarAEMarkerSync.
        """
    }

    func reportAudioExportFailure(_ error: Error) {
        status = "Audio sync failed: \(error.localizedDescription)"
    }

    func syncMarkerCount(
        allMarkers: [Double],
        selectedMarkerIndices: Set<Int>
    ) -> Int {
        makeMarkers(from: allMarkers, selectedMarkerIndices: selectedMarkerIndices).count
    }

    private func makeMarkers(
        from markers: [Double],
        selectedMarkerIndices: Set<Int>
    ) -> [AfterEffectsSyncPayload.Marker] {
        let indexedMarkers: [(Int, Double)]

        if settings.includeSelectedMarkersOnly {
            indexedMarkers = selectedMarkerIndices
                .sorted()
                .compactMap { index in
                    guard markers.indices.contains(index) else { return nil }
                    return (index, markers[index])
                }
        } else {
            indexedMarkers = markers.enumerated().map { ($0.offset, $0.element) }
        }

        return indexedMarkers
            .filter { $0.1.isFinite }
            .map { index, timestamp in
                AfterEffectsSyncPayload.Marker(
                    index: index,
                    time: max(0, timestamp + settings.frameOffset),
                    label: label(forMarkerNumber: index + 1),
                    duration: max(0, settings.markerDuration)
                )
            }
    }

    private func label(forMarkerNumber markerNumber: Int) -> String {
        let template = settings.markerLabelTemplate.isEmpty
            ? "Pulsar Beat <x>"
            : settings.markerLabelTemplate
        return template.replacingOccurrences(of: "<x>", with: String(markerNumber))
    }

    private func saveSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: Self.settingsKey)
    }

    private static func loadSettings() -> AfterEffectsSyncSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let settings = try? JSONDecoder().decode(AfterEffectsSyncSettings.self, from: data)
        else {
            return AfterEffectsSyncSettings()
        }

        return settings
    }

    private static var defaultSyncFileURL: URL {
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsURL
            .appendingPathComponent("Pulsar", isDirectory: true)
            .appendingPathComponent("After Effects Sync", isDirectory: true)
            .appendingPathComponent("pulsar-sync.json")
    }

    var previewAudioFileURL: URL {
        syncFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("pulsar-preview.wav")
    }

    var heartbeatFileURL: URL {
        syncFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("ae-plugin-heartbeat.json")
    }

    private static var defaultPluginFolderURL: URL {
        let bundledPluginURL = Bundle.main.resourceURL?
            .appendingPathComponent("AfterEffectsPlugin", isDirectory: true)
            .appendingPathComponent(pluginFolderName, isDirectory: true)

        if let bundledPluginURL,
           FileManager.default.fileExists(atPath: bundledPluginURL.path) {
            return bundledPluginURL
        }

        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("AfterEffectsPlugin", isDirectory: true)
            .appendingPathComponent(pluginFolderName, isDirectory: true)
    }

    private static var defaultInstalledPluginFolderURL: URL {
        let applicationSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return applicationSupportURL
            .appendingPathComponent("Adobe", isDirectory: true)
            .appendingPathComponent("CEP", isDirectory: true)
            .appendingPathComponent("extensions", isDirectory: true)
            .appendingPathComponent(pluginFolderName, isDirectory: true)
    }

    private static func pluginVersion(in folderURL: URL) -> String? {
        let manifestURL = folderURL
            .appendingPathComponent("CSXS", isDirectory: true)
            .appendingPathComponent("manifest.xml")

        guard let manifest = try? String(contentsOf: manifestURL, encoding: .utf8),
              let range = manifest.range(of: #"ExtensionBundleVersion="([^"]+)""#, options: .regularExpression)
        else {
            return nil
        }

        return String(manifest[range])
            .replacingOccurrences(of: "ExtensionBundleVersion=\"", with: "")
            .replacingOccurrences(of: "\"", with: "")
    }

    private static func folderFingerprint(_ folderURL: URL) throws -> String {
        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ""
        }

        var hasher = SHA256()
        let fileURLs = enumerator.compactMap { $0 as? URL }.sorted { $0.path < $1.path }

        for fileURL in fileURLs {
            let resourceValues = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard resourceValues.isRegularFile == true else { continue }

            let relativePath = fileURL.path.replacingOccurrences(of: folderURL.path, with: "")
            hasher.update(data: Data(relativePath.utf8))
            hasher.update(data: try Data(contentsOf: fileURL))
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func compareVersion(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let lhsParts = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let rhsParts = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(lhsParts.count, rhsParts.count)

        for index in 0..<count {
            let lhsValue = index < lhsParts.count ? lhsParts[index] : 0
            let rhsValue = index < rhsParts.count ? rhsParts[index] : 0
            if lhsValue < rhsValue { return .orderedAscending }
            if lhsValue > rhsValue { return .orderedDescending }
        }

        return .orderedSame
    }

    private func enableUnsignedCEPDebugLoading() throws {
        for version in 9...15 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            process.arguments = [
                "write",
                "com.adobe.CSXS.\(version)",
                "PlayerDebugMode",
                "1"
            ]

            try process.run()
            process.waitUntilExit()
        }
    }
}
