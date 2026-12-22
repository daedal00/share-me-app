import SwiftData
import SwiftUI
import MapKit
import ShareMeKit

// MARK: - Recipe

struct RecipeSection: View {
    @Bindable var item: Item
    let isCooking: Bool
    /// Where the page scrolls to when cooking starts.
    let stepsID: String
    let onEdit: (RecipeStart) -> Void
    @Environment(\.modelContext) private var context
    @Environment(ProStore.self) private var store
    @Query private var groceries: [GroceryEntry]
    @State private var paywall: PaywallReason?

    private var recipe: RecipeDetails { item.digest.details.recipe ?? RecipeDetails() }
    private var ingredients: [String] { recipe.ingredients.map { IngredientLine($0).scaledWithNote(by: item.servingsScale) } }
    private var isOnList: Bool { groceries.contains { $0.recipeID == item.id } }
    private var servings: Fact? { recipe.servings.map { Facts.servings(IngredientLine($0).scaled(by: item.servingsScale)) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FactsRow(facts: facts)
            if recipe.isEmpty || (recipe.ingredients.isEmpty && Features.isOn(.editDetails)) { missing }
            if !recipe.ingredients.isEmpty { ingredientSection }
            if !recipe.steps.isEmpty {
                Color.clear.frame(height: 0).id(stepsID)
                PageSection("Steps") {
                    VStack(alignment: .leading, spacing: 0) {
                        if item.servingsScale != 1 {
                            Text("Any amounts in the steps are for 1×.").font(.footnote).foregroundStyle(Color.inkSecondary)
                        }
                        ForEach(Array(recipe.steps.enumerated()), id: \.offset) { StepRow(number: $0.offset + 1, text: $0.element, isLarge: isCooking) }
                    }
                }
            }
        }
        .sheet(item: $paywall) { PaywallView(reason: $0) }
    }

    private var facts: [Fact] {
        [recipe.totalTime.map(Facts.time), recipe.ingredients.isEmpty ? servings : nil, recipe.ingredients.isEmpty ? nil : Facts.count(recipe.ingredients.count, "ingredient", "ingredients")]
            .compactMap { $0 }
    }

    private var missing: some View {
        PageSection("Ingredients") {
            // When the link couldn't be read, the page already says so.
            if item.readProblem == nil { Text(item.status == .pending ? "Reading the recipe…" : "This post didn’t include the recipe. It may be in the video itself.") }
            if Features.isOn(.editDetails) { RecipeWays(onEdit: onEdit).padding(.top, 8) }
        }
    }

    private var ingredientSection: some View {
        PageSection("Ingredients", trailing: { stepper }) {
            VStack(spacing: 0) {
                ForEach(Array(recipe.ingredients.enumerated()), id: \.offset) { index, text in
                    IngredientRow(line: IngredientLine(text), scale: item.servingsScale, isChecked: item.checkedIngredients.contains(index)) { toggle(index) }
                }
                if Features.isOn(.groceries) {
                    Button(action: addToGroceries) {
                        OptionLabel(text: isOnList ? "On Your Grocery List" : "Add to Groceries", symbol: isOnList ? "checkmark" : "cart",
                                    color: isOnList ? .ink : .accentText, symbolColor: isOnList ? .done : nil, isBold: true, leadsOn: false)
                    }
                    .buttonStyle(.option)
                    .busy(isOnList)
                    .sensoryFeedback(.success, trigger: isOnList) { _, new in new }
                    .accessibilityIdentifier("addToGroceries")
                }
            }
        }
    }

    private static let amounts = [0.5, 1, 2, 3]

    private var stepper: some View {
        // An amount from an older version may be in between.
        let below = Self.amounts.last { $0 < item.servingsScale }
        let above = Self.amounts.first { $0 > item.servingsScale }
        return AmountStepper(text: servingsLabel, value: item.servingsScale, canDecrease: below != nil, canIncrease: above != nil) { step in
            if let new = step < 0 ? below : above { scale(to: new) }
        }
    }

