import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PinionLive: WidgetBundle {
    var body: some Widget {
        ProgressActivity()
        StatusWidget()
    }
}

struct ProgressActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PinionActivity.self) { context in
            let colour = colour(context.attributes)
            HStack(spacing: 14) {
                symbol(context.state).font(.title).foregroundStyle(colour)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(context.state.title).font(.headline).lineLimit(1)
                        Spacer(minLength: 8)
                        count(context.state)
                    }
                    Text(context.state.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    bar(context.state).tint(colour)
                }
            }
            .padding()
            .widgetURL(URL(string: "pinion://open"))
        } dynamicIsland: { context in
            let colour = colour(context.attributes)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { symbol(context.state).font(.title2).foregroundStyle(colour).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { count(context.state).padding(.trailing, 4) }
                DynamicIslandExpandedRegion(.center) { Text(context.state.title).font(.headline).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        bar(context.state).tint(colour)
                    }
                }
            } compactLeading: {
                symbol(context.state).foregroundStyle(colour)
            } compactTrailing: {
                ring(context.state, colour)
            } minimal: {
                ring(context.state, colour)
            }
            .widgetURL(URL(string: "pinion://open"))
            .keylineTint(colour)
        }
    }

    private func colour(_ attributes: PinionActivity) -> Color { Color(red: attributes.red, green: attributes.green, blue: attributes.blue) }

    private func symbol(_ state: PinionActivity.ContentState) -> some View {
        let name = switch state.kind {
        case .downloading: "arrow.down.circle.fill"
        case .ready: "hand.tap.fill"
        case .installing: "square.and.arrow.down.fill"
        }
        return Image(systemName: name).accessibilityHidden(true)
    }

    @ViewBuilder private func count(_ state: PinionActivity.ContentState) -> some View {
        if state.total > 1, state.kind != .ready {
            Text("\(state.number)/\(state.total)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityLabel("\(state.number) of \(state.total)")
        }
    }

    @ViewBuilder private func bar(_ state: PinionActivity.ContentState) -> some View {
        if let began = state.began, let ends = state.ends, began < ends {
            ProgressView(timerInterval: began...ends, countsDown: false) {} currentValueLabel: {}
        } else if state.kind != .ready {
            ProgressView(value: min(1, max(0, state.fraction)))
        }
    }

    @ViewBuilder private func ring(_ state: PinionActivity.ContentState, _ colour: Color) -> some View {
        if state.kind == .ready {
            Image(systemName: "hand.tap.fill").foregroundStyle(colour)
        } else if let began = state.began, let ends = state.ends, began < ends {
            ProgressView(timerInterval: began...ends, countsDown: false) {} currentValueLabel: {}.progressViewStyle(.circular).tint(colour)
        } else {
            ProgressView(value: min(1, max(0, state.fraction))).progressViewStyle(.circular).tint(colour)
        }
    }
}
