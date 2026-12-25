import SwiftUI
import WidgetKit

/// The Home Screen widget's face: the chosen collection's pictures and name. It draws what it's given and reads
/// nothing. Compiled into the app too, so tests can draw it.
struct CollectionTile: View {
    let state: WidgetShelf.State
    let appName: String
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Group {
            switch state {
            case .empty: hint
            case .collection where redaction.contains(.privacy): plain
            case .collection(let name, let pictures): collection(name, pictures.compactMap(UIImage.init(data:)))
            case .plain: plain
            }
        }
        .foregroundStyle(Color.ink)
        // The tile is small, and can't be scrolled.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "square.stack").font(.title2).foregroundStyle(Color.accentText).widgetAccentable()
            Spacer(minLength: 0)
            Text("Choose a collection").font(.display(.title3))
            // A plain string: see `SearchWidget`.
            Text("In " + appName + ", open one, then Show on Home Screen.").font(.caption).foregroundStyle(Color.inkSecondary)
        }
        // Any larger and the words that say what to do are cut off.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The app's own face, for when there's nothing that can be shown.
    @ViewBuilder
    private var plain: some View {
        // Tinted, the drawing would be one flat shape.
        if renderingMode == .fullColor {
            OlmiSeal(pose: .looking, width: 96)
        } else {
            Image(systemName: "square.stack").font(.largeTitle).widgetAccentable()
        }
    }

    private func collection(_ name: String, _ pictures: [UIImage]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !pictures.isEmpty {
                mosaic(pictures).clipShape(.rect(cornerRadius: 12, style: .continuous))
            }
            Text(name)
                .font(.display(pictures.isEmpty ? .title : .headline))
                .lineLimit(pictures.isEmpty ? 4 : 1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, maxHeight: pictures.isEmpty ? .infinity : nil, alignment: .bottomLeading)
        }
        .privacySensitive()
    }

    /// One fills it, two stand side by side, a third has one side to itself, four make a square.
    private func mosaic(_ pictures: [UIImage]) -> some View {
        HStack(spacing: 2) {
            if pictures.count == 4 {
                column([pictures[0], pictures[2]])
                column([pictures[1], pictures[3]])
            } else {
                cell(pictures[0])
                if pictures.count > 1 { column(Array(pictures.dropFirst())) }
            }
        }
    }

    private func column(_ pictures: [UIImage]) -> some View {
        VStack(spacing: 2) {
            ForEach(pictures.indices, id: \.self) { cell(pictures[$0]) }
        }
    }

    private func cell(_ picture: UIImage) -> some View {
        // From the top: nail tips and faces are there.
        Color.clear.overlay(alignment: .top) { fill(picture) }.clipped()
    }

    @ViewBuilder
    private func fill(_ picture: UIImage) -> some View {
        // A tinted Home Screen would make a solid block of it.
        if #available(iOS 18.0, *) {
            Image(uiImage: picture).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
        } else {
            Image(uiImage: picture).resizable().scaledToFill()
        }
    }
}
