import PhotosUI
import SwiftData
import SwiftUI
import ShareMeKit

/// How someone chose to fill in a recipe. Every way ends at the same fields.
enum RecipeStart: Identifiable {
    case typing
    case pasting
    case screenshots([PhotosPickerItem])

    var id: Int {
        switch self {
        case .typing: return 0
        case .pasting: return 1
        case .screenshots: return 2
        }
    }
}

/// Adds or corrects ingredients and steps. Nothing is written to the item until Save, and it works offline.
struct RecipeEditor: View {
    static let maximumScreenshots = 6

    private enum Page: Hashable { case paste }
    private enum Field: Hashable { case ingredients, steps, servings, time }

    @Environment(\.modelContext) private var context
    @Environment(LibrarySaver.self) private var saver
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    private let item: Item
    /// Kept from when the editor opened, because the post may still be being read.
    @State private var original: RecipeDetails
    @State private var draft: RecipeDraft
    @State private var path: [Page]
    @State private var pasted = ""
    @State private var cannotSplit = false
    @State private var leftOut: [String] = []
    @State private var screenshots: [PhotosPickerItem]
    @State private var screenshotProblem: String?
    @State private var found: RecipeDetails?
    @State private var foundLeftOut: [String] = []
    @State private var choosingWhereToPut = false
    @State private var confirmingDiscard = false
    @FocusState private var focused: Field?

    init(item: Item, start: RecipeStart) {
        self.item = item
        let draft = RecipeDraft(item.details.recipe ?? RecipeDetails())
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft.recipe)
        var path: [Page] = [], screenshots: [PhotosPickerItem] = []
        switch start {
        case .typing: break
        case .pasting: path = [.paste]
        case .screenshots(let picked): screenshots = picked
        }
        _path = State(initialValue: path)
        _screenshots = State(initialValue: screenshots)
    }

    private var hasEdits: Bool { draft.recipe != original }
    private var hasUnsplitText: Bool { !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isReading: Bool { !screenshots.isEmpty }
    /// Long text scrolls inside its field, so the whole field fits above the keyboard.
    private var lines: ClosedRange<Int> { typeSize.isAccessibilitySize ? 2...4 : 4...10 }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                importSection
                ingredientsSection
                stepsSection
                Section {
                    LabeledContent("Servings") { shortField("Servings", text: $draft.servings, field: .servings) }
                    LabeledContent("Time") { shortField("Time", text: $draft.time, field: .time) }
                }
                if !leftOut.isEmpty {
                    Section {
                        Text(leftOut.joined(separator: "\n")).foregroundStyle(Color.inkSecondary).textSelection(.enabled)
                    } header: {
                        Text("Left Out")
                    } footer: {
                        Text("These lines didn’t look like an ingredient or a step, and won’t be saved. Copy anything you need.")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                if path.isEmpty, draft.recipe.isEmpty, !isReading { focused = .ingredients }
            }
            .navigationTitle(original.isEmpty ? "Add Recipe" : "Edit Recipe")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Page.self) { _ in
                PasteRecipePage(text: $pasted, cannotSplit: $cannotSplit) { receive(pasted) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasEdits || hasUnsplitText { confirmingDiscard = true } else { dismiss() }
                    }
                    .accessibilityIdentifier("cancelRecipe")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                        // Saving without edits could overwrite something read from the post in the meantime.
                        .disabled(!hasEdits || isReading)
                        .accessibilityIdentifier("saveRecipe")
                }
                // Return starts a new line, so the keyboard needs another way out.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = nil }
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
        .confirmationDialog("There’s already a recipe here", isPresented: $choosingWhereToPut, titleVisibility: .visible) {
            Button("Add to It") { use(replacing: false) }
            Button("Replace It", role: .destructive) { use(replacing: true) }
            Button("Cancel", role: .cancel) {}
        }
        .interactiveDismissDisabled(hasEdits || hasUnsplitText || isReading)
        .onChange(of: screenshots, initial: true) { _, picked in
            if !picked.isEmpty { Task { await read(picked) } }
        }
    }

    // MARK: Sections

    private var importSection: some View {
        Section {
            NavigationLink(value: Page.paste) { Label("Paste Recipe", systemImage: "doc.on.clipboard") }
            PhotosPicker(selection: $screenshots, maxSelectionCount: Self.maximumScreenshots, selectionBehavior: .ordered, matching: .images) {
                if isReading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading…")
                    }
                } else {
                    Label("Choose Screenshots", systemImage: "camera.viewfinder")
                }
            }
            .disabled(isReading)
        } footer: {
            if let screenshotProblem {
                Text(screenshotProblem).foregroundStyle(.red).accessibilityIdentifier("screenshotProblem")
            } else if hasUnsplitText {
                Text("The text you pasted hasn’t been split yet, so it won’t be saved.")
            }
        }
    }

    private var ingredientsSection: some View {
        Section {
            TextField("chicken thighs", text: $draft.ingredients, axis: .vertical)
                .lineLimit(lines)
                .textInputAutocapitalization(.never)
                .focused($focused, equals: .ingredients)
                .accessibilityLabel("Ingredients, one on each line")
                .accessibilityIdentifier("recipeIngredients")
        } header: {
            Text("Ingredients")
        } footer: {
            if item.servingsScale == 1 {
                Text("One ingredient on each line. Amounts are optional.")
            } else {
                Text("One ingredient on each line, with the amounts for 1×. The recipe page is showing \(item.servingsScale.formatted())×.")
            }
        }
    }

    private var stepsSection: some View {
        Section {
            TextField("Sear the chicken.", text: $draft.steps, axis: .vertical)
                .lineLimit(lines)
                .focused($focused, equals: .steps)
                .accessibilityLabel("Steps, one on each line")
                .accessibilityIdentifier("recipeSteps")
        } header: {
            Text("Steps")
        } footer: {
            Text("Start each step on a new line. They’re numbered for you.")
        }
    }

    private func shortField(_ name: String, text: Binding<String>, field: Field) -> some View {
        TextField("Optional", text: text)
            .multilineTextAlignment(.trailing)
            .focused($focused, equals: field)
            .accessibilityLabel(name)
    }

    // MARK: Actions

    private func read(_ picked: [PhotosPickerItem]) async {
        screenshotProblem = nil
        var pages: [String] = []
        for picture in picked {
            if let data = try? await picture.loadTransferable(type: Data.self), let text = await ScreenshotReader.text(in: data) { pages.append(text) }
        }
        screenshots = []
        let missed = picked.count - pages.count
        if missed > 0 {
            let problem = pages.isEmpty
                ? (picked.count == 1 ? "\(AppInfo.name) couldn’t read any text in that picture." : "\(AppInfo.name) couldn’t read any text in those pictures.")
                : "\(AppInfo.name) couldn’t read any text in \(missed) of the \(picked.count) pictures, so something may be missing."
            screenshotProblem = problem
            UIAccessibility.post(notification: .announcement, argument: problem)
        }
        if !pages.isEmpty { receive(ScreenshotText.joined(pages), fromScreenshots: true) }
    }

    /// Splits text into the fields. If it can't be split, it's left on the paste page to edit.
    private func receive(_ text: String, fromScreenshots: Bool = false) {
        guard let result = RecipeParser.split(text) else {
            if fromScreenshots { pasted = hasUnsplitText ? pasted + "\n" + text : text }
            cannotSplit = true
            path = [.paste]
            return
        }
        found = result.recipe
        foundLeftOut = result.leftOut
        if draft.recipe.isEmpty { use(replacing: false) } else { choosingWhereToPut = true }
    }

    private func use(replacing: Bool) {
        guard let found else { return }
        if replacing { draft = RecipeDraft(found) } else { draft.add(found) }
        leftOut = replacing ? foundLeftOut : leftOut + foundLeftOut
        self.found = nil
        // Only text that came from the paste page is finished with.
        if path == [.paste] { pasted = "" }
        cannotSplit = false
        path = []
    }

    private func save() {
        let old = item.details.recipe?.ingredients ?? [], new = draft.recipe
        withAnimation(.snappy) { item.saveRecipe(new) }
        GroceryEntry.update(for: item, from: old, to: new.ingredients, in: context)
        saver.save(context)
        dismiss()
    }
}

