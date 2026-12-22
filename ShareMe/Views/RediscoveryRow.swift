import SwiftUI
import SwiftData
import ShareMeKit

extension Item {
    var candidate: Rediscovery.Candidate {
        Rediscovery.Candidate(id: id, category: category, savedAt: createdAt, openedAt: lastOpenedAt, openedBefore: openedBefore,
                              plannedFor: plannedFor, restingUntil: restingUntil, isDone: isDone, isFavorite: isFavorite,
                              hasPicture: imageURL != nil, dinnerFit: dinnerFit)
    }

    private var dinnerFit: DinnerFit {
        guard category == .recipe, !isDone else { return .good } // never asked about, so skip reading the details
        return DinnerFit(title: title, ingredientCount: details.recipe?.ingredients.count ?? 0)
    }

    func markOpened() {
        var opened = candidate
        opened.open(at: AppConfig.now)
        (lastOpenedAt, openedBefore) = (opened.openedAt, opened.openedBefore)
    }
}

/// A few saves worth opening right now, each with the reason it's here.
struct RediscoveryRow: View {
    let items: [Item]
    /// Changes when the library comes back on screen, so the picks are chosen again for the time it is by then.
    let shownAt: Date
    var onCatchUp: () -> Void
    @State private var made = 0

    var body: some View {
        let now = AppConfig.now
        let candidates = items.filter { $0.status != .pending }.map(\.candidate)
        let picks = Rediscovery.picks(from: candidates, now: now)
        let forgotten = Rediscovery.forgotten(in: candidates, now: now).count
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if !picks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Rediscovery.headline(for: picks))
                        .font(.display(.title))
                        .accessibilityIdentifier("picksHeadline")
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if forgotten >= 3, Features.isOn(.catchUp) {
                        Button("Catch Up (\(forgotten))", action: onCatchUp)
                            .font(.subheadline)
                            .accessibilityIdentifier("catchUp")
                    }
                }
                .padding(.horizontal)
                if let dinner = picks.first, dinner.reason == .tonightsDinner, let date = byID[dinner.id]?.plannedFor,
                   let note = PlanOption.noAlertNote(for: date, now: now) {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Metrics.gridSpacing) {
                        ForEach(picks, id: \.id) { pick in
                            if let item = byID[pick.id] { card(item, reason: pick.reason) }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal)
                }
                .scrollTargetBehavior(.viewAligned)
                .sensoryFeedback(.success, trigger: made)
            }
        }
    }

    private func card(_ item: Item, reason: Rediscovery.Reason) -> some View {
        NavigationLink(value: item) {
            CoverView(item: item, size: .large, eyebrow: reason.label) {
                CoverCaption(item: item).frame(minHeight: 44)
            }
            .frame(height: 380)
            .clipShape(.rect(cornerRadius: Metrics.heroRadius, style: .continuous))
        }
        .buttonStyle(CardButtonStyle())
        .contextMenu {
            if Features.isOn(.planning) {
            Menu {
                PlanOptions(isPlanned: item.plannedFor != nil) { date in Task { _ = await Reminders.plan(item, for: date) } }
            } label: {
                Label("Plan It", systemImage: "calendar.badge.plus")
            }
            }
            Button {
                withAnimation(.snappy) {
                    item.plannedFor = nil
                    item.restingUntil = .now.addingTimeInterval(14 * 86_400)
                }
                Reminders.forget(item.id)
            } label: {
                Label("Not Now", systemImage: "moon.zzz")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reason.label): \(item.title)")
        .accessibilityAddTraits(.isButton)
        // Beside the link, not inside it, so each can be tapped and read out on its own.
        .overlay(alignment: .bottomTrailing) {
            if reason == .tonight, Features.isOn(.planning), let tonight = PlanOption.tonight.date(now: AppConfig.now) {
                Button("Make It Tonight") {
                    withAnimation(.snappy) { made += 1 }
                    // Worked out again when tapped, in case 5:30 went by in between.
                    let date = PlanOption.tonight.date(now: AppConfig.now) ?? tonight
                    Task { _ = await Reminders.plan(item, for: date) }
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(.white, in: .capsule)
                .buttonStyle(.plain)
                .padding(20)
                .accessibilityIdentifier("makeItTonight")
            }
        }
        // A little narrower than the screen, so the next one shows.
        .containerRelativeFrame(.horizontal) { width, _ in min(width - 56, 420) }
    }
}

/// Things in the library about the same subject as the one being read.
struct MoreLikeThis: View {
    @Environment(\.modelContext) private var context
    @Environment(UndoableDelete.self) private var undoableDelete
    let item: Item
    @State private var similar: [Item] = []

    var body: some View {
        // Not a Group: with nothing to show yet, a Group would never run the task below.
        VStack(spacing: 0) {
            if !similar.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("More Like This")
                        .font(.display(.title2))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: Metrics.gridSpacing) {
                            ForEach(similar) { other in
                                NavigationLink(value: other) { ItemCard(item: other).frame(width: 170) }
                                    .buttonStyle(CardButtonStyle())
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
        }
        .task(id: item.title) { await find() }
        // Let go of a deleted item before its data disappears.
        .onChange(of: undoableDelete.pending?.id) { _, id in similar.removeAll { $0.id == id } }
    }

    private func find() async {
        guard let all = try? context.fetch(FetchDescriptor<Item>()) else { return }
        let target = item.document
        let documents = all.filter { $0.status != .pending }.map(\.descriptiveText)
        // Large libraries take a moment, so compare away from the main thread.
        let ids = await Task.detached(priority: .utility) {
            Similarity.closest(to: target, in: documents.map { Similarity.Document(id: $0.id, category: $0.category, text: $0.text) }).map(\.id)
        }.value
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        similar = ids.compactMap { byID[$0] }.filter { !$0.isDeleted && $0.id != undoableDelete.pending?.id }
    }
}

extension Item {
    var descriptiveText: (id: UUID, category: ItemCategory, text: String) {
        (id, category, [title, summary ?? "", details.place?.city ?? "", String(rawText.prefix(1500))].joined(separator: " "))
    }

    var document: Similarity.Document { Similarity.Document(id: id, category: category, text: descriptiveText.text) }
}
