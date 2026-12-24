import SwiftData
import SwiftUI
import ShareMeKit

/// One question and a line to write on. What someone types is the collection's name, as they wrote it.
struct StartCollection: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(LibrarySaver.self) private var saver
    @Query private var collections: [ItemCollection]
    let onStart: (ItemCollection, CollectionOpening) -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    private static let longestName = 60
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NameText(text: "What are you into right now?", size: 52, line: 48, tracking: -1.2, maxLines: 4, minimumScale: 0.7)
                    TextField("What are you into right now?", text: $name, prompt: Text(verbatim: ""))
                        .font(.name(30))
                        .foregroundStyle(Color.ink)
                        .tint(Color.brand)
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(start)
                        .onChange(of: name) { _, new in if new.count > Self.longestName { name = String(new.prefix(Self.longestName)) } }
                        .frame(minHeight: 52)
                        .overlay(alignment: .bottom) { Color.ink.frame(height: 2).accessibilityHidden(true) }
                        .accessibilityIdentifier("collectionNameField")
                        .padding(.top, 26)
                    Text("Say it your way. You can add more later.").foregroundStyle(Color.inkSecondary).padding(.top, 14)
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 28)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .floatingAtBottom {
                ActionBar {
                    Button("Start This Collection", action: start)
                        .buttonStyle(.main)
                        .disabled(trimmed.isEmpty)
                        .accessibilityIdentifier("startThisCollection")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onAppear { focused = true }
    }

    private func start() {
        let name = trimmed
        guard !name.isEmpty else { return }
        dismiss()
        // The same words again mean the one that's there.
        if let existing = collections.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            onStart(existing, .page)
            return
        }
        let collection = ItemCollection(name: name, style: .suggested(for: name))
        context.insert(collection)
        saver.save(context)
        onStart(collection, .starting)
    }
}

/// When it's for, and who with. Asked once, after the first pictures, and never needed.
struct CollectionDateSheet: View {
    private enum Choice: Hashable {
        case tomorrow, weekend, other, none
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let collection: ItemCollection
    let isAsking: Bool
    @State private var choice: Choice
    @State private var day: Date
    @State private var hasTime: Bool
    @State private var companion: String
    @State private var size: PresentationDetent
    @FocusState private var focused: Bool

    init(collection: ItemCollection, isAsking: Bool) {
        self.collection = collection
        self.isAsking = isAsking
        let now = AppConfig.now
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now
        let isOther = collection.date.map { !Calendar.current.isDate($0, inSameDayAs: tomorrow) } ?? false
        _choice = State(initialValue: collection.date == nil ? .none : isOther ? .other : .tomorrow)
        let hasTime = collection.dateHasTime
        // Three in the afternoon, until they say otherwise.
        _day = State(initialValue: (hasTime ? collection.date : nil) ?? Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: collection.date ?? tomorrow) ?? now)
        _hasTime = State(initialValue: hasTime)
        _companion = State(initialValue: collection.companion ?? CollectionStyle.companion(in: collection.name) ?? "")
        _size = State(initialValue: isOther ? .large : Self.short)
    }

    private static let short = PresentationDetent.fraction(0.68)
    private var isTrip: Bool { collection.style.view == .map }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(isTrip ? "When do you leave?" : "Is there a date?")
                tiles.padding(.top, 16)
                if choice == .other {
                    DatePicker("Date", selection: $day, in: Calendar.current.startOfDay(for: AppConfig.now)..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .tint(Color.brand)
                        .padding(.top, 8)
                }
                if choice != .none { time.padding(.top, 14) }
                Text(isTrip ? "Who are you going with?" : "Who’s it for, or with?").font(.display(.title3)).foregroundStyle(Color.ink).padding(.top, 24)
                TextField("Only me", text: $companion, prompt: .hint("Only me"))
                    .focused($focused)
                    .submitLabel(.done)
                    .textContentType(.name)
                    .accessibilityIdentifier("companionField")
                    .fieldStyle(isFocused: focused)
                    .padding(.top, 12)
                Text("Only you see this. Nobody is told or invited.").font(.footnote).foregroundStyle(Color.inkSecondary).padding(.top, 8)
                Button(choice == .none ? "Done" : "Save the Date", action: save).buttonStyle(.main).padding(.top, 20).accessibilityIdentifier("saveDate")
                Button(isAsking ? "Skip" : "Cancel") { dismiss() }.buttonStyle(WordButtonStyle(color: .ink)).padding(.top, 6).accessibilityIdentifier("skipDate")
                if choice != .none {
                    Text("It goes first in \(AppInfo.name) when the day is near. There’s no alert.").font(.footnote).foregroundStyle(Color.inkSecondary).padding(.top, 8)
                }
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 30)
            .padding(.bottom, 16)
            .frame(maxWidth: Metrics.textWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.page)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [Self.short, .large], selection: $size)
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.page)
        .animation(.snappy, value: choice)
        .sensoryFeedback(.selection, trigger: choice)
    }

    private var tiles: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 1 : 2)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: AppConfig.now) ?? AppConfig.now
        return LazyVGrid(columns: columns, spacing: 10) {
            tile(.tomorrow, "Tomorrow", Self.dayText(tomorrow))
            tile(.weekend, "This weekend", Self.dayText(CollectionDay.weekend(after: AppConfig.now)))
            tile(.other, "Another day", choice == .other ? Self.dayText(day) : "Choose a date")
            tile(.none, "No date", "Just collecting")
        }
    }

    private static func dayText(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide)) }

    private func tile(_ option: Choice, _ title: String, _ detail: String) -> some View {
        Button {
            choice = option
            focused = false
            if option == .other { size = .large }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Color.ink)
                Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary)
            }
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(TileStyle(isSelected: choice == option))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(choice == option ? .isSelected : [])
    }

    private var time: some View {
        HStack(spacing: 12) {
            Toggle("At a certain time", isOn: $hasTime.animation(.snappy)).switchStyle()
            if hasTime { DatePicker("Time", selection: $day, displayedComponents: .hourAndMinute).labelsHidden() }
        }
        .frame(minHeight: 44)
    }

    private func save() {
        let calendar = Calendar.current
        let chosen: Date?
        switch choice {
        case .tomorrow: chosen = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: AppConfig.now))
        case .weekend: chosen = CollectionDay.weekend(after: AppConfig.now)
        case .other: chosen = day
        case .none: chosen = nil
        }
        let clock = calendar.dateComponents([.hour, .minute], from: day)
        collection.setDate(chosen.map { calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: $0) ?? $0 }, hasTime: hasTime)
        let name = companion.trimmingCharacters(in: .whitespacesAndNewlines)
        collection.companion = name.isEmpty ? nil : name
        dismiss()
    }
}
