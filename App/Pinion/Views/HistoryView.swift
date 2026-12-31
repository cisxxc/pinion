import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model

    private var days: [(day: Date, records: [InstallRecord])] {
        Dictionary(grouping: model.installer.history.all) { Calendar.current.startOfDay(for: $0.date) }
            .map { (day: $0.key, records: $0.value) }.sorted { $0.day > $1.day }
    }

    var body: some View {
        List {
            ForEach(days, id: \.day) { day, records in
                Section {
                    ForEach(records) { record in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: record.problem == nil ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(record.problem == nil ? .green : .red)
                                .accessibilityLabel(record.problem == nil ? "Sent to iOS" : "Failed")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "\(record.name) \(record.version)").font(.headline)
                                Text(verbatim: record.bundleID).font(.footnote).foregroundStyle(.secondary)
                                Text(verbatim: "\(record.date.formatted(date: .omitted, time: .shortened)) • \(record.certificate)").font(.footnote).foregroundStyle(.secondary)
                                if let problem = record.problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(day, format: .dateTime.weekday(.wide).day().month())
                }
            }
        }
        .overlay {
            if model.installer.history.all.isEmpty {
                ContentUnavailableView("Nothing Yet", systemImage: "clock", description: Text("Every app you install from now on shows up here."))
            }
        }
        .navigationTitle("Install History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.installer.history.all.isEmpty { Button("Clear", systemImage: "trash") { model.installer.history.clear() } }
        }
    }
}
