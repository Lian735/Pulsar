import Foundation

enum AnalysisInputMode: String, CaseIterable, Identifiable {
    case source = "Source"
    case stems = "Stem Mix"

    var id: String { rawValue }
}
