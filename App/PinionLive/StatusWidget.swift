import SwiftUI
import WidgetKit

/// Shows how long the certificate lasts, and what there is to update.
struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "status", provider: StatusProvider()) { entry in
            StatusView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Certificate and Updates")
        .description("How long your certificate lasts, and which apps have an update.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct StatusEntry: TimelineEntry {
    let date: Date
    let facts: WidgetFacts?

    var days: Int? { facts?.expires.map { max(0, Int($0.timeIntervalSince(date) / 86400)) } }
}

struct StatusProvider: TimelineProvider {
    private static var example: WidgetFacts {
        WidgetFacts(certificate: "My Certificate", expires: .now + 214 * 86400, updates: ["Reader"], ready: [], red: 0.7, green: 0.59, blue: 0.86)
    }

    func placeholder(in context: Context) -> StatusEntry { StatusEntry(date: .now, facts: Self.example) }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(StatusEntry(date: .now, facts: context.isPreview ? Self.example : WidgetFacts.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let facts = WidgetFacts.read()
        // One for each day, as that's how often the number changes. Pinion asks for a new one when anything else does.
        let midnight = Calendar.current.startOfDay(for: .now)
        let days = (1...7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: midnight) }
        completion(Timeline(entries: ([.now] + days).map { StatusEntry(date: $0, facts: facts) }, policy: .atEnd))
    }
}

struct StatusView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StatusEntry

    var body: some View {
        if let facts = entry.facts {
            switch family {
            case .accessoryInline: inline(facts)
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular(facts)
            default: full(facts)
            }
        } else if family == .accessoryCircular || family == .accessoryInline {
            Image(systemName: "questionmark")
        } else {
            Text("Open Pinion. If this stays empty, sign Pinion again with itself.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func full(_ facts: WidgetFacts) -> some View {
        let accent = Color(red: facts.red, green: facts.green, blue: facts.blue)
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Certificate", systemImage: "person.text.rectangle").font(.caption.weight(.semibold)).foregroundStyle(accent).lineLimit(1)
                Spacer(minLength: 0)
                if let days = entry.days {
                    Text(days, format: .number).font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(colour(days)).minimumScaleFactor(0.6)
                    Text(days == 1 ? "day left" : "days left").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("None yet").font(.headline)
                }
                if family == .systemSmall { status(facts).font(.footnote.weight(.semibold)).lineLimit(1).padding(.top, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if family == .systemMedium {
                VStack(alignment: .leading, spacing: 4) {
                    status(facts).font(.caption.weight(.semibold)).foregroundStyle(accent).lineLimit(1)
                    ForEach(Array((facts.ready + facts.updates).prefix(4).enumerated()), id: \.offset) { _, name in
                        Text(verbatim: name).font(.subheadline).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(URL(string: "pinion://open"))
    }

    @ViewBuilder private func status(_ facts: WidgetFacts) -> some View {
        if !facts.ready.isEmpty { Text("\(facts.ready.count) to install") } else if !facts.updates.isEmpty { Text("Updates: \(facts.updates.count)") } else { Text("Up to date") }
    }

    @ViewBuilder private func inline(_ facts: WidgetFacts) -> some View {
        if let days = entry.days { Label("\(days) days left", systemImage: "person.text.rectangle") } else { Text("No Certificates") }
    }

    private var circular: some View {
        Gauge(value: Double(min(entry.days ?? 0, 365)), in: 0...365) { Image(systemName: "person.text.rectangle") } currentValueLabel: {
            Text(entry.days ?? 0, format: .number)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .accessibilityLabel("\(entry.days ?? 0) days left")
    }

    private func rectangular(_ facts: WidgetFacts) -> some View {
        VStack(alignment: .leading) {
            Text("Certificate").font(.headline)
            if let days = entry.days { Text("\(days) days left") } else { Text("None yet") }
            status(facts)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func colour(_ days: Int) -> Color { days < 7 ? .red : days < 30 ? .orange : .primary }
}
