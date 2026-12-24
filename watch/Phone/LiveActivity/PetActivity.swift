import ActivityKit
import Foundation

/// The Lock Screen's Live Activity (issue #10): the Pokémon on screen and its
/// needs. Shared by the iPhone app (PetActivityController starts and updates it)
/// and the widget extension (PhoneWidget/ draws it).
struct PetActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var name: String
        var level: Int
        var shiny: Bool
        var isEgg: Bool
        var sleeping: Bool
        var food: Int, joy: Int, energy: Int, clean: Int     // 0...100, as the app last saw them
        var updated: Date
        /// The next thing it will need, and when (a live countdown on the Lock Screen).
        var next: String?
        var nextAt: Date?
        /// Its sprite (a small PNG: Live Activity data must stay under 4 KB).
        var sprite: Data?
    }
}

extension PetActivityAttributes.ContentState {
    /// The needs as the app shows them, lowest first.
    var needs: [(String, Int)] {
        [("FOOD", food), ("JOY", joy), ("ENRG", energy), ("CLEAN", clean)]
    }
    var lowest: (String, Int) { needs.min { $0.1 < $1.1 } ?? ("FOOD", food) }
}
