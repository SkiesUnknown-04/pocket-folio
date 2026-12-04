import SwiftUI
import SwiftData

/// Everything done in the last 60 days, newest first. Each step can be undone.
struct RecentChangesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ActivityEntry.date, order: .reverse) private var entries: [ActivityEntry]
    @State private var confirming: ActivityEntry?
    @State private var tick = 0

    var body: some View {
        List {
            Section {
                if entries.isEmpty {
                    Text("Nothing yet. Steps like buying something, sending money on payday or closing a month show up here, and you can undo them.")
                        .foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    row(entry)
                }
            } footer: {
                Text("Kept for \(History.keepDays) days. Undo puts things back as they were before that step. Anything you did after it stays as it is.")
            }
        }
        .navigationTitle("Recent changes")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: tick)
        .confirmationDialog(confirming.map { "Undo “\($0.title)”?" } ?? "", isPresented: Binding(
            get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible) {
            Button("Undo it") {
                if let entry = confirming {
                    withAnimation(.snappy) { History.undo(entry, context: context) }
                    tick += 1
                }
                confirming = nil
            }
            Button("Keep it", role: .cancel) { confirming = nil }
        }
    }

    private func row(_ entry: ActivityEntry) -> some View {
        let undone = entry.undoneAt != nil
        return HStack(spacing: 12) {
            Image(systemName: entry.icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(undone ? Color.secondary : Color.pfAccent)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(.tertiarySystemFill)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .strikethrough(undone)
                    .foregroundStyle(undone ? Color.secondary : Color.primary)
                    .lineLimit(2)
                Text(undone ? "Undone" : when(entry.date))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !undone {
                Button("Undo") { confirming = entry }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Undo \(entry.title)")
            }
        }
        .frame(minHeight: 52)
    }

    private func when(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return "Today, \(time)" }
        if cal.isDateInYesterday(date) { return "Yesterday, \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", \(time)"
    }
}
