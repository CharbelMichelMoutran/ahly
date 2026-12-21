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
                Section {} header: { ScreenTitle(store.elderName) }

                if !recentAlerts.isEmpty {
                    Section {
                        ForEach(recentAlerts) { AlertRow(alert: $0) }
                    } header: {
                        SectionTitle("Needs your attention")
                    }
                }

                if let memory = store.feed?.memory, memory.status != "off" {
                    MemorySection(memory: memory, name: store.elderName)
                }

                Section {
                    if let today {
                        Text(today.summary).padding(.vertical, 4)
                    } else {
                        Text("No update yet today. One appears after \(store.elderName) talks with the companion.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    SectionTitle("Today")
                }

                if !earlier.isEmpty {
                    Section {
                        ForEach(earlier) { day in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(Day.label(day.day)).font(.system(.subheadline, design: .rounded, weight: .bold))
                                Text(day.summary).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        SectionTitle("Earlier")
                    }
                }

                Section {
                } footer: {
                    Text("Updates can take a few hours to reach this phone. Open the app or pull down to check now.")
                }
            }
            .ahlyScreen(store.elderName)
            .refreshable { await store.refresh() }
        }
    }
}

private struct AlertRow: View {
    let alert: Feed.Alert

    private var icon: (String, Color) {
        switch alert.kind {
        case "distress": ("exclamationmark.triangle.fill", .deepRed)
        case "confusion": ("questionmark.circle.fill", .amber)
        default: ("bubble.left.fill", .terracotta)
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

/// What the daily memory chats noticed this week, compared with her own first two weeks. No scores, no diagnosis.
private struct MemorySection: View {
    let memory: Feed.Memory
    let name: String

    var body: some View {
        Section {
            switch memory.status {
            case "baseline":
                VStack(alignment: .leading, spacing: 8) {
                    Text("Getting to know \(name)'s usual way of talking: \(memory.done) of \(memory.needed) daily chats.")
                    ProgressView(value: Double(memory.done), total: Double(memory.needed)).tint(.terracotta)
                }
                .padding(.vertical, 4)
            case "waiting":
                Text("Not enough daily chats this week to compare with \(name)'s usual.")
                    .foregroundStyle(.secondary)
            case "steady":
                Label("\(name)'s daily chats look as usual this week.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.terracotta)
                    .padding(.vertical, 4)
            default:
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(memory.lines, id: \.self) { line in
                        Label(line, systemImage: "circle.fill")
                            .labelStyle(BulletLabel())
                    }
                    if memory.doctor {
                        Text("Several changes showed up together. It may be worth mentioning to \(name)'s doctor at the next visit.")
                            .font(.callout.weight(.medium))
                            .padding(.top, 4)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            SectionTitle("Memory this week")
        } footer: {
            Text("Compared with \(name)'s own first two weeks of daily chats. This notices changes; it is not a diagnosis.")
        }
    }
}

private struct BulletLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.font(.system(size: 6)).foregroundStyle(Color.amber)
            configuration.title
        }
    }
}
