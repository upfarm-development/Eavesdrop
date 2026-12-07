import Foundation

/// How tightly a wide window packs its grid.
enum PadDensity: String, CaseIterable, Identifiable {
    case relaxed
    case standard
    case dense

    var id: String { rawValue }

    var label: String {
        switch self {
        case .relaxed: "Relaxed"
        case .standard: "Standard"
        case .dense: "Dense"
        }
    }

    /// One more column in landscape than in portrait, so the artwork is about the same size
    /// whichever way the iPad is held.
    func columns(landscape: Bool) -> Int {
        switch self {
        case .relaxed: landscape ? 5 : 4
        case .standard: landscape ? 7 : 6
        case .dense: landscape ? 9 : 8
        }
    }
}
