import MapKit
import SwiftUI
import ShareMeKit

/// A save on a collection's map. It has a number once we know where it is.
struct Stop: Identifiable {
    let item: Item
    let number: Int?
    let isDone: Bool

    var id: UUID { item.id }

    @MainActor
    var place: PlaceDetails? { item.digest.details.place }

    @MainActor
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude = place?.latitude, let longitude = place?.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    @MainActor
    var name: String { place?.name?.nonEmpty ?? item.title }

    /// Those without a place come last, in the order they were saved.
    @MainActor
    static func all(in saves: [Item], of collection: ItemCollection) -> [Stop] {
        func isPlaced(_ item: Item) -> Bool { item.digest.details.place?.latitude != nil && item.digest.details.place?.longitude != nil }
        let placed = saves.filter(isPlaced).enumerated().map { Stop(item: $0.element, number: $0.offset + 1, isDone: $0.element.isDone(in: collection)) }
        return placed + saves.filter { !isPlaced($0) }.map { Stop(item: $0, number: nil, isDone: $0.isDone(in: collection)) }
    }
}

/// A stop as a map draws it, wherever it was saved.
struct PlacedStop: Identifiable {
    let id: UUID
    let name: String
    let number: Int
    let coordinate: CLLocationCoordinate2D
    let isDone: Bool
}

extension Stop {
    @MainActor
    var placed: PlacedStop? {
        guard let number, let coordinate else { return nil }
        return PlacedStop(id: id, name: name, number: number, coordinate: coordinate, isDone: isDone)
    }
}

private struct StopPin: View {
    let number: Int
    let isDone: Bool

    var body: some View {
        Group {
            if isDone { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) } else { Text("\(number)").font(.system(size: 15, weight: .bold)) }
        }
        .foregroundStyle(.white)
        .frame(width: 30, height: 30)
        .background(isDone ? Color(hex: 0x1F7A43) : .brand, in: .circle)
        .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
    }
}

/// Every stop that has a place, joined in order. The line is dotted because it isn't the road.
private struct StopsOnMap: View {
    let stops: [PlacedStop]
    let isLive: Bool

    var body: some View {
        let area = MapArea.around(stops.map { ($0.coordinate.latitude, $0.coordinate.longitude) })
        Map(initialPosition: .region(Self.region(area)), interactionModes: isLive ? .all : []) {
            if stops.count > 1 {
                MapPolyline(coordinates: stops.map(\.coordinate))
                    .stroke(Color.brand, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [0.5, 9]))
            }
            ForEach(stops) { stop in
                Annotation(stop.name, coordinate: stop.coordinate) { StopPin(number: stop.number, isDone: stop.isDone) }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        // The map only looks at where to start once, so it starts again when there's another stop.
        .id(stops.map(\.id))
    }

    private static func region(_ area: MapArea) -> MKCoordinateRegion {
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: area.latitude, longitude: area.longitude),
                           span: MKCoordinateSpan(latitudeDelta: area.latitudeSpan, longitudeDelta: area.longitudeSpan))
    }
}

/// The top of a collection of places. It doesn't move, so it can't catch a finger that wants to scroll the page.
struct StopsMap: View {
    let stops: [PlacedStop]
    let topInset: CGFloat
    let onOpen: () -> Void

    var body: some View {
        StopsOnMap(stops: stops, isLive: false)
            .safeAreaPadding(.top, topInset)
            .safeAreaPadding(.bottom, 30)
            .frame(height: 270 + topInset)
            .contentShape(.rect)
            .onTapGesture(perform: onOpen)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Map of \(stops.count) stops")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, onOpen)
            .accessibilityIdentifier("stopsMap")
    }
}

/// The same map, to move around in.
struct StopsMapSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let stops: [PlacedStop]

    var body: some View {
        NavigationStack {
            StopsOnMap(stops: stops, isLive: true)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

/// The order they'd be visited in, with the handles people know from other lists.
struct StopOrderSheet: View {
    @Environment(\.dismiss) private var dismiss
    let collection: ItemCollection
    @State private var stops: [Stop]

    init(collection: ItemCollection) {
        self.collection = collection
        _stops = State(initialValue: Stop.all(in: collection.saves(), of: collection).filter { $0.number != nil })
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(stops) { stop in Text(stop.name).font(.headline).foregroundStyle(Color.ink) }
                    .onMove { stops.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Order of Stops")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        withAnimation(.snappy) { collection.stopOrder = stops.map(\.id.uuidString) }
                        dismiss()
                    }
                }
            }
        }
    }
}

