import Foundation

/// What people can practice saving with, about whatever they said they save most.
public enum PracticeSave {
    /// A trip has something to show for everyone who hasn't said.
    public static func category(for interests: [ItemCategory]) -> ItemCategory { interests.first ?? .trip }

    public static func text(for category: ItemCategory) -> String {
        switch category {
        case .recipe:
            return """
            One-pan lemon orzo

            Ingredients
            1 cup orzo
            2 cups chicken broth
            1 lemon, zested and juiced
            2 tbsp butter
            1/2 cup parmesan

            Method
            1. Melt the butter and toast the orzo for 2 minutes.
            2. Add the broth and simmer for 12 minutes.
            3. Stir in the lemon and parmesan.
            Serves 2 #recipe
            """
        case .place:
            return """
            The best picnic spot in the city, with a view of downtown
            📍 Dolores Park, San Francisco
            """
        case .product:
            return """
            Cropped linen jacket
            Only $64, and worth it. Runs large, link in bio. #ootd
            """
        case .trip:
            return """
            Pacific Coast Highway road trip
            San Francisco → Santa Cruz → Big Sur → Santa Barbara → Los Angeles
            5 days, 450 miles. #roadtrip
            """
        case .idea:
            return """
            Chrome French tips on short almond nails
            Ask for a milky pink base, a thin tip and chrome on top. #nails #nailart
            """
        }
    }
}
