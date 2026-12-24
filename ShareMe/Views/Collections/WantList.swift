import SwiftUI
import UniformTypeIdentifiers
import ShareMeKit

/// What's still to find, as one picture to send. Photos often have no name, and a friend can't look for "Photo 2".
/// It's only drawn once someone has chosen where to send it.
struct WantList: Transferable, Sendable {
    struct Want: Identifiable, Sendable {
        let id: UUID
        let picture: URL?
        /// Nil if nobody has named it.
        let name: String?
        let detail: String?
    }

    let name: String
    let wants: [Want]

    @MainActor
    init(_ collection: ItemCollection, saves: [Item]) {
        name = collection.name
        wants = saves.filter { !$0.isDone }.map { Want(id: $0.id, picture: $0.imageURL, name: $0.isUnnamed ? nil : $0.title, detail: $0.note) }
    }

    /// Goes along with the picture where there's room for words.
    var text: String {
        let named = wants.compactMap { want in want.name.map { (name: $0, detail: want.detail) } }
        return CollectionText.wantList(name: name, wanted: named, unnamed: wants.count - named.count)
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { (list: WantList) in try await list.drawn() }
            .suggestedFileName("Want list.jpg")
    }

    /// More would be too small to see, and too large to hold.
    private static let most = 30

    @MainActor
    func drawn() async throws -> Data {
        let shown = Array(wants.prefix(Self.most))
        var pictures: [UUID: UIImage] = [:]
        for want in shown { pictures[want.id] = await ImageStore.shared.picture(for: want.id, from: want.picture)?.image }
        let renderer = ImageRenderer(content: WantListPicture(name: name, wants: shown, more: wants.count - shown.count, pictures: pictures))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let data = renderer.uiImage?.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

/// Always light and always the same size, whatever the phone it's drawn on. Only plain SwiftUI can be drawn like this:
/// no `NameText`, and nothing lazy.
private struct WantListPicture: View {
    let name: String
    let wants: [WantList.Want]
    let more: Int
    let pictures: [UUID: UIImage]

    private static let columns = 3

    var body: some View {
        let paper = CollectionView.haveWant.paper
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.name(38)).lineLimit(3)
                Text("Still looking for \(wants.count + more)").font(.system(size: 16, weight: .medium))
            }
            .foregroundStyle(Color(hex: paper.ink))
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: paper.color))
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(stride(from: 0, to: wants.count, by: Self.columns)), id: \.self) { start in
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(0..<Self.columns, id: \.self) { column in
                            if start + column < wants.count { card(wants[start + column]) } else { Color.clear.frame(width: 108, height: 1) }
                        }
                    }
                }
                if more > 0 { Text("And \(more) more").font(.system(size: 16, weight: .semibold)) }
            }
            .padding(20)
        }
        .frame(width: 388)
        .foregroundStyle(.black)
        .background(.white)
        .environment(\.colorScheme, .light)
    }

    private func card(_ want: WantList.Want) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let picture = pictures[want.id] {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else {
                    Color(hex: 0xEFEFF1).overlay { Text(want.name ?? "").font(.system(size: 15, weight: .semibold)).padding(8) }
                }
            }
            .frame(width: 108, height: 150)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            if let name = want.name { Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(2) }
            if let detail = want.detail?.nonEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Color(hex: 0x5C5C63)).lineLimit(2) }
        }
        .frame(width: 108, alignment: .topLeading)
    }
}