    /// "Serves 2", "12 cookies", or how many times the recipe when it doesn't say.
    private var servingsLabel: String {
        guard let servings else { return item.servingsScale == 0.5 ? "½×" : "\(item.servingsScale.formatted())×" }
        return servings.label.hasPrefix("serving") ? "Serves \(servings.value)" : servings.spoken
    }

    private func scale(to new: Double) {
        if new == 1 || store.unlocksEverything { withAnimation(.snappy) { item.servingsScale = new } } else { paywall = .scaling }
    }

    /// One recipe at a time is free; combining several is Pro.
    private func addToGroceries() {
        guard !isOnList else { return }
        let hasOtherRecipe = groceries.contains { $0.recipeID != nil && $0.recipeID != item.id }
        guard store.unlocksEverything || !hasOtherRecipe else {
            paywall = .groceries
            return
        }
        let now = Date.now
        for (index, line) in ingredients.enumerated() {
            context.insert(GroceryEntry(text: line, recipe: item, createdAt: now.addingTimeInterval(Double(index) / 1000)))
        }
    }

    private func toggle(_ index: Int) {
        if let position = item.checkedIngredients.firstIndex(of: index) {
            item.checkedIngredients.remove(at: position)
        } else {
            item.checkedIngredients.append(index)
        }
    }
}

private struct IngredientRow: View {
    let line: IngredientLine
    let scale: Double
    let isChecked: Bool
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                columns
                    .strikethrough(isChecked)
                    .animation(Feel.calm, value: isChecked)
                    .foregroundStyle(isChecked ? Color.inkSecondary : Color.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                CheckCircle(isOn: isChecked)
            }
        }
        .buttonStyle(RowButtonStyle())
        .sensoryFeedback(.selection, trigger: isChecked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([line.scaled(by: scale), line.scalingNote(for: scale)].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(isChecked ? [.isButton, .isSelected] : .isButton)
    }

    private var columns: some View {
        let text = line.columns(scaledBy: scale)
        // The amount gets a line of its own once the text is too large for two columns.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            if text.amount != nil || !typeSize.isAccessibilitySize {
                Text(text.amount ?? "")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(width: typeSize.isAccessibilitySize ? nil : 82, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(text.name)
                if let note = line.scalingNote(for: scale) {
                    Text(note).font(.footnote).foregroundStyle(Color.inkSecondary).strikethrough(false)
                }
            }
        }
    }
}

private struct StepRow: View {
    let number: Int
    let text: String
    let isLarge: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("\(number)")
                .font(.name(38 * min(scale, 1.3)))
                .foregroundStyle(Color.accentText)
                .frame(minWidth: 44, alignment: .leading)
            Text(text)
                .font(isLarge ? .title2 : .title3)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

extension RecipeDetails {
    /// The ingredient list as plain text, for sending to someone.
    func shareText(title: String, scale: Double) -> String {
        let lines = ingredients.map { "• " + IngredientLine($0).scaledWithNote(by: scale) }
        return "\(title)\n\n" + lines.joined(separator: "\n")
    }
}

// MARK: - Place

struct PlaceSection: View {
    let item: Item
    let onToggleDone: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var resolving = false
    @State private var copied = false

