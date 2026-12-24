import SwiftData
import SwiftUI
import ShareMeKit

/// When the library last scrolled. Not observed, so it can change on every frame.
final class Movement {
    var last = Date.distantPast
}

/// Offers the Daily Pick once, after someone has planned or finished something they saved: that's when it's clear
/// what it would be good for. It also keeps the coming ones up to date while the library changes.
struct DailyPickPrompt: ViewModifier {
    let items: [Item]
    let isIdle: Bool
    let movement: Movement
    /// Stays true once it has come up, so nothing else is asked in the same visit.
    @Binding var isAsking: Bool
    @Binding var showing: Bool
    @Environment(\.modelContext) private var context

    private static let quiet: TimeInterval = 1.5

    private var isDue: Bool { Features.isOn(.dailyPick) && !AppConfig.dailyPick && !AppConfig.dailyPickAsked }
    private var used: Int { items.reduce(0) { $0 + ($1.isDoneAnywhere ? 1 : 0) + ($1.plannedFor == nil ? 0 : 1) } }

    func body(content: Content) -> some View {
        content
            .onChange(of: used) { before, now in if now > before, isDue { isAsking = true } }
            .task(id: isAsking && isIdle && isDue) {
                guard isAsking, isIdle, isDue, !showing else { return }
                // Doing anything else in the meantime cancels this, and scrolling starts it over.
                repeat { try? await Task.sleep(for: .seconds(Self.quiet)) } while !Task.isCancelled && Date.now.timeIntervalSince(movement.last) < Self.quiet
                // After a no to notifications, a yes here could only disappoint.
                let isRefused = await Reminders.areRefused()
                guard !Task.isCancelled else { return }
                // Right after iOS's own question it would be one too many. This runs again when the app is next opened.
                guard !Reminders.iOSAsked else { return }
                // Without an example to show there's nothing to say yes to. The next use asks again.
                guard !isRefused, DailyAlerts.supply(in: context) == .enough else {
                    isAsking = false
                    return
                }
                AppConfig.dailyPickAsked = true
                showing = true
            }
            .sheet(isPresented: $showing) { DailyPickQuestion() }
            .task(id: changes) {
                // Several changes often come together.
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled, DailyAlerts.isOn { DailyAlerts.refresh(in: context) }
            }
    }

    /// Different whenever something changed that the coming picks depend on.
    private var changes: Int {
        guard DailyAlerts.isOn else { return 0 }
        var hasher = Hasher()
        for item in items {
            hasher.combine(item.id)
            hasher.combine(item.title)
            hasher.combine(item.categoryRaw)
            hasher.combine(item.statusRaw)
            hasher.combine(item.note)
            hasher.combine(item.imageURLString)
            hasher.combine(item.isDoneAnywhere)
            hasher.combine(item.plannedFor)
            hasher.combine(item.restingUntil)
            hasher.combine(item.lastOpenedAt)
        }
        return hasher.finalize()
    }
}

struct DailyPickQuestion: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var example: DailyPick.Words?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("One thing a day?")
                    .font(.display(.largeTitle))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("dailyPickQuestion")
                    .padding(.bottom, 8)
                Text("\(AppInfo.name) can bring back one thing you saved, picked to suit the moment, at most once a day. It stops by itself if you stay away.")
                    .foregroundStyle(Color.inkSecondary)
                if let example { card(example).padding(.top, 20) }
                DailyPickTime()
                    .padding(.vertical, 14)
                    .overlay(alignment: .bottom) { Hairline() }
                    .padding(.top, 8)
                Text(failed ? DailyPickSettings.notificationsOff : "You can change this in Settings.")
                    .font(.footnote)
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.top, 12)
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Color.ink)
            .padding(24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.page)
        .safeAreaInset(edge: .bottom) { answers }
        .presentationDetents([.fraction(0.65), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.page)
        .onAppear { example = DailyAlerts.example(in: context) }
    }

    /// The next one, in its own words.
    private func card(_ words: DailyPick.Words) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(words.title).font(.headline)
            Text(words.body).font(.subheadline).foregroundStyle(Color.inkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.panel, in: .rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("For example: \(words.title) \(words.body)")
        .accessibilityIdentifier("dailyPickExample")
    }

    private var answers: some View {
        VStack(spacing: 10) {
            Button("Turn On", action: turnOn).buttonStyle(.main).accessibilityIdentifier("turnOnDailyPick")
            Button("Not Now") { dismiss() }.buttonStyle(.quiet).accessibilityIdentifier("declineDailyPick")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Color.page)
    }

    private func turnOn() {
        Task {
            if await DailyAlerts.set(true, in: context) { dismiss() } else { failed = true }
        }
    }
}

/// Its part of Settings.
struct DailyPickSettings: View {
    /// The weekly reminder has Thursdays while it's on.
    let hasWeekly: Bool
    @Environment(\.modelContext) private var context
    @State private var isOn = AppConfig.dailyPick
    @State private var failed = false
    @State private var supply = DailyAlerts.Supply.enough

    static var notificationsOff: String { "Notifications are off for \(AppInfo.name). You can turn them on in the Settings app." }

    var body: some View {
        Section {
            Toggle("Daily Pick", isOn: Binding(get: { isOn }, set: set)).switchStyle()
            if isOn { DailyPickTime() }
        } footer: {
            Text(explanation)
        }
        .task {
            supply = DailyAlerts.supply(in: context)
            // They may have been turned off outside the app since.
            if isOn { failed = await Reminders.areRefused() }
        }
    }

    private var explanation: String {
        if failed { return Self.notificationsOff }
        var parts = ["At most one notification a day, with something you saved, picked to suit the moment."]
        switch supply {
        case .nothing: parts.append("There isn’t enough to pick from yet. It starts by itself once there is.")
        case .little: parts.append("There isn’t much to pick from yet, so many days will be quiet.")
        case .enough: break
        }
        if hasWeekly { parts.append("On Thursdays you get the weekly reminder instead.") }
        parts.append("It stops if you stay away.")
        return parts.joined(separator: " ")
    }

    private func set(_ on: Bool) {
        withAnimation(.snappy) { isOn = on }
        Task {
            failed = await !DailyAlerts.set(on, in: context)
            withAnimation(.snappy) { isOn = AppConfig.dailyPick }
        }
    }
}

private struct DailyPickTime: View {
    @Environment(\.modelContext) private var context
    @State private var time: Date

    init() {
        let minutes = AppConfig.dailyPickTime
        _time = State(initialValue: Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now)
    }

    var body: some View {
        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            .accessibilityIdentifier("dailyPickTime")
            .onChange(of: time) { _, new in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: new)
                AppConfig.dailyPickTime = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                DailyAlerts.refresh(in: context)
            }
    }
}
