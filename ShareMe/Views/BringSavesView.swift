import ShareMeKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Brings in what someone saved on Instagram, from the file they get there. It shows whatever comes next: how to get the
/// file, what's in it, how far it is, and what to do with it afterwards.
struct BringSavesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @Environment(SavesImport.self) private var imports
    @State private var isChoosing = false
    @State private var isNaming = false
    @State private var confirmingUndo = false
    /// Imported and not named by hand. Some of them have a name all the same.
    @Query(filter: #Predicate<Item> { $0.importID != nil && !$0.titleIsEdited }) private var imported: [Item]

    var body: some View {
        NavigationStack {
            page
                .background(Color.page)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            imports.closePage()
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
                .sheet(isPresented: $isNaming) { NameAFewView(onlyImported: true) }
        }
        // With a file waiting, Done or Back says what becomes of it. A swipe wouldn't.
        .interactiveDismissDisabled(imports.found != nil)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.zip, .json, .html], allowsMultipleSelection: true) { result in
            guard let files = try? result.get() else { return }
            Task { await imports.open(files, in: context) }
        }
        .alert(imports.problem?.title ?? "", isPresented: Binding { imports.problem != nil } set: { if !$0 { imports.problem = nil } }, presenting: imports.problem) { _ in
            Button("OK", role: .cancel) {}
        } message: {
            Text($0.message)
        }
    }

    @ViewBuilder
    private var page: some View {
        if let job = imports.job, !job.isFinished {
            scroll { running(job) }
        } else if let found = imports.found {
            ChooseSaves(found: found)
        } else if let job = imports.job {
            scroll { finished(job) }
        } else {
            scroll { intro }
        }
    }

    private func scroll(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24, content: content)
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Getting the file

    @ViewBuilder
    private var intro: some View {
        PageTitle("Bring your Instagram saves", "Instagram doesn’t let apps read them, but it gives you a file. \(AppInfo.name) never asks for your password.")
        VStack(spacing: 0) {
            TipRow(number: 1, title: "Ask Instagram for the file", detail: "Export to your device. Choose only Saved, all time, and JSON as the format.")
            TipRow(number: 2, title: "Wait for its email", detail: "It can take from minutes to a few days. The download is there for a few days too.")
            TipRow(number: 3, title: "Choose the file here", detail: "The zip as it came. From the Files app you can also share it to \(AppInfo.name).")
        }
        VStack(alignment: .leading, spacing: 10) {
            Button { openExportPage() } label: { ActionLabel("Ask Instagram", symbol: "arrow.up.right") }
                .buttonStyle(.main)
                .accessibilityHint("Opens Instagram’s export page")
                .accessibilityIdentifier("askInstagram")
            chooseButton("Choose the File")
        }
        NotInTheFile()
    }

    private func chooseButton(_ title: String) -> some View {
        Button(action: choose) {
            ActionLabel(imports.isReading ? "Reading…" : title, isBusy: imports.isReading)
        }
        .buttonStyle(.quiet)
        .busy(imports.isReading)
        .accessibilityIdentifier("chooseExport")
    }

    private func openExportPage() {
        guard !AppConfig.isUITesting, let page = URL(string: "https://accountscenter.instagram.com/info_and_permissions/dyi/") else { return }
        openURL(page)
    }

    private func choose() {
        #if DEBUG
        // A test can't get to the Files app.
        if AppConfig.hasArgument("-sampleExport") {
            var export = SampleData.export
            if AppConfig.hasArgument("-sampleUnread") { (export.unreadFiles, export.unreadEntries) = (1, 2) }
            imports.show(export, in: context)
            return
        }
        #endif
        isChoosing = true
    }

    // MARK: On the way

    @ViewBuilder
    private func running(_ job: SavesImport.Job) -> some View {
        PageTitle(imports.isRunning ? "Bringing your saves" : "Not finished yet",
                  imports.isRunning ? "You can close this page. It goes on by itself." : "What’s in so far is safe. The rest is still to come.")
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: Double(job.done), total: Double(max(job.total, 1))).tint(Color.brand)
            Text("\(job.done) of \(job.total)").font(.subheadline).monospacedDigit().foregroundStyle(Color.inkSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bringProgress")
        VStack(spacing: 10) {
            if !imports.isRunning {
                Button("Carry On") { Task { await imports.resume(in: context) } }.buttonStyle(.main)
            }
            Button("Stop Here") { imports.stop() }.buttonStyle(.quiet)
        }
    }

    // MARK: Done

    @ViewBuilder
    private func finished(_ job: SavesImport.Job) -> some View {
        let nameless = imported.filter { $0.importID == job.id && $0.needsName }.count
        PageTitle(job.added == 1 ? "1 save is here" : "\(job.added) saves are here", Self.summary(job, nameless: nameless))
        VStack(spacing: 0) {
            if nameless > 0 {
                Button { isNaming = true } label: { ActionLabel("Name a Few", symbol: "pencil") }
                    .buttonStyle(.main)
                    .accessibilityIdentifier("nameAFew")
                    .padding(.bottom, 8)
            }
            Button(action: choose) { OptionLabel(text: "Choose Another File", symbol: "doc") }
                .buttonStyle(.option)
                .busy(imports.isReading)
                .accessibilityIdentifier("chooseExport")
            Button { confirmingUndo = true } label: {
                OptionLabel(text: imports.isUndoing ? "Undoing…" : "Undo This Import", symbol: "arrow.uturn.backward", leadsOn: false)
            }
            .buttonStyle(.option)
            .busy(imports.isUndoing)
            .accessibilityIdentifier("undoImport")
        }
        .confirmationDialog("Undo this import?", isPresented: $confirmingUndo, titleVisibility: .visible) {
            Button("Take Out What It Added", role: .destructive) { Task { await imports.undo(in: context) } }
        } message: {
            Text(Features.isOn(.planning) ? "Saves you’ve named, planned or added something to stay." : "Saves you’ve named or added something to stay.")
        }
        NotInTheFile()
    }

    private static func summary(_ job: SavesImport.Job, nameless: Int) -> String {
        let known = job.here == 0 ? "" : job.here == 1 ? " 1 was here already." : " \(job.here) were here already."
        let from = Features.isOn(.picks) ? ", out of picks and reminders." : "."
        let waiting = nameless == 0 ? "" : nameless == 1 ? " 1 has no name yet. It waits at the end, under From Instagram\(from)"
            : " \(nameless) have no name yet. They wait at the end, under From Instagram\(from)"
        return "They’re in your library by the date you saved them, and in their collections.\(known)\(waiting)"
    }
}

