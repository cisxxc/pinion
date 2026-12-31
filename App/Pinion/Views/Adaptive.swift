import SwiftUI

/// A row that puts its parts below each other once text is so big that they no longer fit side by side.
struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder let content: Content

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout { content }
    }
}

private struct OneLine: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View { content.lineLimit(size.isAccessibilitySize ? 3 : 1) }
}

extension View {
    /// Cuts text off after a line, or after a few when it's so big that hardly anything fits in one.
    func oneLine() -> some View { modifier(OneLine()) }
}
