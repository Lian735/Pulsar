import Foundation

enum ExportError: LocalizedError {
    case unableToCreateBuffer
    case unableToResolveImportedFile
    case audioFileTooLarge

    var errorDescription: String? {
        switch self {
        case .unableToCreateBuffer:
            "The selected stem mix could not be prepared for export."
        case .unableToResolveImportedFile:
            "The selected audio file could not be prepared for import."
        case .audioFileTooLarge:
            "The preview audio is too large to write as a WAV file."
        }
    }
}
