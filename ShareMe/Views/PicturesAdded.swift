import SwiftData
import SwiftUI
import ShareMeKit

/// How far adding several pictures is, then what became of them, and a way to name the ones that came without a name.
struct PicturesAdded: View {
    @Environment(\.modelContext) private var context
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    let status: PictureImport.Status
    /// Where ticking them comes next.
    var isHaveWant = false
    /// Goes up when the person scrolls or opens something.
    var movedOn = 0
    /// Given the ones to name. Without it they aren't offered.
    var onName: ((Set<UUID>) -> Void)?
    /// Where the page doesn't take this away by itself. It floats then, so the buttons are small.
    var onClose: (() -> Void)?
    /// Goes to search. Only Home's line leads there.
    var onFind: (() -> Void)?
    /// Shows how to save from other apps.
    var onShare: (() -> Void)?
    /// How far someone new has come. Nil for everyone else.
    var intro: IntroStep?

    /// The line stays until they've been shown the way, or close it.
    private var isShowingTheWay: Bool { onFind != nil && (intro == .find || intro == .share) }

    var body: some View {
        if status.isRunning || !status.unreadYet.isEmpty {
            reading
        } else {
            receipt
        }
    }

    private var reading: some View {
        let read = status.added.count - status.unreadYet.count
        // With those still to be added.
        let all = status.added.count + status.total - status.outcome.count
        let canFind = onFind != nil && read > 0 && (status.pause != nil || read >= min(5, all))
        let text: String
        if let pause = status.pause {
            let added = status.outcome.isComplete ? "All added." : "\(status.added.count) added."
            text = status.isRunning ? pause.message : "\(added) \(pause.readingWaits)"
        } else if canFind {
            text = "Reading \(read + 1) of \(all). You can already search the first \(read)."
        } else {
            // No numbers about words until every picture has been read.
            text = status.isRunning ? status.progress : "Reading \(read + 1) of \(status.added.count)…"
        }
        return working(text, canFind: canFind)
    }

    private func working(_ text: String, canFind: Bool) -> some View {
        // With a way to search, the buttons go under the words, as on the receipt.
        let isTall = typeSize.isAccessibilitySize || canFind
        let layout = isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            HStack(spacing: 10) {
                if status.pause == nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "pause.fill").foregroundStyle(.secondary)
                }
                Text(text)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("picturesWorking")
            HStack(spacing: 24) {
                if canFind { findOne }
                // Reading hundreds takes minutes, and longer if it has to wait. Every picture is in by then.
                if !status.isRunning, let onClose {
                    Button("Close", action: onClose).frame(minHeight: 44).accessibilityIdentifier("closePictures")
                }
            }
            .fontWeight(.semibold)
            .foregroundStyle(Color.accentText)
        }
    }

    private var findOne: some View {
        Button("Find One") { onFind?() }.frame(minHeight: 44).accessibilityIdentifier("findOne")
    }

    private var receipt: some View {
        let added = addedSaves
        let wordless = added.filter(\.rawText.isEmpty)
        // Of the ones just fetched: this line is redrawn often, and a library can be large.
        let needName = Set(wordless.filter(\.needsName).map(\.id))
        // One thing at a time: naming waits until they've found one, if there's one to find by its words.
        let isFinding = onFind != nil && intro == .find && added.count > wordless.count
        let nameless = isFinding ? [] : needName
        let leaves = leavesByItself && nameless.isEmpty
        return VStack(alignment: .leading, spacing: onClose == nil ? 14 : 0) {
            said(status.outcome.receipt(withWords: added.count - wordless.count, without: wordless.count, toName: nameless.count))
            if onClose == nil {
                if let onName, !nameless.isEmpty {
                    Button { onName(nameless) } label: { OptionLabel(text: "Name Them", symbol: "pencil") }
                        .buttonStyle(.option)
                        .accessibilityIdentifier("nameThem")
                }
            } else {
                buttons(naming: nameless, isFinding: isFinding)
            }
        }
        // One that waits to be seen has been, once the person moves on with nothing left that it asks.
        .onChange(of: movedOn) {
            if status.staysUntilClosed, !isShowingTheWay, nameless.isEmpty, status.outcome.isComplete, !isVoiceOverOn { onClose?() }
        }
        .task(id: leaves) {
            guard leaves else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { onClose?() }
        }
    }

    /// Once there's nothing left to do about them. Not from under someone who needs longer to get to it.
    private var leavesByItself: Bool {
        onClose != nil && !isShowingTheWay && !status.staysUntilClosed && !isVoiceOverOn && !typeSize.isAccessibilitySize && status.outcome.isComplete
    }

    private func said(_ message: String) -> some View {
        let isGood = status.outcome.isComplete
        let ticks = isHaveWant && status.outcome.added == status.outcome.count
        return Label {
            Text(ticks ? "\(message.hasSuffix(".") ? message : message + ".") Tick the ones you have." : message)
        } icon: {
            Image(systemName: isGood ? "checkmark" : "exclamationmark.circle").fontWeight(.semibold).foregroundStyle(isGood ? Color.done : .accentText)
        }
        .padding(.top, onClose == nil ? 0 : 8)
        .accessibilityIdentifier("picturesAdded")
    }

    private func buttons(naming nameless: Set<UUID>, isFinding: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            if isFinding { findOne }
            if let onName, !nameless.isEmpty {
                Button("Name Them") { onName(nameless) }.frame(minHeight: 44).accessibilityIdentifier("nameThem")
            }
            // Someone who started with screenshots has not been told.
            if let onShare, intro == .share {
                Button("How to Share", action: onShare).frame(minHeight: 44).accessibilityIdentifier("howToShare")
            }
            Button("Close") { onClose?() }.frame(minHeight: 44).accessibilityIdentifier("closePictures")
        }
        .fontWeight(.semibold)
        .foregroundStyle(Color.accentText)
        // Their touch targets are taller than their words, and may reach into the space around them.
        .padding(.top, typeSize.isAccessibilitySize ? 0 : -10)
        .padding(.bottom, typeSize.isAccessibilitySize ? 0 : -6)
    }

    /// The saves these pictures became that are still there.
    private var addedSaves: [Item] {
        let ids = status.added, deleted = undoableDelete.pending?.id
        guard !ids.isEmpty else { return [] }
        return ((try? context.saves(FetchDescriptor<Item>(predicate: #Predicate { ids.contains($0.id) }))) ?? []).filter { $0.id != deleted }
    }
}
