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
    /// Given the ones to name. Without it they aren't offered.
    var onName: ((Set<UUID>) -> Void)?
    /// Where the page doesn't take this away by itself. It floats then, so the buttons are small.
    var onClose: (() -> Void)?

    var body: some View {
        if status.isRunning {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(status.pause?.message ?? status.progress)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
        } else {
            let leaves = leavesByItself
            VStack(alignment: .leading, spacing: onClose == nil ? 14 : 0) {
                said
                if onClose == nil {
                    if let onName, !nameless.isEmpty {
                        Button { onName(nameless) } label: { OptionLabel(text: "Name Them", symbol: "pencil") }
                            .buttonStyle(.option)
                            .accessibilityIdentifier("nameThem")
                    }
                } else {
                    buttons
                }
            }
            .task(id: leaves) {
                guard leaves else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { onClose?() }
            }
        }
    }

    /// Once there's nothing left to do about them. Not from under someone who needs longer to get to it.
    private var leavesByItself: Bool {
        onClose != nil && !isVoiceOverOn && !typeSize.isAccessibilitySize
            && status.outcome.isComplete && status.unreadYet.isEmpty && nameless.isEmpty
    }

    private var said: some View {
        let isGood = status.outcome.isComplete
        let message = status.outcome.message
        return Label {
            Text(isHaveWant && status.outcome.added == status.outcome.count ? "\(message). Tick the ones you have." : message)
        } icon: {
            Image(systemName: isGood ? "checkmark" : "exclamationmark.circle").fontWeight(.semibold).foregroundStyle(isGood ? Color.done : .accentText)
        }
        .padding(.top, onClose == nil ? 0 : 10)
        .accessibilityIdentifier("picturesAdded")
    }

    private var buttons: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            if let onName, !nameless.isEmpty {
                Button("Name Them") { onName(nameless) }.frame(minHeight: 44).accessibilityIdentifier("nameThem")
            }
            Button("Close") { onClose?() }.frame(minHeight: 44).accessibilityIdentifier("closePictures")
        }
        .fontWeight(.semibold)
        .foregroundStyle(Color.accentText)
    }

    /// Only once their words have been read, which may give some of them a name.
    private var nameless: Set<UUID> {
        guard status.unreadYet.isEmpty else { return [] }
        return Set(NameAFewView.waiting(in: context, without: undoableDelete.pending?.id, only: Set(status.added)).map(\.id))
    }
}
