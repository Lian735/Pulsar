import Foundation
import Combine

class DemucsRunner: ObservableObject {
    @Published var status: String = "Ready. Drop an audio file into the window."
    @Published var isProcessing: Bool = false
    @Published var inputFile: URL?
    @Published var outputFolder: URL?
    @Published var stemFiles: [URL] = []
    
    func runDemucs(inputFile: URL) {
        isProcessing = true
        self.inputFile = inputFile
        stemFiles = []
        status = "Separating stems. This may take a moment."
        
        guard let binaryURL = Bundle.main.url(forResource: "run_demucs", withExtension: nil) else {
            status = "Error: the bundled run_demucs executable was not found."
            isProcessing = false
            return
        }
        
        let outputFolder: URL

        do {
            outputFolder = try Self.demucsOutputFolder()
            self.outputFolder = outputFolder
        } catch {
            status = "Error: unable to prepare app storage for stem separation."
            isProcessing = false
            return
        }
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try Self.resetHTDemucsFolder(in: outputFolder)

                let process = Process()
                process.executableURL = binaryURL
                process.arguments = ["-o", outputFolder.path, inputFile.path]
                let outputPipe = Pipe()
                let errorPipe = Pipe()
                process.standardOutput = outputPipe
                process.standardError = errorPipe

                try process.run()
                process.waitUntilExit()

                let processOutput = Self.processLog(
                    standardOutput: outputPipe.fileHandleForReading.readDataToEndOfFile(),
                    standardError: errorPipe.fileHandleForReading.readDataToEndOfFile()
                )
                
                DispatchQueue.main.async {
                    self.isProcessing = false
                    if process.terminationStatus == 0 {
                        let stems = Self.findStemFiles(in: outputFolder)
                        self.stemFiles = stems
                        self.status = stems.isEmpty
                            ? "Stem separation finished, but no WAV stems were found in app storage."
                            : "Stem separation finished. Found \(stems.count) stem files."
                    } else {
                        self.status = processOutput.isEmpty
                            ? "Error: stem separation stopped with status \(process.terminationStatus)."
                            : "Error: stem separation stopped with status \(process.terminationStatus): \(processOutput)"
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.status = "System error while starting stem separation: \(error.localizedDescription)"
                }
            }
        }
    }

    private static func processLog(standardOutput: Data, standardError: Data) -> String {
        let output = String(data: standardOutput, encoding: .utf8) ?? ""
        let error = String(data: standardError, encoding: .utf8) ?? ""
        let combined = [error, output]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        guard !combined.isEmpty else { return "" }

        let lines = combined
            .split(whereSeparator: \.isNewline)
            .suffix(4)
            .joined(separator: " ")

        return String(lines.prefix(600))
    }

    private static func demucsOutputFolder() throws -> URL {
        let appSupportFolder = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )

        let pulsarFolder = appSupportFolder.appendingPathComponent("Pulsar", isDirectory: true)
        let outputFolder = pulsarFolder.appendingPathComponent(".demucs_output", isDirectory: true)

        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        return outputFolder
    }

    private static func resetHTDemucsFolder(in outputFolder: URL) throws {
        let htdemucsFolder = outputFolder.appendingPathComponent("htdemucs", isDirectory: true)

        if FileManager.default.fileExists(atPath: htdemucsFolder.path) {
            try FileManager.default.removeItem(at: htdemucsFolder)
        }

        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
    }

    private static func findStemFiles(in folder: URL) -> [URL] {
        let preferredOrder = ["drums", "bass", "vocals", "other", "piano", "guitar"]
        let resourceKeys: [URLResourceKey] = [.isRegularFileKey]

        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let urls = enumerator.compactMap { item -> URL? in
            guard let url = item as? URL else { return nil }
            let values = try? url.resourceValues(forKeys: Set(resourceKeys))

            guard values?.isRegularFile == true,
                  url.pathExtension.lowercased() == "wav"
            else {
                return nil
            }

            return url
        }

        return urls.sorted { lhs, rhs in
            let leftName = lhs.deletingPathExtension().lastPathComponent.lowercased()
            let rightName = rhs.deletingPathExtension().lastPathComponent.lowercased()
            let leftRank = preferredOrder.firstIndex(of: leftName) ?? Int.max
            let rightRank = preferredOrder.firstIndex(of: rightName) ?? Int.max

            if leftRank != rightRank {
                return leftRank < rightRank
            }

            return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
    }
}
