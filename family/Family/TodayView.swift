import SwiftUI

/// Alerts pinned at the top, today's summary, then earlier days back 30 days.
struct TodayView: View {
    @Environment(Store.self) private var store

    private var days: [Feed.Day] { store.feed?.days ?? [] }
    private var today: Feed.Day? { days.first { $0.day == Day.today } }
    private var earlier: [Feed.Day] { days.filter { $0.day != Day.today } }
    private var recentAlerts: [Feed.Alert] {
        (store.feed?.alerts ?? []).filter { $0.createdAt > Date().addingTimeInterval(-7 * 86_400) }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.feed?.demo == true {
                    Section {
                        Label("Demo with simulated data. Hoda is not a real person.", systemImage: "theatermasks")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if !recentAlerts.isEmpty {
                    Section("Needs your attention") {
                        ForEach(recentAlerts) { AlertRow(alert: $0) }
                    }
                }

                Section("Today") {
                    if let today {
                        Text(today.summary).padding(.vertical, 4)
                    } else {
                        Text("No update yet today. One appears after \(store.elderName) talks with the companion.")
                            .foregroundStyle(.secondary)
                    }
                }

                if !earlier.isEmpty {
                    Section("Earlier") {
                        ForEach(earlier) { day in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(Day.label(day.day)).font(.subheadline.weight(.semibold))
                                Text(day.summary).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section {
                } footer: {
                    Text("Updates can take a few hours to reach this phone. Open the app or pull down to check now.")
                }
            }
            .navigationTitle(store.elderName)
            .refreshable { await store.refresh() }
        }
    }
}

private struct AlertRow: View {
    let alert: Feed.Alert

    private var icon: (String, Color) {
        switch alert.kind {
        case "distress": ("exclamationmark.triangle.fill", .red)
        case "confusion": ("questionmark.circle.fill", .orange)
        default: ("bubble.left.fill", .blue)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon.0).foregroundStyle(icon.1).font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(alert.content)
                Text(alert.createdAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
