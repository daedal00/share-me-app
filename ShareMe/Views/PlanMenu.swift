import SwiftUI
import ShareMeKit

/// "Tonight", "This Weekend" and so on, for use inside a menu.
struct PlanOptions: View {
    let isPlanned: Bool
    var onPickDate: (() -> Void)?
    let onChoose: (Date?) -> Void

    var body: some View {
        ForEach(PlanOption.allCases, id: \.self) { option in
            if let date = option.date(now: AppConfig.now) {
                // Worked out again when tapped, in case 5:30 went by in between.
                Button(option.title(now: AppConfig.now)) { onChoose(option.date(now: AppConfig.now) ?? date) }
            }
        }
        if let onPickDate {
            Button(action: onPickDate) { Label("Pick a Time…", systemImage: "calendar") }
        }
        if isPlanned {
            Divider()
            Button(role: .destructive) { onChoose(nil) } label: { Label("Remove Plan", systemImage: "calendar.badge.minus") }
        }
    }
}

/// On an item: when it's going to happen, or a nudge to decide.
struct PlanRow: View {
    let item: Item
    @State private var pickingDate = false
    @State private var draft = Date.now
    @State private var silent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                PlanOptions(isPlanned: item.plannedFor != nil, onPickDate: {
                    draft = max(item.plannedFor ?? .now, .now.addingTimeInterval(3600))
                    pickingDate = true
                }, onChoose: choose)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.plannedFor == nil ? "calendar.badge.plus" : "calendar")
                        .foregroundStyle(item.category.tint)
                    if let date = item.plannedFor {
                        Text(date, format: .dateTime.weekday(.wide).month().day().hour().minute())
                    } else {
                        Text("Plan It")
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.tertiary)
                }
                .font(.body.weight(.medium))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            }
            .accessibilityLabel(item.plannedFor.map { "Planned for \($0.formatted(.dateTime.weekday(.wide).month().day().hour().minute()))" } ?? "Plan It")
            .accessibilityIdentifier("planItem")
            .sensoryFeedback(.selection, trigger: item.plannedFor)
            if let note = alertNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
        }
        .sheet(isPresented: $pickingDate) {
            NavigationStack {
                DatePicker("When", selection: $draft, in: Date.now...)
                    .datePickerStyle(.graphical)
                    .padding(.horizontal)
                    .navigationTitle("Plan It")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingDate = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                pickingDate = false
                                choose(draft)
                            }
                            .fontWeight(.semibold)
                        }
                    }
            }
            .presentationDetents([.large])
        }
    }

    private var alertNote: String? {
        guard let date = item.plannedFor else { return nil }
        if let note = PlanOption.noAlertNote(for: date, now: AppConfig.now) { return note }
        return silent ? "Notifications are off, so there’s no alert. It’ll be at the top of your library that day." : nil
    }

    private func choose(_ date: Date?) {
        Task { silent = await !Reminders.plan(item, for: date) }
    }
}
