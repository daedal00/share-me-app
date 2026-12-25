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
    let library: [Item]
    /// The back button's color, which has to suit what's behind it.
    @Binding var backTint: Color?

    @State private var editingTitle = false
    @State private var namingOnPage = false
    @State private var draftTitle = ""
    @State private var organizing = false
    @State private var recipeStart: RecipeStart?
    @State private var screen = Viewport()
    @State private var heroLook: HeroLook?
    @State private var heroIsPast = false
    @State private var isCooking: Bool
    @State private var finishedCooking = false
    @State private var planIsSilent = false
    @State private var pickingTime = false
    @State private var isPlanning: Bool
    @FocusState private var noteFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let steps = "steps"

    init(item: Item, library: [Item], isCooking: Bool = false, isPlanning: Bool = false, backTint: Binding<Color?>) {
        self.item = item
        self.library = library
        _isCooking = State(initialValue: isCooking)
        _isPlanning = State(initialValue: isPlanning)
        _backTint = backTint
    }

    private var barLook: HeroLook? { heroIsPast ? nil : heroLook }
    private var details: ItemDetails { item.digest.details }
    private var canPlan: Bool { !item.isDone && Features.isOn(.planning) }

    var body: some View {
        // Reading anything from an item that's gone would crash.
        if item.isDeleted || item.modelContext == nil {
            ContentUnavailableView("Deleted", systemImage: "trash")
        } else {
            content
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            page
                .floatingAtBottom {
                    // Out of the way of the keyboard.
                    if !noteFocused { actionBar(proxy) }
                }
                .task {
                    guard isCooking || isPlanning else { return }
                    // Once the page has slid in.
                    try? await Task.sleep(for: .seconds(0.5))
                    if isPlanning {
                        isPlanning = false
                        pickingTime = canPlan
                        return
                    }
                    withAnimation(.smooth) { proxy.scrollTo(Self.steps, anchor: belowBar) }
                }
        }
        .background(Color.page)
        .barOverHero(title: item.digest.glance.name, look: barLook)
        // Only an arrow for going back. The name of the last page wouldn't be readable over a picture.
        .toolbarRole(.editor)
        .toolbar { toolbar }
        .onGeometryChange(for: Viewport.self) { Viewport($0) } action: { screen = $0 }
        .onChange(of: barLook, initial: true) { _, look in backTint = look.map { BarIcon.ink($0) } ?? .ink }
        .onAppear {
            item.markOpened()
            processor.showing(item, in: context)
            backTint = barLook.map { BarIcon.ink($0) } ?? .ink
            UIApplication.shared.isIdleTimerDisabled = isCooking
        }
        .onChange(of: isCooking) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear {
            processor.left(item)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .sheet(isPresented: $organizing) { CollectionPicker(item: item) }
        // Here and not in RecipeSection, which goes away if reading the post changes its category.
        .sheet(isPresented: $pickingTime) { PlanSheet(item: item, onChoose: plan) }
        .sheet(item: $recipeStart) { RecipeEditor(item: item, start: $0) }
        .sheet(isPresented: $namingOnPage) { NameAFewView(only: [item.id]) }
        .onChange(of: item.needsName) { _, needsName in
            if !needsName { namingOnPage = false }
        }
        .alert(item.needsName ? "Name It" : "Rename", isPresented: $editingTitle) {
            TextField(item.needsName ? "Name" : "Title", text: $draftTitle, prompt: Text(item.needsName ? "Name" : item.title))
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { item.rename(to: trimmed) }
            }
        }
        .confirmationDialog("All done?", isPresented: $finishedCooking, titleVisibility: .visible) {
            Button("Mark as Cooked") { toggleDone() }
            Button("Not Yet", role: .cancel) {}
        }
    }

    /// The page runs behind the navigation bar, so its very top is no place to scroll to.
    private var belowBar: UnitPoint { UnitPoint(x: 0.5, y: max(screen.topInset - 20, 0) / max(screen.height, 1)) }

    // MARK: Page

    private var page: some View {
        let barBottom = screen.topInset
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ItemHero(item: item, screen: screen, look: $heroLook)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { heroIsPast = $0 }
                Group {
                    if !item.isLinkOnly, let problem = item.readProblem {
                        Text(problem).foregroundStyle(Color.inkSecondary).padding(.top, 20)
                    }
                    if item.isLinkOnly { LinkOnlySection(item: item, onEdit: { recipeStart = $0 }, onName: rename) } else { categorySection }
                    // A place has it under its address. A link has nothing to be done with yet, so it's in the menu.
                    if item.category != .place, !item.isLinkOnly {
                        // Everything else ends in a line: facts, ingredients and steps.
                        let hasLineAbove = item.category == .trip || item.category == .idea
                        DoneRow(item: item, hasLineAbove: hasLineAbove, onToggle: toggleDone).padding(.top, hasLineAbove ? 24 : 0)
                    }
                    if canPlan, plansInPage { PlanButton(item: item, place: .page, isSilent: $planIsSilent) }
                    if Features.isOn(.planning) { PlanNote(item: item, isSilent: planIsSilent) }
                    if !item.isLinkOnly { AddCaptionCard(item: item) }
                    DeepReadCard(item: item)
                    noteSection
                    if !item.rawText.isEmpty { captionSection }
                    if item.lacksLink, !item.isLinkOnly {
                        Text("Instagram didn’t give us a link to this post, so it can’t be opened from here. It’s still in your chat with \(AppInfo.name) on Instagram.")
                            .font(.footnote)
                            .foregroundStyle(Color.inkSecondary)
                            .padding(.top, 20)
                            .accessibilityIdentifier("noLink")
                    }
                }
                .padding(.horizontal, Metrics.margin)
                if Features.isOn(.moreLikeThis) { MoreLikeThis(item: item, library: library) }
                SuggestionCard(item: item).padding(.horizontal, Metrics.margin).padding(.top, 24)
            }
            .foregroundStyle(Color.ink)
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder
    private var categorySection: some View {
        switch item.category {
        case .recipe: RecipeSection(item: item, isCooking: isCooking, stepsID: Self.steps) { recipeStart = $0 }
        case .place: PlaceSection(item: item, onToggleDone: toggleDone)
        case .product: ProductSection(product: details.product ?? ProductDetails())
        case .trip: TripSection(trip: details.trip ?? TripDetails())
        case .idea: IdeaSection(item: item)
        }
    }

    // MARK: Actions

    /// The page is asking for the recipe, so there's nothing to do with it yet. Planning it is in the menu.
    private var needsRecipe: Bool { item.category == .recipe && details.recipe?.isEmpty != false }
    private var hasMain: Bool { item.category == .recipe ? details.recipe?.steps.isEmpty == false : hasMainAction }
    /// Large text leaves room for one button in the bar.
    private var plansInPage: Bool { typeSize.isAccessibilitySize && hasMain && !item.isLinkOnly }

    @ViewBuilder
    private func actionBar(_ proxy: ScrollViewProxy) -> some View {
        if !item.isLinkOnly, !needsRecipe, hasMain || canPlan {
            ActionBar {
                if hasMain, item.category == .recipe {
                    // Once it's been cooked, nothing here is waiting to be done.
                    Button(isCooking ? "Done Cooking" : item.isDone ? "Cook Again" : "Start Cooking") { cook(proxy) }
                        .buttonStyle(item.isDone && !isCooking ? .quiet : .main)
                        .accessibilityHint(isCooking ? "" : "Shows larger steps and keeps the screen on")
                        .accessibilityIdentifier("cook")
                } else if hasMain {
                    mainAction.buttonStyle(.main)
                }
                // Without a main action, it is one.
                if canPlan, !plansInPage { PlanButton(item: item, place: hasMain ? .besideMain : .main, isSilent: $planIsSilent) }
            }
        }
    }

    private var hasMainAction: Bool {
        item.category == .place || item.sourceURL != nil || (item.category == .trip && details.trip?.routeURL != nil)
    }

    @ViewBuilder
    private var mainAction: some View {
        switch item.category {
        case .place:
            let place = details.place ?? PlaceDetails()
            Button { place.openInMaps(named: item.title, openURL) } label: {
                ActionLabel("Directions", symbol: "location.fill")
            }
            .disabled(place.searchQuery == nil && place.latitude == nil)
        case .trip:
            if let url = details.trip?.routeURL { Button("Open Route") { openURL(url) } } else { openPost }
        case .product, .idea, .recipe:
            openPost
        }
    }

    @ViewBuilder
    private var openPost: some View {
        if let url = item.sourceURL { Button(openLabel) { openURL(url) } }
    }

    private var openLabel: String {
        if item.category == .product, item.platform == .web, let store = details.product?.store { return "View at \(store)" }
        return item.platform.openLabel
    }

    private func rename() {
        // As from a card: with the largest text the box is squeezed.
        if typeSize.isAccessibilitySize, item.needsName { return namingOnPage = true }
        draftTitle = item.needsName ? "" : item.nameToEdit()
        editingTitle = true
    }

    private func toggleDone() {
        withAnimation(reduceMotion ? Feel.calm : .snappy) { item.markDone(!item.isDone) }
        if item.isDone {
            askForReviewIfEarned()
            Task { _ = await Reminders.plan(item, for: nil) }
        }
    }

    private func plan(_ date: Date?) {
        Task { planIsSilent = await !Reminders.plan(item, for: date) }
    }

    private func cook(_ proxy: ScrollViewProxy) {
        withAnimation(.smooth) {
            isCooking.toggle()
            if isCooking { proxy.scrollTo(Self.steps, anchor: belowBar) }
        }
        if !isCooking, !item.isDone { finishedCooking = true }
    }

    /// Asks once someone has actually used a few things they saved. iOS decides whether to show it.
    private func askForReviewIfEarned() {
        guard !AppConfig.isUITesting,
              (try? context.fetchCount(FetchDescriptor<Item>(predicate: #Predicate { $0.isDone }))) == 3 else { return }
        requestReview()
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // One capsule for both.
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 0) {
                favorite
                more
            }
            .background { BarBacking(shape: Capsule(), look: barLook) }
        }
        .withoutGlass()
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { noteFocused = false }
        }
    }

    private var favorite: some View {
        Button { item.toggleFavorite() } label: {
            BarIcon(symbol: item.isFavorite ? "star.fill" : "star", look: barLook, hasBacking: false, isOn: item.isFavorite)
        }
        .accessibilityLabel(item.isFavorite ? "Unfavorite" : "Favorite")
        .sensoryFeedback(.impact(weight: .light), trigger: item.isFavorite)
    }

    private var more: some View {
        Menu {
            if let url = item.sourceURL {
                Button { openURL(url) } label: { Label(item.platform.openLabel, systemImage: "arrow.up.right.square") }
            }
            if item.category == .recipe, let recipe = details.recipe, !recipe.ingredients.isEmpty {
                ShareLink(item: recipe.shareText(title: item.title, scale: item.servingsScale)) { Label("Share List", systemImage: "square.and.arrow.up") }
                if !item.checkedIngredients.isEmpty {
                    Button {
                        withAnimation { item.checkedIngredients = [] }
                        item.modelContext?.storeNow()
                    } label: { Label("Clear Check Marks", systemImage: "circle") }
                }
            }
            if canPlan, item.isLinkOnly || needsRecipe {
                Menu {
                    PlanOptions(isPlanned: item.plannedFor != nil, onPickDate: { pickingTime = true }, onChoose: plan)
                } label: {
                    Label("Plan It", systemImage: "calendar")
                }
            }
            if item.isLinkOnly {
                Button(action: toggleDone) { Label(item.category.doneLabel, systemImage: item.isDone ? "checkmark.circle.fill" : "circle") }
            }
            Divider()
            Button(action: rename) {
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
            BarIcon(symbol: "ellipsis", look: barLook, hasBacking: false)
        }
        .accessibilityLabel("More")
    }

    // MARK: Note and caption

    private var noteSection: some View {
        PageSection("Note") {
            TextField("Why did you save it?", text: Binding(
                get: { item.note ?? "" },
                set: { item.note = $0.isEmpty ? nil : $0 }
            ), prompt: .hint("Why did you save it?"), axis: .vertical)
            .lineLimit(1...8)
            .focused($noteFocused)
            .fieldStyle(isFocused: noteFocused)
        }
    }

    private var captionSection: some View {
        DisclosureGroup {
            Text(item.rawText)
                .font(.callout)
                .foregroundStyle(Color.inkSecondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 14)
        } label: {
            Text("Original Caption").font(.body.weight(.semibold)).foregroundStyle(Color.ink).frame(minHeight: 52)
        }
        .tint(Color.inkSecondary)
        .overlay(alignment: .bottom) { Hairline() }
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
            PageSection("Missing something?") {
                Text(message ?? "Deep Read uses AI to take a closer look at this post, and fills in what it finds.")
                Button(action: readIfAllowed) {
                    ActionLabel(isReading ? "Reading…" : "Deep Read", symbol: "text.viewfinder", isBusy: isReading)
                }
                .buttonStyle(.quiet)
                .busy(isReading)
                .accessibilityIdentifier("deepRead")
                if let remaining = deepReader.remaining, !deepReader.isAutomatic {
                    Text("\(remaining) free this month").font(.footnote).foregroundStyle(Color.inkSecondary)
                }
            }
            .paywallSheet($paywall)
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
        guard !isReading else { return }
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
