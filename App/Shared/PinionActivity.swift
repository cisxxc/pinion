import ActivityKit
import Foundation

/// What the Lock Screen and Dynamic Island show while Pinion is busy. Built into both the app and its extension.
struct PinionActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Kind: String, Codable, Sendable { case downloading, ready, installing }

        var kind: Kind
        var title: String
        var detail: String
        /// Which one it's on.
        var number: Int
        var total: Int
        var fraction: Double
        /// When it looks like it began and will end. The bar moves by itself with these, as iOS doesn't let
        /// Pinion say anything while it's downloading in the background.
        var began: Date?
        var ends: Date?
    }

    /// The accent colour that was chosen in Pinion.
    var red: Double
    var green: Double
    var blue: Double
}
