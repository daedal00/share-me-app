import SwiftUI
import SwiftData
import ShareMeKit

extension Item {
    @MainActor
    var candidate: Rediscovery.Candidate { candidate(digest, cooks: AppConfig.cooks) }

    @MainActor
    func candidate(_ digest: Digest, cooks: Bool) -> Rediscovery.Candidate {
        Rediscovery.Candidate(id: id, category: category, savedAt: createdAt, openedAt: lastOpenedAt, openedBefore: openedBefore,
                              plannedFor: plannedFor, restingUntil: restingUntil, isDone: isDoneAnywhere, isFavorite: isFavorite,
                              hasPicture: imageURLString != nil, isUnnamed: needsName(digest), dinnerFit: digest.dinnerFit(cooks: cooks))
    }

    @MainActor
    func markOpened() {
        var opened = candidate
        opened.open(at: AppConfig.now)
        (lastOpenedAt, openedBefore) = (opened.openedAt, opened.openedBefore)
    }
}

extension [Item] {
    /// Without what's set aside.
    @MainActor
    var candidates: [Rediscovery.Candidate] {
        let cooks = AppConfig.cooks
        return filter { !$0.isSetAside }.map { $0.candidate($0.digest, cooks: cooks) }
    }
}

/// What Home puts before the library: something for right now, then other ways back into old saves.
@MainActor
struct Today {
    struct Suggestion: Identifiable {
        let item: Item
        let reason: Rediscovery.Reason
        var id: UUID { item.id }
    }

    /// One to a page. Several only while there's a dinner to choose.
    private(set) var hero: [Suggestion] = []
    private(set) var others: [Suggestion] = []
    private(set) var headline = ""
    /// Saves that are only a link, and are probably recipes.
    private(set) var unfinished: [Item] = []
    private(set) var forgotten: [Item] = []

    init() {}

    /// Whether there's anything besides what leads Home.
    var hasRows: Bool { !others.isEmpty || !unfinished.isEmpty || !forgotten.isEmpty }

    init(items: [Item], now: Date) {
        let read = items.filter { $0.status != .pending && !$0.isSetAside }
        let cooks = AppConfig.cooks
        var candidates: [Rediscovery.Candidate] = []
        candidates.reserveCapacity(read.count)
        // A save that's only a link has nothing to show yet, and a place of its own below. Unless it was planned.
        var links = Set<UUID>()
        for item in read {
            let digest = item.digest, candidate = item.candidate(digest, cooks: cooks)
            candidates.append(candidate)
            if digest.isLinkOnly { links.insert(candidate.id) }
        }
        let showable = candidates.filter { !links.contains($0.id) || $0.plannedFor != nil }
        let byID = Dictionary(read.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let picks = Rediscovery.picks(from: showable, cooks: cooks, now: now).filter { pick in
            [.tonightsDinner, .plannedToday, .plannedEarlier].contains(pick.reason) || !links.contains(pick.id)
        }
        let suggestions = picks.compactMap { pick in byID[pick.id].map { Suggestion(item: $0, reason: pick.reason) } }
        hero = Array(suggestions.prefix(Rediscovery.leads(picks) { byID[$0]?.needsName == true }))
        others = Array(suggestions.dropFirst(hero.count))
        headline = Rediscovery.headline(for: picks)

        let aMonthAgo = now.addingTimeInterval(-30 * 86_400)
        let recent = read.filter { $0.createdAt > aMonthAgo && !$0.isDone && ($0.category == .recipe || $0.category == .idea) && links.contains($0.id) }
        if recent.count >= 2 { unfinished = Array(recent.prefix(12)) }

        if Features.isOn(.catchUp) {
            let ids = Rediscovery.forgotten(in: candidates, now: now)
            if ids.count >= 3 { forgotten = ids.compactMap { byID[$0] } }
        }
    }

    /// Something else leads Home, so what would have joins the row below.
    mutating func makeRoom() {
        others = hero + others
        hero = []
    }

    /// What's right above isn't offered again.
    mutating func leaveOut(_ shown: Set<UUID>) {
        others.removeAll { shown.contains($0.id) }
        unfinished.removeAll { shown.contains($0.id) }
    }

    var othersTitle: String {
        guard let reason = others.first?.reason, others.allSatisfy({ $0.reason == reason }) else { return "Worth another look" }
        switch reason {
        case .weekend: return "This weekend"
        case .plannedToday, .tonightsDinner: return "Planned for today"
        case .plannedEarlier: return "You planned these"
        case .tonight: return "Good for tonight"
        case .neverOpened: return "Not opened yet"
        case .worthAnotherLook: return "Worth another look"
        }
    }
}

// MARK: - Hero

/// The top of Home: what to do now, one per page.
struct TodayHero: View {
    let today: Today
    let screen: Viewport
    @Binding var look: HeroLook?
    let open: (Item) -> Void
    let cook: (Item) -> Void