/// What's in the file, and which of it to bring.
private struct ChooseSaves: View {
    @Environment(\.modelContext) private var context
    @Environment(SavesImport.self) private var imports
    let found: SavesImport.Found
    /// Everything, until something is taken off.
    @State private var left = Set<String>()
    @State private var leavesLoose = false

    private var hasCollections: Bool { Features.isOn(.collections) && !found.export.collections.isEmpty }

    private var chosen: [InstagramExport.Save] {
        guard hasCollections else { return found.export.saves.map(\.unfiled) }
        return found.export.choosing(Set(found.export.collections).subtracting(left), loose: !leavesLoose)
    }

    var body: some View {
        let chosen = chosen
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageTitle(Self.saves(found.export.saves.count), summary)
                if hasCollections { choices }
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Self.unread(found.export), id: \.self) { note($0) }
                    if found.export.isCut { note("There’s more in the file than \(AppInfo.name) takes at once. This is the first part.") }
                    if imports.job != nil { note("Once you bring these, the import before can’t be undone any more.") }
                    NotInTheFile()
                }
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.vertical, 12)
            .frame(maxWidth: Metrics.textWidth)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Back") { imports.forgetFound() } }
        }
        .floatingAtBottom {
            ActionBar {
                Button(chosen.count == 1 ? "Bring 1 Save" : "Bring \(chosen.count) Saves") { Task { await imports.start(chosen, in: context) } }
                    .buttonStyle(ActionButtonStyle(kind: .main, height: 56))
                    .disabled(chosen.isEmpty)
                    .accessibilityIdentifier("bringSaves")
            }
        }
    }

    private var summary: String {
        var words = "That’s what’s in the file"
        let count = found.export.collections.count
        if hasCollections { words += count == 1 ? ", in 1 collection" : ", in \(count) collections" }
        words += "."
        let here = found.here.count
        if here > 0 { words += here == 1 ? " You already have 1 of them." : " You already have \(here) of them." }
        return words
    }

    private var choices: some View {
        let counts = found.export.counts, loose = found.export.looseCount
        return LazyVStack(spacing: 0) {
            ForEach(found.export.collections, id: \.self) { name in
                ChoiceRow(title: name, detail: Self.saves(counts[name] ?? 0), isSelected: !left.contains(name)) {
                    if left.remove(name) == nil { left.insert(name) }
                }
            }
            if loose > 0 {
                ChoiceRow(title: "Not in a collection", detail: Self.saves(loose), isSelected: !leavesLoose) { leavesLoose.toggle() }
            }
        }
        .sensoryFeedback(.selection, trigger: left)
    }

    private static func saves(_ count: Int) -> String { count == 1 ? "1 save" : "\(count) saves" }

    /// What of the chosen files isn't here.
    private static func unread(_ export: InstagramExport) -> [String] {
        let files = export.unreadFiles, entries = export.unreadEntries
        return [files == 0 ? nil : "\(files == 1 ? "1 file" : "\(files) files") couldn’t be read, so some saves or collections may be missing.",
                entries == 0 ? nil : entries == 1 ? "1 entry couldn’t be read in full." : "\(entries) entries couldn’t be read in full.",
                export.hasMoreFiles ? "Only the first \(InstagramExport.mostFiles) files were read." : nil].compactMap { $0 }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Color.inkSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// So nobody waits for pictures to appear.
private struct NotInTheFile: View {
    var body: some View {
        Text("Instagram’s file has links, dates, account names and captions, but no pictures. A save without a caption starts out as “Reel by @name”. \(AppInfo.name) looks for more when you open one. The file is read on your iPhone. If you let AI read posts, a save’s link and text can be sent to our server, or to your own if you set one up. Places are looked up with Apple Maps.")
            .font(.footnote)
            .foregroundStyle(Color.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("notInTheFile")
    }
}
