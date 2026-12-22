import SwiftData
import SwiftUI
import MapKit
import PhotosUI
import ShareMeKit

// MARK: - Recipe

struct RecipeSection: View {
    @Bindable var item: Item
    let onEdit: (RecipeStart) -> Void
    @Environment(\.modelContext) private var context
    @Environment(ProStore.self) private var store
    @Query private var groceries: [GroceryEntry]
    @State private var cookMode = false
    @State private var paywall: PaywallReason?
    @State private var screenshots: [PhotosPickerItem] = []

    private var recipe: RecipeDetails { item.details.recipe ?? RecipeDetails() }
    private var ingredients: [String] { recipe.ingredients.map { IngredientLine($0).scaled(by: item.servingsScale) } }
    private var isOnList: Bool { groceries.contains { $0.recipeID == item.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let chips = [("person.2", recipe.servings.map { IngredientLine($0).scaled(by: item.servingsScale) }), ("clock", recipe.totalTime)].compactMap { pair in pair.1.map { (pair.0, $0) } }
            if !chips.isEmpty {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.1) { MetaChip(symbol: $0.0, text: $0.1) }
                }
            }

            if recipe.isEmpty || (recipe.ingredients.isEmpty && Features.isOn(.editDetails)) {
                SectionCard(title: "Ingredients") {
                    Text(item.status == .pending
                         ? "Reading the recipe…"
                         : "No ingredient list in the caption. The recipe may be in the video itself.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if Features.isOn(.editDetails) { waysToAdd }
                }
            }

            if !recipe.ingredients.isEmpty {
                SectionCard(title: "Ingredients", trailing: "\(item.checkedIngredients.count) of \(recipe.ingredients.count)") {
                    Picker("Amount", selection: scale) {
                        Text("½×").tag(0.5)
                        Text("1×").tag(1.0)
                        Text("2×").tag(2.0)
                        Text("3×").tag(3.0)
                    }
                    .pickerStyle(.segmented)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(ingredients.enumerated()), id: \.offset) { index, ingredient in
                            IngredientRow(text: ingredient, isChecked: item.checkedIngredients.contains(index)) {
                                toggle(index)
                            }
                            if index < recipe.ingredients.count - 1 { Divider().padding(.leading, 34) }
                        }
                    }
                    if Features.isOn(.groceries) {
                    Button(action: addToGroceries) {
                        Label(isOnList ? "On Your Grocery List" : "Add to Groceries", systemImage: isOnList ? "checkmark" : "cart.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isOnList)
                    .sensoryFeedback(.success, trigger: isOnList) { _, new in new }
                    .accessibilityIdentifier("addToGroceries")
                    }
                    HStack {
                        ShareLink(item: ingredientList) {
                            Label("Share List", systemImage: "square.and.arrow.up")
                        }
                        Spacer()
                        if !item.checkedIngredients.isEmpty {
                            Button("Clear") { withAnimation { item.checkedIngredients = [] } }
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.top, 4)
                }
            }

            if !recipe.steps.isEmpty {
                SectionCard(title: "Steps") {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(item.category.tint)
                                    .frame(width: 22, alignment: .leading)
                                Text(step)
                                    .font(cookMode ? .title3 : .body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Toggle(isOn: $cookMode.animation(.snappy)) {
                        Label("Cook Mode", systemImage: "frying.pan")
                    }
                    .tint(Color.brand)
                    .padding(.top, 4)
                    Text("Keeps the screen on and makes steps larger.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: cookMode) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(item: $paywall) { PaywallView(reason: $0) }
    }

    private var waysToAdd: some View {
        VStack(spacing: 10) {
            Button { onEdit(.pasting) } label: {
                Label("Paste Recipe", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("pasteRecipe")
            PhotosPicker(selection: $screenshots, maxSelectionCount: RecipeEditor.maximumScreenshots, selectionBehavior: .ordered, matching: .images) {
                Label("Choose a Screenshot", systemImage: "camera.viewfinder").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("chooseRecipeScreenshot")
            Button { onEdit(.typing) } label: {
                Label("Type It In", systemImage: "keyboard").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("typeRecipe")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .onChange(of: screenshots) { _, picked in
            guard !picked.isEmpty else { return }
            screenshots = []
            onEdit(.screenshots(picked))
        }
    }

    private var scale: Binding<Double> {
        Binding {
            item.servingsScale
        } set: { new in
            if new == 1 || store.unlocksEverything { withAnimation(.snappy) { item.servingsScale = new } } else { paywall = .scaling }
        }
    }

    /// One recipe at a time is free; combining several is Pro.
    private func addToGroceries() {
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

    private var ingredientList: String {
        "\(item.title)\n\n" + ingredients.map { "• \($0)" }.joined(separator: "\n")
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
    let text: String
    let isChecked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChecked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                Text(text)
                    .strikethrough(isChecked, color: .secondary)
                    .foregroundStyle(isChecked ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .tint(Color.brand)
        .sensoryFeedback(.selection, trigger: isChecked)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

// MARK: - Place

struct PlaceSection: View {
    @Bindable var item: Item
    @Environment(\.openURL) private var openURL
    @State private var resolving = false

    private var place: PlaceDetails { item.details.place ?? PlaceDetails() }

    private var coordinate: CLLocationCoordinate2D? {
        guard let lat = place.latitude, let lon = place.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var body: some View {
        SectionCard {
            if let coordinate {
                Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800)),
                    interactionModes: []) {
                    Marker(place.name ?? item.title, systemImage: "fork.knife", coordinate: coordinate)
                        .tint(Color.brand)
                }
                .frame(height: 180)
                .clipShape(.rect(cornerRadius: Metrics.innerRadius, style: .continuous))
                .onTapGesture { openInMaps() }
                .accessibilityLabel("Map of \(place.name ?? item.title)")
            } else if resolving {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finding on the map…").font(.callout).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(place.name ?? item.title).font(.headline)
                if let address = place.address ?? place.city {
                    Text(address).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let kind = place.kind {
                    Text(kind).font(.subheadline).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button(action: openInMaps) {
                    Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.brand)
                .disabled(place.searchQuery == nil && coordinate == nil)

                if let address = place.address {
                    Button {
                        UIPasteboard.general.string = address
                    } label: {
                        Label("Copy Address", systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Copy Address")
                }
            }
            .controlSize(.large)
        }
        .task(id: item.id) {
            guard coordinate == nil, place.searchQuery != nil else { return }
            resolving = true
            await InboxProcessor.resolveCoordinates(for: item)
            resolving = false
        }
    }

    private func openInMaps() {
        if let coordinate {
            let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
            mapItem.name = place.name ?? item.title
            mapItem.openInMaps(launchOptions: nil)
        } else if let query = place.searchQuery?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://maps.apple.com/?q=\(query)") {
            openURL(url)
        }
    }
}

// MARK: - Product

struct ProductSection: View {
    @Bindable var item: Item

    private var product: ProductDetails { item.details.product ?? ProductDetails() }

    var body: some View {
        SectionCard {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(product.price ?? "No price yet")
                        .font(product.price == nil ? .headline : .largeTitle.weight(.bold))
                        .foregroundStyle(product.price == nil ? .secondary : .primary)
                        .monospacedDigit()
                    let seller = [product.brand, product.store].compactMap { $0 }.joined(separator: " · ")
                    if !seller.isEmpty {
                        Text(seller).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
    }
}

// MARK: - Trip

struct TripSection: View {
    @Bindable var item: Item
    @Environment(\.openURL) private var openURL

    private var trip: TripDetails { item.details.trip ?? TripDetails() }

    var body: some View {
        SectionCard(title: "Route", trailing: trip.durationDays.map { $0 == 1 ? "1 day" : "\($0) days" }) {
            if trip.stops.isEmpty {
                Text("No stops listed in the caption.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(trip.stops.enumerated()), id: \.offset) { index, stop in
                        HStack(alignment: .top, spacing: 14) {
                            VStack(spacing: 0) {
                                Circle()
                                    .fill(index == 0 || index == trip.stops.count - 1 ? item.category.tint : Color(.systemFill))
                                    .overlay(Circle().stroke(item.category.tint, lineWidth: 2))
                                    .frame(width: 12, height: 12)
                                    .padding(.top, 4)
                                if index < trip.stops.count - 1 {
                                    Rectangle()
                                        .fill(item.category.tint.opacity(0.35))
                                        .frame(width: 2)
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            Text(stop)
                                .font(.body)
                                .padding(.bottom, index < trip.stops.count - 1 ? 18 : 0)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if let url = routeURL {
                    Button { openURL(url) } label: {
                        Label("Open Route in Maps", systemImage: "map")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.brand)
                    .controlSize(.large)
                    .padding(.top, 4)
                }
            }
        }
    }

    /// Apple Maps understands a start and an end; intermediate stops are listed above.
    private var routeURL: URL? {
        let places = trip.stops.map { stop in
            stop.replacingOccurrences(of: #"^Day \d+:?\s*"#, with: "", options: .regularExpression)
        }.filter { !$0.isEmpty }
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
        if let summary = item.summary, item.rawText.isEmpty {
            SectionCard {
                Text(summary).font(.body)
            }
        }
    }
}