    @State private var page: UUID?
    @State private var looks: [UUID: HeroLook] = [:]
    @State private var made = 0

    private var current: UUID? { today.hero.contains { $0.id == page } ? page : today.hero.first?.id }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(today.hero) { suggestion in
                    TodayPage(suggestion: suggestion, pages: today.hero.map(\.id), screen: screen,
                              onLook: { looks[suggestion.id] = $0 }, open: open, cook: cook, plan: { plan(suggestion.item) })
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollClipDisabled()
        .scrollDisabled(today.hero.count < 2)
        .overlay(alignment: .topLeading) { headline }
        .sensoryFeedback(.success, trigger: made)
        .onChange(of: current.flatMap { looks[$0] }, initial: true) { _, new in look = new }
    }

    private var headline: some View {
        Text(today.headline)
            .font(.display(.title))
            .foregroundStyle(current.flatMap { looks[$0] }?.ink ?? .white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityIdentifier("picksHeadline")
            .accessibilityAddTraits(.isHeader)
            .accessibilitySortPriority(1)
            .frame(height: 44)
            // Beside the button in the bar, which can't grow either.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.leading, Metrics.margin)
            .padding(.trailing, 76)
            .padding(.top, max(screen.topInset - 44, 0))
            .allowsHitTesting(false)
    }

    private func plan(_ item: Item) {
        // Worked out when tapped, in case 5:30 went by in between.
        guard let date = PlanOption.tonight.date(now: AppConfig.now) else { return }
        withAnimation(.snappy) { made += 1 }
        Task { _ = await Reminders.plan(item, for: date) }
    }
}

private struct TodayPage: View {
    let suggestion: Today.Suggestion
    let pages: [UUID]
    let screen: Viewport
    let onLook: (HeroLook) -> Void
    let open: (Item) -> Void
    let cook: (Item) -> Void
    let plan: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var item: Item { suggestion.item }

