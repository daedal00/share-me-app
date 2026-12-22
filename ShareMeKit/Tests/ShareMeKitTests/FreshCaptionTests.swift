import XCTest
@testable import ShareMeKit

/// A second set of invented captions, written before the parsers were changed to read the first set,
/// so a fix that only fits `CaptionCorpusTests` shows up here.
final class FreshCaptionTests: XCTestCase {
    typealias Case = CaptionCorpusTests.Case

    static let cases: [Case] = [
        // MARK: Recipes in English
        Case(id: "F01 decimals and ranges", text: """
        Slow cooker beef stew

        What you'll need:
        2.5 lbs chuck roast, cubed
        3-4 carrots, chopped
        1.5 cups beef broth
        2 to 3 sprigs thyme
        1 onion

        Directions
        Sear the beef in a hot pan.
        Add everything to the slow cooker and cook on low for 8 hours.
        """, category: [.recipe], titles: ["Slow cooker beef stew"], ingredients: 5, steps: 2...2),
        Case(id: "F02 dough and filling", text: """
        Cinnamon rolls that stay soft for days 🤎

        Dough:
        1 cup warm milk
        2 1/4 tsp yeast
        4 cups flour
        Filling:
        1/2 cup brown sugar
        2 tbsp cinnamon
        Icing:
        4 oz cream cheese
        1 cup powdered sugar

        1) Bloom the yeast in the milk for 10 minutes.
        2) Knead in the flour and rest for an hour.
        3) Roll out, fill, slice, and bake at 375F for 22 min.
        """, category: [.recipe], titles: ["Cinnamon rolls that stay soft for days"], ingredients: 7, notIngredients: ["Dough", "Filling", "Icing"], steps: 3...3),
        Case(id: "F03 bracketed macros", text: """
        High protein chicken alfredo (45g protein!)

        - 200g chicken breast
        - 80g dry pasta
        - 100g light cream cheese
        - 50ml skim milk

        Boil the pasta. Fry the chicken, stir in the cream cheese and milk, then toss it all together.

        Per bowl: 520 kcal | 45P | 58C | 12F
        """, category: [.recipe], titles: ["High protein chicken alfredo (45g protein!)", "High protein chicken alfredo"], ingredients: 4, notIngredients: ["kcal", "Per bowl"], steps: 1...3),
        Case(id: "F04 one paragraph with a list", text: "Crispy rice salad!! Ingredients: 2 cups cooked rice, 1 tbsp chili oil, 1 cucumber, 1/4 cup peanuts, 2 limes. Bake the rice at 400 until crunchy, then toss with everything else. Save for later!",
             category: [.recipe], titles: ["Crispy rice salad", "Crispy rice salad!!"], ingredients: 5, steps: 1...2),
        Case(id: "F05 steps say step", text: """
        Copycat vodka pasta
        1 lb rigatoni
        1 small tube tomato paste
        1 cup heavy cream
        2 oz vodka
        Step 1: Cook the paste until it darkens.
        Step 2: Pour in the vodka and cream.
        Step 3: Toss with the pasta.
        """, category: [.recipe], titles: ["Copycat vodka pasta"], ingredients: 4, steps: 3...3),
        Case(id: "F06 dot bullets on one line", text: "Whipped ricotta dip 🍯 • 1 cup ricotta • 2 tbsp honey • 1 tsp lemon zest • pinch of flaky salt. Blend for 2 minutes and serve with warm bread.",
             category: [.recipe], titles: ["Whipped ricotta dip"], ingredients: 4),
        Case(id: "F07 name before the amount", text: """
        Overnight oats

        Ingredients:
        Rolled oats - 1/2 cup
        Chia seeds - 1 tbsp
        Oat milk - 3/4 cup
        Maple syrup - 2 tsp

        Stir, cover and chill overnight.
        Serves 1
        """, category: [.recipe], titles: ["Overnight oats"], ingredients: 4, steps: 1...1, servings: "1 servings"),
        Case(id: "F08 thousands and plus", text: """
        Neapolitan dough for a crowd
        Ingredients
        1,000 g bread flour
        650 g water
        25 g salt
        1 cup plus 2 tbsp semolina, for dusting
        Method
        Mix the flour, water and salt until shaggy.
        Rest for 24 hours in the fridge.
        """, category: [.recipe], titles: ["Neapolitan dough for a crowd"], ingredients: 4, steps: 2...2),
        Case(id: "F09 cocktail in oz", text: """
        Spicy pineapple margarita 🍍🌶️

        2 oz tequila blanco
        1 oz lime juice
        1.5 oz pineapple juice
        0.5 oz agave
        3 slices jalapeño

        Shake with ice, strain over fresh ice, tajín rim. Cheers!
        """, category: [.recipe], titles: ["Spicy pineapple margarita"], ingredients: 5, steps: 1...1),
        Case(id: "F10 ends in a question", text: """
        Sheet pan fajitas in 25 minutes

        Ingredients
        1½ lbs chicken thighs
        3 bell peppers
        1 red onion
        2 tbsp fajita seasoning

        Instructions
        Slice everything into strips.
        Toss with the seasoning and a glug of oil.
        Roast at 425°F for 20 minutes.

        What should I make next? Comment below 👇
        Follow for more weeknight dinners
        """, category: [.recipe], titles: ["Sheet pan fajitas in 25 minutes"], ingredients: 4, steps: 3...3),
        Case(id: "F11 numbered steps with times", text: """
        Air fryer salmon bites

        1 lb salmon, cubed
        1 tbsp olive oil
        1 tsp garlic powder
        1 tsp paprika

        1. 10 minutes before cooking, take the salmon out of the fridge.
        2. Toss with the oil and spices.
        3. Air fry at 400°F for 7 minutes.
        """, category: [.recipe], titles: ["Air fryer salmon bites"], ingredients: 4, steps: 3...3),
        Case(id: "F12 teaser without a list", text: "This creamy white bean soup has been on repeat all winter 🥣 It takes 20 minutes and one pot. Full recipe on the blog, link in bio!",
             category: [.recipe], ingredients: 0, time: "20 min"),
        Case(id: "F13 dressing after the main list", text: """
        Green goddess pasta salad
        INGREDIENTS
        12 oz fusilli
        1 cup peas
        4 oz feta
        For the dressing
        1 avocado
        1/3 cup Greek yogurt
        Handful of basil
        DIRECTIONS
        1. Cook the pasta and cool it under cold water.
        2. Blend the dressing.
        3. Fold everything together.
        Makes 6 servings
        """, category: [.recipe], titles: ["Green goddess pasta salad"], ingredients: 6, notIngredients: ["For the dressing"], steps: 3...3, servings: "6 servings"),

        // MARK: Recipes in other languages
        Case(id: "F14 Spanish sauce", text: """
        Salsa verde casera 🌿

        INGREDIENTES
        8 tomatillos
        2 chiles serranos
        1/2 taza de cilantro
        1 diente de ajo
        1 cucharadita de sal

        PASOS
        1. Asa los tomatillos y los chiles.
        2. Licúa todo con el cilantro y la sal.

        Rinde 6 porciones
        """, category: [.recipe], titles: ["Salsa verde casera"], ingredients: 5, steps: 2...2, servings: "6 servings"),
        Case(id: "F15 French soup", text: """
        Soupe de potiron toute douce 🎃
        Pour 6 personnes
        Ingrédients
        1 kg de potiron
        2 c. à soupe de crème fraîche
        1 oignon
        75 cl de bouillon
        Étapes
        1. Coupez le potiron en morceaux.
        2. Faites revenir l'oignon.
        3. Laissez cuire 25 minutes puis mixez.
        """, category: [.recipe], titles: ["Soupe de potiron toute douce"], ingredients: 4, steps: 3...3, servings: "6 servings"),
        Case(id: "F16 German cake", text: """
        Saftiger Apfelkuchen vom Blech 🍎

        Zutaten
        1,5 kg Äpfel
        250 g Mehl
        3 Eier
        1 Prise Salz
        1 Pck. Backpulver

        Anleitung
        1. Äpfel schälen und in Spalten schneiden.
        2. Teig verrühren und aufs Blech streichen.
        3. Bei 180 Grad 40 Minuten backen.
        """, category: [.recipe], titles: ["Saftiger Apfelkuchen vom Blech"], ingredients: 5, steps: 3...3),
        Case(id: "F17 Italian pasta", text: """
        Pasta alla norma come a Catania 🍆

        Ingredienti per 4 persone:
        400 g di rigatoni
        2 melanzane
        500 g di passata
        1 spicchio d'aglio
        Ricotta salata q.b.

        Procedimento:
        Taglia le melanzane a cubetti e friggile.
        Prepara il sugo con aglio e passata.
        Scola la pasta e unisci tutto.
        """, category: [.recipe], titles: ["Pasta alla norma come a Catania"], ingredients: 5, steps: 3...3, servings: "4 servings"),
        Case(id: "F18 Portuguese cake", text: """
        Bolo de cenoura fofinho 🥕

        Ingredientes:
        3 cenouras médias
        4 ovos
        1 xícara de óleo
        2 xícaras de açúcar
        2 colheres de sopa de farinha

        Modo de preparo:
        1. Bata as cenouras com os ovos e o óleo.
        2. Misture o açúcar e a farinha.
        3. Asse por 40 minutos.
        """, category: [.recipe], titles: ["Bolo de cenoura fofinho"], ingredients: 5, steps: 3...3),
        Case(id: "F19 Korean stew", text: """
        된장찌개 황금레시피
        [재료]
        두부 반 모
        애호박 1/3개
        된장 2큰술
        다진 마늘 1작은술
        물 500ml
        [만드는 방법]
        1. 물에 된장을 풀어주세요.
        2. 애호박과 두부를 넣고 끓여요.
        3. 마늘을 넣고 5분 더 끓이면 완성!
        """, category: [.recipe], titles: ["된장찌개 황금레시피", "[된장찌개 황금레시피]"], ingredients: 5, steps: 3...3),

        // MARK: Places
        Case(id: "F20 ranked list", text: """
        My top 4 pizza spots in Brooklyn 🍕

        1. Vecchia Forno, Williamsburg
        2. Tre Sorelle, Park Slope
        3. Slice Theory, Bushwick
        4. Nonno Pino, Red Hook

        Which one are you trying first?
        """, category: [.place], titles: ["My top 4 pizza spots in Brooklyn"], city: "Brooklyn"),
        Case(id: "F21 street with a direction", text: "cutest matcha bar just opened 🍵 try the strawberry one\n📍 Kissa Green, 88 W Randolph St, Chicago, IL 60601\nOpen daily 9-6",
             category: [.place], titles: ["Kissa Green"], place: "Kissa Green", city: "Chicago"),
        Case(id: "F22 went to, no pin", text: "Took my parents to Casa Oliva in San Diego for brunch and they won’t stop talking about the churro pancakes. Go early, no reservations.",
             category: [.place], titles: ["Casa Oliva"], place: "Casa Oliva", city: "San Diego"),
        Case(id: "F23 Italian address", text: "Il gelato più buono di Bologna 🍦\n📍 Gelateria Aurora, Via Castiglione 44, Bologna", category: [.place],
             titles: ["Gelateria Aurora"], place: "Gelateria Aurora", city: "Bologna"),
        Case(id: "F24 German address", text: "Bester Döner in Berlin? 🥙\n📍 Kreuz Grill, Oranienstraße 12, 10999 Berlin", category: [.place],
             titles: ["Kreuz Grill"], place: "Kreuz Grill", city: "Berlin"),
        Case(id: "F25 museum", text: "Rainy day plan in Lisbon ☔️ this tile museum is quiet, cheap and gorgeous.\n📍 Museu do Azulejo, Lisbon\n🎟 €8, closed Mondays", category: [.place],
             titles: ["Museu do Azulejo"], place: "Museu do Azulejo", city: "Lisbon"),

        // MARK: Shopping
        Case(id: "F26 was and now", text: "These noise cancelling headphones just dropped to $179 (were $299)! Best deal of the week, link in bio 🎧", category: [.product], price: "$179"),
        Case(id: "F27 under a budget", text: "Gifts under $25 that don’t look cheap 🎁 my favorite is this ceramic mug warmer, $19.99 on Amazon", category: [.product], price: "$19.99"),
        Case(id: "F28 German price", text: "Endlich wieder da: die Leinenhose von Uniqlo für 49,90 € 😍 Link in Bio!", category: [.product], price: "49,90 €"),
        Case(id: "F29 Australian dollars", text: "The linen sheets I won’t shut up about are on sale! A$149 for a queen set, use code SLEEP20", category: [.product], price: "A$149"),
        Case(id: "F30 rupees", text: "Obsessed with this brass lamp, bought it for ₹2,499 and it looks so expensive. Link in bio", category: [.product], price: "₹2,499"),

        // MARK: Trips
        Case(id: "F31 date ranges with dashes", text: """
        2 weeks in Japan itinerary 🇯🇵
        Days 1–4: Tokyo
        Days 5–6: Hakone
        Days 7–10: Kyoto
        Days 11–14: Osaka + Hiroshima
        """, category: [.trip], titles: ["2 weeks in Japan itinerary"], stops: ["Day 1-4: Tokyo", "Day 5-6: Hakone", "Day 7-10: Kyoto", "Day 11-14: Osaka + Hiroshima"], days: 14),
        Case(id: "F32 waterfall hike", text: "This waterfall trail in Oregon is only 3 miles and totally worth the drive 🌲 start before 8, the parking lot fills up. Dogs allowed on leash.",
             category: [.trip, .place]),
        Case(id: "F33 route with a comma list", text: "Our Tuscany road trip 🚗 Florence → Siena → Montepulciano → Pienza. 4 nights, way too much pasta.",
             category: [.trip], stops: ["Florence", "Siena", "Montepulciano", "Pienza"], days: 4),

        // MARK: Ideas and noise
        Case(id: "F34 circuit", text: """
        Lower body burner, no equipment 🔥
        20 squats
        15 lunges each leg
        30 glute bridges
        45 sec wall sit
        3 rounds, rest 1 min between
        """, category: [.idea], titles: ["Lower body burner, no equipment"], ingredients: 0),
        Case(id: "F35 saving money", text: "How I saved $10,000 in one year on a teacher’s salary: no-spend weekends, meal planning and one very boring spreadsheet.",
             category: [.idea], ingredients: 0),
        Case(id: "F36 habit list", text: """
        5 tiny habits that fixed my mornings
        1. Phone stays in the kitchen
        2. Water before coffee
        3. Ten minutes outside
        4. Make the bed
        5. Write one line
        """, category: [.idea], titles: ["5 tiny habits that fixed my mornings"], ingredients: 0),
        Case(id: "F37 short quote", text: "Note to self: you can start over at 2pm on a Tuesday", category: [.idea],
             titles: ["Note to self: you can start over at 2pm on a Tuesday"], short: "Note to self: you can start over at 2pm on a Tuesday"),
        Case(id: "F38 plant care", text: "Stop killing your monstera 🌿 water every 10 days, bright indirect light, wipe the leaves once a month and rotate it a quarter turn.",
             category: [.idea], titles: ["Stop killing your monstera"], ingredients: 0),
    ]

    func testCaptions() {
        for c in Self.cases {
            let problems = CaptionCorpusTests.problems(c).problems
            if Self.knownFailures.contains(String(c.id.prefix(3))) {
                XCTAssertFalse(problems.isEmpty, "\(c.id) reads correctly now. Remove it from knownFailures.")
            } else {
                XCTAssertTrue(problems.isEmpty, "\(c.id): \(problems.joined(separator: "; "))")
            }
        }
    }

    static let knownFailures: Set<String> = []
}
