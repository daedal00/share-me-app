import Foundation
import SwiftData
import ShareMeKit

/// One ingredient on the grocery list, as the recipe wrote it. `GroceryList` adds up matching ones for display.
@Model
final class GroceryEntry {
    var id: UUID = UUID()
    var text: String = ""
    var recipeID: UUID?
    var recipeTitle: String?
    var isChecked: Bool = false
    var createdAt: Date = Date.now

    init(text: String, recipe: Item? = nil, createdAt: Date = .now) {
        self.text = text
        recipeID = recipe?.id
        recipeTitle = recipe?.title
        self.createdAt = createdAt
    }
}

extension GroceryEntry {
    /// Puts a recipe's ingredients on the list, in the order they're written.
    @MainActor
    static func add(_ lines: [String], for recipe: Item?, in context: ModelContext) {
        let now = Date.now
        for (index, line) in lines.enumerated() {
            context.insert(GroceryEntry(text: line, recipe: recipe, createdAt: now.addingTimeInterval(Double(index) / 1000)))
        }
        context.storeNow()
    }

    /// Into the cart, or back out of it.
    @MainActor
    static func check(_ entries: [GroceryEntry], _ isChecked: Bool) {
        for entry in entries { entry.isChecked = isChecked }
        entries.first?.modelContext?.storeNow()
    }

    @MainActor
    static func remove(_ entries: [GroceryEntry], in context: ModelContext) {
        entries.forEach(context.delete)
        context.storeNow()
    }

    /// Brings a list in line with a recipe that was just edited: lines that are gone leave, new ones join.
    /// Does nothing if the recipe isn't on the list, and leaves what's already in the cart.
    @MainActor
    static func update(for recipe: Item, from old: [String], to new: [String], in context: ModelContext) {
        let id: UUID? = recipe.id
        let entries = (try? context.fetch(FetchDescriptor<GroceryEntry>(predicate: #Predicate { $0.recipeID == id }))) ?? []
        guard !entries.isEmpty else { return }
        func scaled(_ lines: [String]) -> [String] { lines.map { IngredientLine($0).scaledWithNote(by: recipe.servingsScale) } }
        let before = scaled(old), after = scaled(new)
        for entry in entries where !entry.isChecked && before.contains(entry.text) && !after.contains(entry.text) { context.delete(entry) }
        let now = Date.now
        for (index, line) in after.enumerated() where !before.contains(line) {
            context.insert(GroceryEntry(text: line, recipe: recipe, createdAt: now.addingTimeInterval(Double(index) / 1000)))
        }
    }
}