    var body: some View {
        let size = HeroSize.home(screen.height, largeText: typeSize.isAccessibilitySize)
        SavedHero(item: item, size: size, topInset: screen.topInset, onLook: onLook) { look in
            ClearOfBar(top: size.contentStart(look, topInset: screen.topInset), screen: screen) {
                VStack(alignment: .leading, spacing: 0) {
                    summary(look)
                    note
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                buttons(look)
                if pages.count > 1 { dots(look) }
            }
        }
        .contentShape(.rect)
        // The words are the link for VoiceOver. This is for a tap anywhere else on the picture.
        .onTapGesture { open(item) }
    }

    private func summary(_ look: HeroLook) -> some View {
        NavigationLink(value: Route.item(item)) {
            VStack(alignment: .leading, spacing: 12) {
                // Large text needs the room for the buttons. The name still grows with it, to about 60.
                let isLarge = typeSize.isAccessibilitySize
                let isHuge = !look.isPicture && !isLarge
                NameText(text: item.digest.glance.name, size: isHuge ? 56 : 46, line: isHuge ? 51 : 42,
                         tracking: isHuge ? -3 : -1.5, maxLines: 2, minimumScale: 0.6,
                         ink: UIColor(hex: look.inkHex))
                if !look.isPicture { Spacer(minLength: 0) }
                if !look.isPicture, !isLarge, let line = item.digest.glance.ingredientLine {
                    look.ink.frame(height: 2)
                    Text(line).font(.display(.title2)).lineLimit(2)
                }
                Text(facts(look)).font(.callout.weight(.medium))
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(FadeStyle())
        .contextMenu { PickMenu(item: item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(suggestion.reason.label): \(item.title)")
        .accessibilityValue(facts(look))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(item) }
    }

    private func facts(_ look: HeroLook) -> String {
        let glance = item.digest.glance
        guard item.category == .recipe else { return item.digest.subtitle }
        var parts = [glance.time].compactMap { $0 }
        // Without a picture they're all listed already, except in large text.
        if glance.ingredientCount > 0, look.isPicture || typeSize.isAccessibilitySize || glance.ingredientLine == nil { parts.append("\(glance.ingredientCount) ingredients") }
        if let servings = glance.servings.map(Facts.servings) { parts.append(servings.label.hasPrefix("serving") ? "serves \(servings.value)" : servings.spoken) }
        return parts.isEmpty ? item.digest.subtitle : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var note: some View {
        if suggestion.reason == .tonightsDinner, let date = item.plannedFor, let note = PlanOption.noAlertNote(for: date, now: AppConfig.now) {
            Text(note).font(.footnote).padding(.top, 8)
        }
    }

    private func buttons(_ look: HeroLook) -> some View {
        ActionRow {
            primary.buttonStyle(ActionButtonStyle(kind: .onHero(look), height: 56))
            Button("Not Now") { item.rest() }
                .buttonStyle(ActionButtonStyle(kind: .onHeroQuiet(look), fills: false, height: 56))
                .accessibilityHint("Hides this for two weeks")
        }
    }

    /// For people who cook, or a recipe that was planned. For others it's something to look at first.
    private var canCook: Bool {
        guard item.category == .recipe, item.digest.details.recipe?.steps.isEmpty == false else { return false }
        return AppConfig.cooks || [.tonightsDinner, .plannedToday, .plannedEarlier].contains(suggestion.reason)
    }

    @ViewBuilder
    private var primary: some View {
        if suggestion.reason == .tonight, Features.isOn(.planning), PlanOption.tonight.date(now: AppConfig.now) != nil {
            Button("Make It Tonight", action: plan).accessibilityIdentifier("makeItTonight")
        } else if canCook {
            Button("Start Cooking") { cook(item) }
        } else {
            Button("Open \(item.category == .product ? "It" : item.category.displayName)") { open(item) }
        }
    }

    private func dots(_ look: HeroLook) -> some View {
        HStack(spacing: 6) {
            ForEach(pages, id: \.self) { id in
                Capsule().fill(look.ink.opacity(id == suggestion.id ? 1 : 0.45)).frame(width: id == suggestion.id ? 18 : 6, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

@MainActor
extension Item {
    /// "Not Now": out of the picks for two weeks.
    func rest() {
        withAnimation(.snappy) {
            plannedFor = nil
            restingUntil = .now.addingTimeInterval(14 * 86_400)
        }
        modelContext?.storeNow()
        Reminders.forget(id)
    }
}

private struct PickMenu: View {
    let item: Item

    var body: some View {
        if Features.isOn(.planning) {
            Menu {
                PlanOptions(isPlanned: item.plannedFor != nil) { date in Task { _ = await Reminders.plan(item, for: date) } }
            } label: {
                Label("Plan It", systemImage: "calendar.badge.plus")
            }
        }
        Button { item.rest() } label: { Label("Not Now", systemImage: "moon.zzz") }
    }
}

// MARK: - Rows below it

struct TodayRows: View {
    let today: Today
    /// The suggestion has a line under it already.
    var followsSuggestion = false
    let onCatchUp: () -> Void

    var body: some View {
        let onlyCatchUp = today.others.isEmpty && today.unfinished.isEmpty
        let isAgainstLine = followsSuggestion && onlyCatchUp
        VStack(alignment: .leading, spacing: 28) {
            if !today.others.isEmpty {
                shelf(today.othersTitle) {
                    ForEach(today.others) { suggestion in
                        SavedLink(item: suggestion.item, height: 200, label: "\(suggestion.reason.label): \(suggestion.item.title)")
                            .contextMenu { PickMenu(item: suggestion.item) }
                            .frame(width: 236)
                    }
                }
            }
            if !today.unfinished.isEmpty {
                shelf("Finish these", detail: "We only got the link.") {
                    ForEach(today.unfinished.prefix(6)) { SavedLink(item: $0, height: 170).frame(width: 150) }
                }
            }
            if !today.forgotten.isEmpty { CatchUpRow(items: today.forgotten, hasLine: !isAgainstLine, action: onCatchUp) }
        }
        .padding(.top, isAgainstLine ? -Metrics.rowGap : 36 - Metrics.rowGap)
    }

    private func shelf(_ title: String, detail: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                SectionTitle(title)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary) }
            }
            .padding(.horizontal, Metrics.margin)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Metrics.columnGap) { content() }
                    .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Metrics.margin, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

private struct CatchUpRow: View {
    let items: [Item]
    let hasLine: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                HStack(spacing: -22) {
                    ForEach(Array(items.prefix(3).enumerated()), id: \.element.id) { index, item in
                        SmallCover(item: item)
                            .frame(width: 48, height: 60)
                            .clipShape(.rect(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.page, lineWidth: 2))
                            .zIndex(Double(-index))
                    }
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Rediscovery.catchUpTitle(waiting: items.count)).font(.headline).foregroundStyle(Color.ink)
                    Text("Keep, plan or let go").font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Chevron()
            }
        }
        .buttonStyle(RowButtonStyle(minHeight: 92))
        .overlay(alignment: .top) { if hasLine { Hairline() } }
        .padding(.horizontal, Metrics.margin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Rediscovery.catchUpTitle(waiting: items.count))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("catchUp")
    }
}
