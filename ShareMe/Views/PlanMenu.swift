import SwiftData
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
                Button { onChoose(option.date(now: AppConfig.now) ?? date) } label: {
                    Text(option.title(now: AppConfig.now))
                    Text(when(date))
                }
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

    /// The day too, unless the choice already says it.
    private func when(_ date: Date) -> String {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: AppConfig.now), to: date).day ?? 0
        let time = date.formatted(date: .omitted, time: .shortened)
        return days < 2 ? time : "\(date.formatted(.dateTime.weekday(.wide))), \(time)"
    }
}

/// On an item: when it's going to happen, or a nudge to decide.
struct PlanButton: View {
    let item: Item
    let place: Place
    /// Set when the plan was kept but iOS won't announce it. The page says so, in `PlanNote`.
    @Binding var isSilent: Bool
    @State private var pickingTime = false

    enum Place {
        /// In the bar, by itself or not.
        case main, besideMain
        /// A row on the page.
        case page
    }

    var body: some View {
        Group {
            switch place {
            case .main: menu.buttonStyle(.main)
            case .besideMain: menu.buttonStyle(ActionButtonStyle(kind: .quiet, fills: false))
            case .page: menu.buttonStyle(.option)
            }
        }
        .accessibilityLabel(item.plannedFor.map { "Planned for \($0.formatted(Self.longDate))" } ?? "Plan It")
        .accessibilityIdentifier("planItem")
        .sensoryFeedback(.selection, trigger: item.plannedFor)
        .sheet(isPresented: $pickingTime) { PlanSheet(item: item, onChoose: choose) }
    }

    private var menu: some View {
        let symbol = item.plannedFor == nil ? "calendar" : "calendar.badge.checkmark"
        return Menu {
            PlanOptions(isPlanned: item.plannedFor != nil, onPickDate: { pickingTime = true }, onChoose: choose)
        } label: {
            if place == .page {
                OptionLabel(text: item.plannedFor.map { "Planned for \($0.formatted(Self.longDate))" } ?? "Plan It", symbol: symbol, leadsOn: false)
            } else {
                ActionLabel(item.plannedFor.map(Self.short) ?? "Plan", symbol: symbol)
            }
        }
        .menuStyle(.button)
    }

    /// "Wed 6 PM", with the minutes only when there are any. A 24-hour clock always has them.
    private static func short(_ date: Date) -> String {
        let hours = Date.FormatStyle.dateTime.weekday(.abbreviated).hour()
        let isOnTheHour = Calendar.current.component(.minute, from: date) == 0
        let hasHalves = [.oneToTwelve, .zeroToEleven].contains(Locale.current.hourCycle)
        return date.formatted(isOnTheHour && hasHalves ? hours : hours.minute())
    }

    private static let longDate = Date.FormatStyle.dateTime.weekday(.wide).month().day().hour().minute()

    private func choose(_ date: Date?) {
        Task { isSilent = await !Reminders.plan(item, for: date) }
    }
}

/// Any time: the next seven days side by side, or a whole calendar for later.
struct PlanSheet: View {
    let item: Item
    let onChoose: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(filter: #Predicate<Item> { $0.plannedFor != nil }) private var planned: [Item]
    @State private var draft: Date
    @State private var showsCalendar: Bool
    @Namespace private var tile
    /// The bar and what's below it, so the sheet is as high as they are. A guess until they've been measured.
    @State private var barHeight: CGFloat = 56
    @State private var contentHeight: CGFloat = 216

    private static let week = 7

    init(item: Item, onChoose: @escaping (Date) -> Void) {
        self.item = item
        self.onChoose = onChoose
        let start = max(item.plannedFor ?? .distantPast, AppConfig.now.addingTimeInterval(3600))
        _draft = State(initialValue: start)
        let end = Calendar.current.date(byAdding: .day, value: Self.week, to: Calendar.current.startOfDay(for: AppConfig.now)) ?? start
        _showsCalendar = State(initialValue: start >= end)
    }

    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: AppConfig.now)
        return (0..<Self.week).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    private var usesCalendar: Bool { showsCalendar || typeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if usesCalendar {
                        DatePicker("When", selection: $draft, in: AppConfig.now...).datePickerStyle(.graphical).tint(Color.brand)
                    } else {
                        strip
                        HStack(spacing: 12) {
                            Text("Time").accessibilityHidden(true) // the picker says it
                            DatePicker("Time", selection: $draft, in: AppConfig.now..., displayedComponents: .hourAndMinute).labelsHidden()
                            Spacer(minLength: 0)
                            Button("Another Day") { showsCalendar = true }.buttonStyle(WordButtonStyle(fills: false)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    Button("Plan for \(dayName)") {
                        dismiss()
                        onChoose(draft)
                    }
                    .buttonStyle(.main)
                    .accessibilityIdentifier("confirmPlan")
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { barHeight = $0 }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.page)
            .navigationTitle("Pick a Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents(usesCalendar ? [.large] : [.height(barHeight + contentHeight)])
    }

    private var dayName: String {
        if Calendar.current.isDate(draft, inSameDayAs: AppConfig.now) { return "Today" }
        let isSoon = days.contains { Calendar.current.isDate($0, inSameDayAs: draft) }
        return isSoon ? draft.formatted(.dateTime.weekday(.wide)) : draft.formatted(.dateTime.month().day())
    }

    private var strip: some View {
        HStack(spacing: 2) { ForEach(days, id: \.self) { day($0) } }
            .animation(reduceMotion ? Feel.calm : Feel.select, value: draft)
            .sensoryFeedback(.selection, trigger: Calendar.current.startOfDay(for: draft))
    }

    private func day(_ day: Date) -> some View {
        let isSelected = Calendar.current.isDate(day, inSameDayAs: draft)
        let hasPlan = planned.contains { !$0.isDone && Calendar.current.isDate($0.plannedFor ?? .distantPast, inSameDayAs: day) }
        return Button { choose(day) } label: {
            VStack(spacing: 2) {
                Text(day, format: .dateTime.weekday(.abbreviated)).font(.caption)
                Text(day, format: .dateTime.day()).font(.name(26))
                Circle().fill(Color.brand).frame(width: 5, height: 5).opacity(hasPlan ? 1 : 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(isSelected ? Color.page : .ink)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background { if isSelected { selection } }
            .contentShape(.rect)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month().day()))
        .accessibilityValue(hasPlan ? "Has a plan" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("planDay\(days.firstIndex(of: day) ?? 0)")
    }

    @ViewBuilder
    private var selection: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.ink)
        if reduceMotion { shape } else { shape.matchedGeometryEffect(id: "day", in: tile) }
    }

    /// The same time on another day. Today, that may have gone by.
    private func choose(_ day: Date) {
        let time = Calendar.current.dateComponents([.hour, .minute], from: draft)
        let date = Calendar.current.date(bySettingHour: time.hour ?? 18, minute: time.minute ?? 0, second: 0, of: day) ?? day
        draft = max(date, AppConfig.now.addingTimeInterval(60))
    }
}

/// Says so when a plan won't be announced.
struct PlanNote: View {
    let item: Item
    let isSilent: Bool

    var body: some View {
        if let note {
            Text(note).font(.footnote).foregroundStyle(Color.inkSecondary).padding(.top, 12)
        }
    }

    private var note: String? {
        guard let date = item.plannedFor else { return nil }
        if let note = PlanOption.noAlertNote(for: date, now: AppConfig.now) { return note }
        return isSilent ? "Notifications are off, so there’s no alert. It’ll be at the top of your library that day." : nil
    }
}
