import Foundation

/// A recipe as text to edit: one ingredient and one step per line.
public struct RecipeDraft: Hashable, Sendable {
    public var ingredients: String
    public var steps: String
    public var servings: String
    public var time: String

    public init(_ recipe: RecipeDetails = RecipeDetails()) {
        ingredients = recipe.ingredients.joined(separator: "\n")
        // Steps wrap over several lines, so a gap shows where each one starts.
        steps = recipe.steps.joined(separator: "\n\n")
        servings = recipe.servings ?? ""
        time = recipe.totalTime ?? ""
    }

    /// What would be saved. Drafts that differ only in blank lines, bullets or numbering give the same recipe.
    public var recipe: RecipeDetails {
        RecipeDetails(servings: Self.labelled(servings, "servings"), totalTime: Self.labelled(time, "min"),
                      ingredients: TextTools.lines(ingredients), steps: TextTools.lines(steps).compactMap(RecipeParser.withoutNumber))
    }

    /// Adds a recipe below what's there. Servings and time already filled in win.
    public mutating func add(_ recipe: RecipeDetails) {
        let new = RecipeDraft(recipe)
        ingredients = [ingredients, new.ingredients].filter { !TextTools.trimmed($0).isEmpty }.joined(separator: "\n")
        steps = [steps, new.steps].filter { !TextTools.trimmed($0).isEmpty }.joined(separator: "\n\n")
        if TextTools.trimmed(servings).isEmpty { servings = new.servings }
        if TextTools.trimmed(time).isEmpty { time = new.time }
    }

    private static let number = Pattern(#"^\d+(?:\s*[-–]\s*\d+)?$"#)

    /// "4" → "4 servings". Anything longer stays as typed.
    private static func labelled(_ text: String, _ unit: String) -> String? {
        let text = TextTools.trimmed(text)
        if text.isEmpty { return nil }
        return number.matches(text) ? "\(text) \(unit)" : text
    }
}
