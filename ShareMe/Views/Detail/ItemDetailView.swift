import SwiftUI
import StoreKit
import SwiftData
import ShareMeKit

struct ItemDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(InboxProcessor.self) private var processor
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(\.requestReview) private var requestReview
    @Bindable var item: Item

    @State private var editingTitle = false
    @State private var draftTitle = ""
    @State private var organizing = false
    @State private var recipeStart: RecipeStart?
    @State private var topInset: CGFloat = 0
    @FocusState private var noteFocused: Bool

    var body: some View {
        // Reading anything from an item that's gone would crash.
        if item.isDeleted || item.modelContext == nil {
            ContentUnavailableView("Deleted", systemImage: "trash")
        } else {
            content
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostHero(item: item, topInset: topInset)
                header
                    .padding(.horizontal)
                VStack(spacing: 10) {
                    actions
                    if !item.isDone, Features.isOn(.planning) || item.plannedFor != nil { PlanRow(item: item) }
                }
                .padding(.horizontal)

                Group {
                    switch item.category {
                    case .recipe: RecipeSection(item: item) { recipeStart = $0 }
                    case .place: PlaceSection(item: item)
                    case .product: ProductSection(item: item)
                    case .trip: TripSection(item: item)
                    case .idea: IdeaSection(item: item)
                    }
                    AddCaptionCard(item: item)
                    DeepReadCard(item: item)
                    noteSection
                    if !item.rawText.isEmpty { captionSection }
                }
                .padding(.horizontal)
                if Features.isOn(.moreLikeThis) { MoreLikeThis(item: item) }
                SuggestionCard(item: item).padding(.horizontal)
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(.container, edges: .top)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        .background(Color.page)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { item.markOpened() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    item.isFavorite.toggle()
                } label: {
                    Image(systemName: item.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(item.isFavorite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tint))
                }
                .accessibilityLabel(item.isFavorite ? "Unfavorite" : "Favorite")
                .sensoryFeedback(.impact(weight: .light), trigger: item.isFavorite)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { draftTitle = item.title; editingTitle = true } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    if item.category == .recipe, Features.isOn(.editDetails) {
                        Button { recipeStart = .typing } label: { Label("Edit Recipe", systemImage: "square.and.pencil") }
                    }
                    if Features.isOn(.collections) { Button { organizing = true } label: { Label("Collections", systemImage: "rectangle.stack.badge.plus") } }
                    Button { processor.reparse(item, in: context) } label: {
                        Label("Read Again", systemImage: "arrow.clockwise")
                    }
                    .disabled(item.sourceURL == nil && item.rawText.isEmpty)
                    Menu {
                        ForEach(ItemCategory.allCases) { category in
                            Button {
                                processor.move(item, to: category, in: context)
                            } label: {
                                Label(category.displayName, systemImage: category.symbolName)
                            }
                            .disabled(category == item.category)
                        }
                    } label: {
                        Label("Move To", systemImage: "folder")
                    }
                    Divider()
                    Button(role: .destructive) {
                        // LibraryView closes every page showing it.
                        undoableDelete.delete(item, in: context)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { noteFocused = false }
            }
        }
        .sheet(isPresented: $organizing) { CollectionPicker(item: item) }
        // Here and not in RecipeSection, which goes away if reading the post changes its category.
        .sheet(item: $recipeStart) { RecipeEditor(item: item, start: $0) }
        .alert("Rename", isPresented: $editingTitle) {
            TextField("Title", text: $draftTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { item.rename(to: trimmed) }
            }
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: item.platform.symbolName)
                Text([item.author, item.platform.displayName].compactMap { $0 }.joined(separator: " · "))
                Text("·")
                Text(item.createdAt, format: .relative(presentation: .named))
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            if item.status == .pending {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the post…").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            } else if item.status == .failed {
                Text(ReadRetry.hasGivenUp(failures: item.readFailures)
                     ? "Couldn’t read this post. To try once more, choose Read Again."
                     : "Couldn’t reach this post. ShareMe will try again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if let url = item.sourceURL {
                Button { openURL(url) } label: {
                    Label(openLabel, systemImage: item.category == .product ? "bag" : "arrow.up.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }

            Button {
                withAnimation(.snappy) { item.markDone(!item.isDone) }
                if item.isDone {
                    askForReviewIfEarned()
                    Task { _ = await Reminders.plan(item, for: nil) }
                }
            } label: {
                Label(item.category.doneLabel, systemImage: item.isDone ? "checkmark.circle.fill" : "circle")
                    .frame(maxWidth: item.sourceURL == nil ? .infinity : nil)
            }
            .buttonStyle(.bordered)
            .tint(item.isDone ? .green : .secondary)
            .sensoryFeedback(.success, trigger: item.isDone) { _, new in new }
        }
        .controlSize(.large)
    }

    /// Asks once someone has actually used a few things they saved. iOS decides whether to show it.
    private func askForReviewIfEarned() {
        guard !AppConfig.isUITesting,
              (try? context.fetchCount(FetchDescriptor<Item>(predicate: #Predicate { $0.isDone }))) == 3 else { return }
        requestReview()
    }

    private var openLabel: String {
        if item.category == .product, item.platform == .web, let store = item.details.product?.store {
            return "View at \(store)"
        }
        return item.platform.openLabel
    }

    private var noteSection: some View {
        SectionCard(title: "Note") {
            TextField("Add a note", text: Binding(
                get: { item.note ?? "" },
                set: { item.note = $0.isEmpty ? nil : $0 }
            ), axis: .vertical)
            .lineLimit(1...8)
            .focused($noteFocused)
        }
    }

    private var captionSection: some View {
        SectionCard {
            DisclosureGroup {
                Text(item.rawText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            } label: {
                Text("Original Caption").font(.headline)
            }
            .tint(.primary)
        }
    }
}

/// Offered only when the phone couldn't get the details out of a post and a server is available to try.
private struct DeepReadCard: View {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(DeepReader.self) private var deepReader
    let item: Item

    @State private var isReading = false
    @State private var message: String?
    @State private var paywall: PaywallReason?
    @State private var asking = false

    var body: some View {
        if deepReader.isAvailable, item.status != .pending, !(item.category == .recipe && item.recipeIsEdited), ReadQuality.assess(item.parsed) != .complete {
            SectionCard(title: "Missing Something?") {
                Text(message ?? "Deep Read uses AI to take a closer look at this post, and fills in what it finds.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button(action: readIfAllowed) {
                    HStack(spacing: 8) {
                        if isReading { ProgressView() } else { Image(systemName: "text.viewfinder") }
                        Text(isReading ? "Reading…" : "Deep Read")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(isReading)
                .accessibilityIdentifier("deepRead")
                if let remaining = deepReader.remaining, !deepReader.isAutomatic {
                    Text("\(remaining) free this month").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .sheet(item: $paywall) { PaywallView(reason: $0) }
            .sheet(isPresented: $asking) {
                if let reader = deepReader.reader {
                    AIQuestionView(reader: reader) {
                        read()
                        processor.readWaiting(except: item.id, in: context)
                    }
                }
            }
        }
    }

    /// Someone who said no before and taps this again is asked again, since they're the one asking for it.
    private func readIfAllowed() {
        if deepReader.isAllowed { read() } else { asking = true }
    }

    private func read() {
        isReading = true
        Task {
            do {
                try await processor.deepRead(item, in: context)
                message = "That’s everything this post says."
            } catch DeepReader.Failure.allowanceUsed {
                if deepReader.isAutomatic || !Features.isOn(.pro) { message = "You’ve used this month’s Deep Reads. They reset on the 1st." } else { paywall = .deepRead }
            } catch DeepReader.Failure.notAllowed {
                asking = true
            } catch DeepReader.Failure.nothingToRead {
                message = "This post doesn’t have any more text to read. The details may only be in the video."
            } catch {
                message = "Couldn’t reach the server. Check your connection and try again."
            }
            isReading = false
        }
    }
}