private struct PasteRecipePage: View {
    @Binding var text: String
    @Binding var cannotSplit: Bool
    let onSplit: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool

    private static let explanation = "\(AppInfo.name) couldn’t tell the ingredients from the steps. Put a line that says Ingredients above the ingredients and one that says Steps above the steps, then try again."

    var body: some View {
        Form {
            Section {
                TextField("Paste or type the whole recipe", text: $text, axis: .vertical)
                    .lineLimit(typeSize.isAccessibilitySize ? 2...4 : 6...10)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .accessibilityLabel("Whole recipe")
                    .accessibilityIdentifier("pastedRecipe")
                PasteButton(payloadType: String.self) { strings in
                    guard let first = strings.first else { return }
                    text = text.isEmpty ? first : text + "\n" + first
                }
                .pasteStyle()
                .labelStyle(.titleAndIcon)
            } footer: {
                if cannotSplit {
                    Text(Self.explanation).foregroundStyle(.red).accessibilityIdentifier("splitProblem")
                } else {
                    Text("From a comment, a website or your notes. You can correct the ingredients and steps before saving.")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Paste Recipe")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Continue") {
                    onSplit()
                    guard cannotSplit else { return }
                    focused = true
                    UIAccessibility.post(notification: .announcement, argument: Self.explanation)
                }
                .fontWeight(.semibold)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("splitRecipe")
            }
        }
        .onDisappear { cannotSplit = false }
    }
}