struct StopRows: View {
    let collection: ItemCollection
    let stops: [Stop]
    let onPlace: (Item) -> Void
    @State private var naming: Item?

    var body: some View {
        let next = stops.first { $0.number != nil && !$0.isDone }?.id
        VStack(spacing: 0) {
            ForEach(stops) { stop in
                Group {
                    if stop.number == nil {
                        Button { onPlace(stop.item) } label: { row(stop, isNext: false) }.accessibilityIdentifier("addPlace")
                    } else {
                        NavigationLink(value: Route.item(stop.item)) { row(stop, isNext: stop.id == next) }
                    }
                }
                .buttonStyle(RowButtonStyle(minHeight: 76))
                .contextMenu { CollectionItemMenu(item: stop.item, collection: collection) { naming = stop.item } }
            }
        }
        .naming($naming)
    }

    private func row(_ stop: Stop, isNext: Bool) -> some View {
        HStack(spacing: 14) {
            marker(stop)
            VStack(alignment: .leading, spacing: 1) {
                Text(stop.number == nil && stop.item.isUnnamed ? "Where is this one?" : stop.name).font(.headline).foregroundStyle(Color.ink).lineLimit(2)
                Text(detail(stop, isNext: isNext)).font(.subheadline).foregroundStyle(stop.number == nil ? Color.accentText : .inkSecondary).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            FilledCoverThumb(item: stop.item)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func marker(_ stop: Stop) -> some View {
        if stop.isDone {
            CheckCircle(isOn: true, size: 28, color: .done)
        } else if let number = stop.number {
            Text("\(number)").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.page).frame(width: 28, height: 28).background(Color.ink, in: .circle)
        } else {
            Text("?").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.ink).frame(width: 28, height: 28)
                .overlay { Circle().strokeBorder(Color.controlRing, lineWidth: 1.75) }
                .accessibilityHidden(true)
        }
    }

    private func detail(_ stop: Stop, isNext: Bool) -> String {
        if stop.number == nil { return "Add the place" }
        if stop.isDone { return collection.style.doneWord.label }
        let about = stop.item.note?.nonEmpty ?? stop.place?.city?.nonEmpty ?? stop.item.digest.subtitle
        return isNext ? "Next, \(about)" : about
    }
}

/// Asks where a picture was taken, or which place a post is about.
struct PlacePrompt: View {
    @Environment(\.dismiss) private var dismiss
    let item: Item
    @State private var name: String
    @State private var isLooking = false
    @State private var problem: String?
    @State private var search: Task<Void, Never>?
    @FocusState private var focused: Bool

    init(item: Item) {
        self.item = item
        _name = State(initialValue: item.digest.details.place?.searchQuery ?? (item.isUnnamed ? "" : item.title))
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    FilledCover(item: item)
                        .frame(height: 180)
                        .frame(maxWidth: .infinity)
                        .clipShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
                        .accessibilityHidden(true)
                    TextField("A place and its town", text: $name, prompt: .hint("A place and its town"))
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit(find)
                        .accessibilityIdentifier("placeField")
                        .fieldStyle(isFocused: focused, problem: problem)
                    Button(action: find) { ActionLabel("Put It on the Map", isBusy: isLooking, spinner: .white) }
                        .buttonStyle(.main)
                        .disabled(trimmed.isEmpty)
                        .busy(isLooking)
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .navigationTitle("Where Is This One?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onAppear { focused = true }
        .onDisappear { search?.cancel() }
        .onChange(of: name) { problem = nil }
    }

    private func find() {
        guard !trimmed.isEmpty, !isLooking else { return }
        let name = trimmed
        isLooking = true
        search = Task {
            let found = await InboxProcessor.located(PlaceDetails(name: name, kind: item.details.place?.kind))
            isLooking = false
            // Closed in the meantime, so nothing should change.
            guard !Task.isCancelled, !item.isDeleted, item.modelContext != nil else { return }
            guard let found else {
                problem = "Couldn’t find that. Check the name and your connection, or add its town."
                return
            }
            var details = item.details
            details.place = found
            item.details = details
            item.mix(in: nil)
            // A picture is filed as nothing in particular until someone says where it is.
            if item.category == .idea {
                item.category = .place
                item.categoryIsChosen = true
            }
            if item.isUnnamed { item.rename(to: name) }
            dismiss()
        }
    }
}
