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

    var body: some View {
        if status.isRunning {
            working(status.pause?.message ?? status.progress)
        } else if !status.unreadYet.isEmpty {
            // No numbers about words until every picture has been read.
            let reading = "Reading \(status.added.count - status.unreadYet.count + 1) of \(status.added.count)…"
            let added = status.outcome.isComplete ? "All added." : "\(status.added.count) added."
            working(status.pause.map { "\(added) \($0.readingWaits)" } ?? reading)
        } else {
            receipt
        }
    }

    @ViewBuilder
    private func working(_ text: String) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 24))
        layout {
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
            // Reading hundreds takes minutes, and longer if it has to wait. Every picture is in by then.
            if !status.isRunning, let onClose {
                Button("Close", action: onClose)
                    .frame(minHeight: 44)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentText)
                    .accessibilityIdentifier("closePictures")
            }
        }
    }

    private var receipt: some View {
        let added = addedSaves
        let wordless = added.filter(\.rawText.isEmpty)
        // Of the ones just fetched: this line is redrawn often, and a library can be large.
        let nameless = Set(wordless.filter(\.needsName).map(\.id))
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
                buttons(naming: nameless)
            }
        }
        // One that waits to be seen has been, once the person moves on with nothing left that it asks.
        .onChange(of: movedOn) {
            if status.staysUntilClosed, nameless.isEmpty, status.outcome.isComplete, !isVoiceOverOn { onClose?() }
        }
        .task(id: leaves) {
            guard leaves else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { onClose?() }
        }
    }

    /// Once there's nothing left to do about them. Not from under someone who needs longer to get to it.
    private var leavesByItself: Bool {
        onClose != nil && !status.staysUntilClosed && !isVoiceOverOn && !typeSize.isAccessibilitySize && status.outcome.isComplete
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

    private func buttons(naming nameless: Set<UUID>) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            if let onName, !nameless.isEmpty {
                Button("Name Them") { onName(nameless) }.frame(minHeight: 44).accessibilityIdentifier("nameThem")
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
