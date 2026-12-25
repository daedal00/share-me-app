import SwiftUI
import ShareMeKit

/// First launch, one page: what it's for, and a way straight to adding screenshots.
struct OnboardingView: View {
    var onFinish: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(PictureImport.self) private var imports
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isAdding = false

    var body: some View {
        VStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                // The words first: the buttons stay below them, and not on them.
                ScrollView {
                    words
                    promise
                    ExampleCovers().frame(height: 300).padding(.horizontal, 16)
                }
                // Or what's scrolled up runs under the clock.
                .clipped()
            } else {
                // Gives way first on a small phone.
                ExampleCovers().frame(minHeight: 120, maxHeight: 366).padding(.horizontal, 16).layoutPriority(1)
                words
                Spacer(minLength: 0)
                promise
            }
            buttons
        }
        .background(Color.page)
        // Home opens with the first one in, or the empty page would flash by.
        .onChange(of: imports.status(of: nil)?.outcome.count ?? 0) { _, count in if isAdding, count > 0 { finish() } }
        .task { await Self.loadReader() }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 12) {
            NameText(text: "You saved it\nsomewhere.\nFind it here.", size: 52, line: 49, tracking: -1.2, spoken: "You saved it somewhere. Find it here.")
            Text("Screenshots, links, posts and notes.").foregroundStyle(Color.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .frame(maxWidth: Metrics.textWidth, alignment: .leading)
    }

    private var promise: some View {
        Text("\(AppInfo.name) never uploads your pictures.\nIt reads them on your iPhone.")
            .font(.footnote)
            .foregroundStyle(Color.inkSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 12)
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            ManyScreenshotsButton(onPick: add) { ActionLabel(isAdding ? "Adding…" : "Add Screenshots", isBusy: isAdding, spinner: .white) }
                .buttonStyle(.main)
                .busy(isAdding)
                .accessibilityIdentifier("onboardingAdd")
            Button("Not Now", action: finish)
                .buttonStyle(WordButtonStyle(color: .ink))
                .accessibilityIdentifier("skipOnboarding")
        }
        .padding(.horizontal, Metrics.margin)
        // With the largest text the words scroll right up to the button.
        .padding(.top, typeSize.isAccessibilitySize ? 12 : 0)
        .frame(maxWidth: Metrics.textWidth)
    }

    /// Goes on after this page has gone.
    private func add(_ sources: [() async -> Data?]) {
        isAdding = true
        AppConfig.introStep = .find
        let imports = imports, processor = processor, context = context
        Task {
            await imports.add(sources, to: nil, with: processor, in: context, isPaced: true) { await $0() }
            if let outcome = imports.status(of: nil)?.outcome { AccessibilityNotification.Announcement(outcome.message).post() }
        }
    }

    private func finish() {
        if AppConfig.introStep == nil { AppConfig.introStep = .start }
        AppConfig.onboardingDone = true
        onFinish()
    }

    /// The system loads its reader at the first picture, which can take half a minute. Better now than after theirs are chosen.
    private static func loadReader() async {
        await Task.detached(priority: .utility) {
            let space = CGColorSpaceCreateDeviceRGB(), info = CGImageAlphaInfo.noneSkipLast.rawValue
            guard let blank = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)?.makeImage() else { return }
            _ = await PictureReader.read(blank, limit: 60)
        }.value
    }
}

/// Covers as the library draws them, for things nobody owns a picture of.
private struct ExampleCovers: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    private struct Example {
        let glance: Glance
        let category: ItemCategory

        init(_ category: ItemCategory, _ title: String, _ details: ItemDetails, url: String? = nil, note: String? = nil) {
            glance = Glance(ParsedItem(category: category, title: title, platform: .web, sourceURL: url.flatMap(URL.init(string:)), details: details), note: note)
            self.category = category
        }
    }

    private static let nails = Example(.idea, "Chrome French tips", ItemDetails())
    private static let jacket = Example(.product, "Linen jacket", ItemDetails(product: ProductDetails(price: "$64", store: "Linen jacket")))
    private static let cafe = Example(.place, "Café", ItemDetails(place: PlaceDetails(city: "Brooklyn", kind: "Café", latitude: 40.7160, longitude: -73.9647)))
    private static let home = Example(.place, "Sunny one-bedroom", ItemDetails())
    /// A link someone wrote a note on. It isn't a food app.
    private static let seats = Example(.idea, "example.com", ItemDetails(), url: "https://example.com", note: "Row F, seats 12 and 13")
    private static let mapID = UUID(uuidString: "5A3E1B52-6C0F-4B7E-9D51-2F1C7A0E8D11")!

    var body: some View {
        GeometryReader { proxy in
            // Heights as drawn, with the gaps between them.
            let scale = (proxy.size.height - 24) / 432
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    cover(Self.nails, 0, height: 222 * scale, textScale: scale)
                    cover(Self.jacket, 2, height: 222 * scale, textScale: scale)
                }
                VStack(spacing: 12) {
                    cover(Self.cafe, 1, height: 170 * scale, textScale: scale)
                    cover(Self.home, 3, height: 130 * scale, textScale: scale * 0.85)
                    cover(Self.seats, 4, height: 132 * scale, textScale: scale * 0.95)
                }
            }
        }
        .frame(maxWidth: Metrics.textWidth)
        .accessibilityHidden(true)
        .onAppear { isShown = true }
    }

    private func cover(_ example: Example, _ order: Int, height: CGFloat, textScale: CGFloat) -> some View {
        WordCover(glance: example.glance, scale: textScale, id: Self.mapID, category: example.category)
            .frame(maxWidth: .infinity)
            .frame(height: max(height, 0))
            .clipShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown || reduceMotion ? 0 : 24)
            .animation(.spring(duration: 0.5).delay(reduceMotion ? 0 : Double(order) * 0.06), value: isShown)
    }
}

// MARK: - Shared with other setup screens

struct PageTitle: View {
    let title: String
    let detail: String

    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NameText(text: title, size: 46, line: 43)
            Text(detail).foregroundStyle(Color.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One thing to know, or one step of several.
struct TipRow: View {
    var number: Int?
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let number {
                Text("\(number)").font(.display(.title2)).foregroundStyle(Color.accentText).frame(minWidth: 32, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}