    private var place: PlaceDetails { item.digest.details.place ?? PlaceDetails() }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let coordinate = place.coordinate {
                map(coordinate).padding(.horizontal, -Metrics.margin)
            } else if resolving {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finding it on the map…").foregroundStyle(Color.inkSecondary)
                }
                .padding(.vertical, 20)
            }
            if let address = (place.address ?? place.city)?.nonEmpty { addressRow(address) }
            DoneRow(item: item, onToggle: onToggleDone).padding(.top, -1)
            if let summary = item.summary?.nonEmpty {
                PageSection("From the post") { Text("“\(summary)”").textSelection(.enabled) }
            }
        }
        .task(id: item.id) {
            guard place.coordinate == nil, place.searchQuery != nil else { return }
            resolving = true
            await InboxProcessor.resolveCoordinates(for: item)
            resolving = false
        }
    }

    private func map(_ coordinate: CLLocationCoordinate2D) -> some View {
        Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800)), interactionModes: []) {
            Annotation(place.name ?? item.title, coordinate: coordinate) { MapPin(category: .place) }.annotationTitles(.hidden)
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .frame(height: 196)
        .onTapGesture { place.openInMaps(named: item.title, openURL) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of \(place.name ?? item.title)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { place.openInMaps(named: item.title, openURL) }
    }

    private func addressRow(_ address: String) -> some View {
        // "69 Grand St, Brooklyn" on two lines.
        let parts = address.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(parts.first ?? address).fontWeight(.semibold)
                if parts.count > 1 { Text(parts[1]).font(.subheadline).foregroundStyle(Color.inkSecondary) }
            }
            .textSelection(.enabled)
            Spacer(minLength: 0)
            if place.address != nil {
                Button { copy(address) } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(copied ? Color.done : Color.accentText)
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(.rect)
                }
                .buttonStyle(FadeStyle())
                .sensoryFeedback(.success, trigger: copied) { _, new in new }
                .accessibilityLabel(copied ? "Copied" : "Copy Address")
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func copy(_ address: String) {
        UIPasteboard.general.string = address
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation { copied = false }
        }
    }
}

extension PlaceDetails {
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    @MainActor
    func openInMaps(named title: String, _ openURL: OpenURLAction) {
        if let coordinate {
            let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
            mapItem.name = name ?? title
            mapItem.openInMaps(launchOptions: nil)
        } else if let query = searchQuery?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://maps.apple.com/?q=\(query)") {
            openURL(url)
        }
    }
}

// MARK: - Product

struct ProductSection: View {
    let product: ProductDetails

    var body: some View {
        if product.price == nil {
            Text("No price in the post.").foregroundStyle(Color.inkSecondary).padding(.top, 22)
        }
        FactsRow(facts: facts)
    }

    private var facts: [Fact] {
        let brand = product.brand == product.store ? nil : product.brand
        return [fact("price", product.price), fact("store", product.store), fact("brand", brand)].compactMap { $0 }
    }

    private func fact(_ label: String, _ value: String?) -> Fact? {
        guard let value = value?.nonEmpty else { return nil }
        return Fact(value: value, label: label, spoken: "\(label.capitalized): \(value)")
    }
}

// MARK: - Trip

struct TripSection: View {
    let trip: TripDetails

    var body: some View {
        FactsRow(facts: facts)
        PageSection("Route") {
            if trip.stops.isEmpty {
                Text("No stops listed in the caption.").foregroundStyle(Color.inkSecondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(trip.stops.enumerated()), id: \.offset) { stop(at: $0.offset, $0.element) }
                }
            }
        }
    }

    private var facts: [Fact] {
        [trip.durationDays.map { Facts.count($0, "day", "days") }, trip.stops.isEmpty ? nil : Facts.count(trip.stops.count, "stop", "stops")].compactMap { $0 }
    }

    private func stop(at index: Int, _ text: String) -> some View {
        let isLast = index == trip.stops.count - 1
        return HStack(alignment: .top, spacing: 16) {
            RouteDot(isEnd: index == 0 || isLast, ink: .ink, hole: .page).padding(.top, 5)
            Text(text)
                .fontWeight(index == 0 || isLast ? .semibold : .regular)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, isLast ? 0 : 22)
        }
        .background(alignment: .topLeading) {
            // Behind the dots, from this one to the next.
            if !isLast { Color.controlRing.frame(width: 2).padding(.leading, 5).padding(.top, 12) }
        }
    }
}

extension TripDetails {
    /// Apple Maps understands a start and an end. The stops in between are listed on the page.
    var routeURL: URL? {
        let places = stops.map(TripStop.name).filter { !$0.isEmpty }
        guard places.count >= 2,
              let start = places.first?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let end = places.last?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "https://maps.apple.com/?saddr=\(start)&daddr=\(end)&dirflg=d")
    }
}

// MARK: - Idea

struct IdeaSection: View {
    let item: Item

    var body: some View {
        // With the caption there, it says the same thing in full.
        if let text = item.rawText.nonEmpty == nil ? item.summary?.nonEmpty : nil {
            Text(text).textSelection(.enabled).padding(.top, 22)
        }
    }
}
