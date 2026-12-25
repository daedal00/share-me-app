import Foundation

/// Pulls ingredients, steps, servings and time out of free-form captions.
public enum RecipeParser {
    // MARK: Headings

    /// A heading stands alone, or has its contents after a colon. "Ingredients I always buy" isn't one.
    private static func heading(_ words: String, orContents: String = "") -> Pattern {
        Pattern(#"^[^\p{L}\d]{0,8}(?:\#(words))(?!\p{L})[\])】]?\s?(?:\([^)]{0,60}\))?\s?(?:(?:for|für|pour|para|per|you need|needed|list|below)\b[^:：]{0,40})?(?:$|[:：]\s*(.*)$|[-–—]\s+(.*)$\#(orContents))"#)
    }
    private static let ingredientHeader = heading(RecipeWords.ingredientHeadings, orContents: #"|(\d.*)$"#)
    private static let stepsHeader = heading(RecipeWords.stepHeadings)
    private static let sectionStop = Pattern(#"^[^\p{L}\d]{0,8}(?:notes?|tips?|storage|enjoy)\b"#)
    private static let nutritionHeader = Pattern(#"^[^\p{L}\d]{0,8}(?:nutrition|macros?|per (?:serving|bowl|portion|slice|piece|cookie))\b"#)
    /// A heading in the middle of a line: "So good! Ingredients: 2 eggs, …"
    private static let headingInside = Pattern(#"(?<=[.!?…)\x{FE0F}]\s|\p{So}\s)(?=(?:\#(RecipeWords.ingredientHeadings)|\#(RecipeWords.stepHeadings))\s?[:：])"#)
    private static let groupPhrase = Pattern(#"^(?:for (?:the\s.+|serving|garnish)|to (?:serve|finish|garnish))$"#)
    /// Parts of a dish that are also things to buy, so they only count when amounts follow.
    private static let groupWord = Pattern(#"^(?:the )?(?:dough|filling|icing|frosting|glaze|sauce|dressing|marinade|toppings?|garnish|slaw|crust|base|batter|crumble|streusel|salsa|assembly|optional)$"#)

    static func isHeading(_ line: String) -> Bool {
        let line = TextTools.removingEmoji(line)
        return ingredientHeader.matches(line) || (stepsHeader.matches(line) && !numberedStep.matches(line))
    }

    /// Servings, calories and the names of parts, which aren't worth repeating in a summary.
    static func isDetail(_ line: String) -> Bool {
        let line = TextTools.removingEmoji(line)
        return metaLine.matches(line) || nutrition.matches(line) || nutritionHeader.matches(line)
            || groupPhrase.matches(line) || groupWord.matches(line) || (line.hasSuffix(":") && words(line) <= 6)
    }

    // MARK: Lines

    private static let quantityStart = Pattern(#"^(?:\d|[½¼¾⅓⅔⅛⅜⅝⅞]|(?:one(?![ -](?:pot|pan|bowl|skillet|tray))|two|three|half|juice of|zest of)\s|an? (?:few|(?:\#(RecipeWords.units))\b))"#)
    /// "a pinch of salt", "dash of cinnamon", "salt to taste": amounts without a number.
    private static let looseAmount = Pattern(#"^(?:an? |some )?(?:(?:big|small|large|good|generous) )?(?:pinch|handful|dash|splash|drizzle|squeeze|knob|glug|sprinkle|bunch) of\b"#)
    private static let toTaste = Pattern(#"\bto taste\b|\bq\.\s?b\.?$|\b(?:al gusto|nach geschmack|quanto basta)\b"#)
    private static let unitWord = Pattern(#"(?<!\p{L})(?:\#(RecipeWords.units))(?!\p{L})"#)
    private static let koreanAmount = Pattern(RecipeWords.koreanAmount)
    /// Starts with a number that isn't an amount of food: "20 minutes", "3 ingredient brownies", "12 goblet squats".
    private static let otherNumber = Pattern(#"^\d[\d.,–-]{0,6}\s?-?\s?(?:(?:min(?:ute)?[sn]?|minutos?|minuti|hours?|hrs?|h|stunden?|horas?|heures?|ore|sec(?:ond)?s?|days?|nights?|weeks?|months?|years?|tagen?|jours?|d[ií]as?|giorni|reps?|rounds?|sets?|ingredients?|steps?|ways?|tips?|ideas?|books?|things?|reasons?|recipes?|people|servings?|portionen|miles?|km)\b|분|시간|°)|^\d-(?:pan|pot|bowl)\b|\b(?:squats?|(?:push|pull|sit)[- ]?ups?|lunges?|planks?|deadlifts?|burpees?|crunches|glute bridges?|jumping jacks|mountain climbers|dumbbell|kettlebell|wall sit)\b"#)
    private static let nutrition = Pattern(#"^(?:\d{1,3}(?:[.,]\d)?\s?g\s(?:of\s)?(?:protein(?!\s(?:powder|bars?|shakes?|wraps?|bread|yogh?urt|pasta|milk))\b|(?:net\s)?carbs?\b|carbohydrates\b|(?:fat|fib(?:er|re))$)|\d{1,4}\s?-?\s?(?:calories?|k?cals?)\b|(?:calories|protein|(?:net )?carbs|fat|kcal|fib(?:er|re))\s?[:\-–]?\s?\d)"#)
    private static let stepWords = "step|paso|schritt|[eé]tape|passo"
    private static let numberedStep = Pattern(#"^(?:(?:\#(stepWords))\s*)?(\d{1,2})\s*(?:[.):](?!\d)|[\-–]\s+(?!\d))\s*(.+)$"#)
    // "1.5 cups" and "10-15 minutes" are amounts, not step 1 and step 10.
    private static let bareNumber = Pattern(#"^(?:(?:\#(stepWords))\s*)?\d{1,2}[.):]?$"#)
    private static let imperativeStart = Pattern(#"^(?:add|bake|beat|blend|boil|bring|chop|combine|cook|cover|cut|dice|drain|drizzle|fold|fry|garnish|grate|grill|heat|knead|let|marinate|melt|mix|place|pour|preheat|reduce|remove|roast|roll|season|serve|simmer|slice|spread|sprinkle|stir|strain|toss|transfer|whisk|top|layer|refrigerate|chill|air fry|brown|caramelize|microwave|assemble|shape|form|wrap|squeeze|massage|toast|sear|saute|sauté|enjoy|mash|peel|soak|rinse|crack|scoop|divide|flip|pulse|smash|steam|set|puree|purée|blitz|coat|dredge|dip|brush|line|grease|freeze|thaw|shred|mince|break|press|finish|plate|stuff|fill|repeat|continue|once|then|meanwhile|in a)\b"#)
    /// Too common in ordinary sentences to mean anything until ingredients have been listed.
    private static let otherImperative = Pattern(#"^(?:follow|sift|shake|muddle|use|start|stack|pile|pop|throw|put|turn|bloom|deglaze|broil|allow|leave|take|arrange|scatter|(?:warm|cool|cream|whip|rest) (?:the|up|together|completely|for))\b"#)
    private static let imperativeObject = Pattern(#"\b(?:the|it|them|all|everything|together|until|well|into|in|on|with|at|for|over)\b|\d"#)
    /// Ingredients whose first word is also something to do.
    private static let nounPhrase = Pattern(#"^(?:brown (?:sugar|rice|onions?|lentils|bread|mustard)|roast (?:chicken|beef|potatoes|turkey|pork|peppers?)|toast for serving|(?:slice|scoop|mix|roll|layer) of|season(?:ed)? (?:salt|pepper)|freeze[- ]dried|top (?:sirloin|round)|mince (?:beef|pork|meat)|line[- ]caught)\b(?!.*(?:\.$|\d|\buntil\b))"#)
    private static let servings = Pattern(#"\b(?:serves|(?<!per\s)servings?|makes|yields?) ?[:\-–]? ?(?:about\s|around\s)?(\#(count))(?!\d|[.,/]\d|\s?[½¼¾⅓⅔]|\s(?:cups?|g|kg|ml|l|oz|ounces|lbs?|tbsps?|tablespoons|pints?|quarts?|lit(?:er|re)s?)\b)|\b(\#(count))\s?(?:servings|portionen|porciones|porzioni|por[cç][oõ]es|personas|personnes|personen|persone|pessoas)\b|\b(?:for|para|pour|für|per|rinde|rende|sirve)\s(\#(count))\s\#(RecipeWords.people)\b|(\d{1,2})\s?인분"#)
    private static let count = #"\d{1,3}(?:\s?(?:-|–|to)\s?\d{1,3})?"#
    private static let time = Pattern(#"\b(?:total time|ready in|done in|takes|in just|in under|cook time|prep time|time)\s*:?\s*(?:only\s*)?(\d+\s*(?:-\s*\d+\s*)?(?:min(?:ute)?s?|hrs?|hours?))\b|\b(\d+)\s*(?:-|\s)?min(?:ute)?s?\b(?=[^.\n]{0,20}\b(?:meal|recipe|dinner|lunch|breakfast|snack|dessert))|\b(?:dinner|lunch|breakfast|meal|ready|done|made|recipe|dessert|snack|on the table)\s+in\s+(?:just\s+|under\s+|only\s+|about\s+)?(\d+\s*(?:min(?:ute)?s?|hrs?|hours?))\b"#)
    private static let metaLine = Pattern(#"^(?:(?:serves|servings?|yield|makes|(?:prep|cook|total|preparation|cooking|chill|rest) time|calories|kcal)\b|(?:for|para|pour|für|per|rinde|rende|sirve)\s\#(count)\s\#(RecipeWords.people)\b)"#)

    private static func words(_ line: String) -> Int { line.split(separator: " ").count }

    public static func looksLikeIngredient(_ line: String) -> Bool {
        let clean = TextTools.removingEmoji(line)
        guard clean.count >= 2, clean.count <= 80, !TextTools.isTagLine(line) else { return false }
        if looseAmount.matches(clean) { return words(clean) <= 8 }
        if imperativeStart.matches(clean) || numberedStep.matches(clean) { return false }
        if otherNumber.matches(clean) || nutrition.matches(clean) { return false }
        if toTaste.matches(clean) { return words(clean) <= 7 }
        if quantityStart.matches(clean) { return unitWord.matches(clean) || words(clean) <= 6 }
        return koreanAmount.matches(clean)
    }

    static func looksLikeStep(_ line: String) -> Bool {
        let clean = TextTools.removingEmoji(line)
        guard clean.count >= 12, !TextTools.isTagLine(line) else { return false }
        if let groups = numberedStep.firstMatch(in: clean) { return !looksLikeIngredient(groups[2] ?? "") }
        // An imperative verb alone is weak evidence ("Brown butter cookies" is a title):
        // also require sentence punctuation or a sentence-length line.
        return imperativeStart.matches(clean) && !nounPhrase.matches(clean)
            && (clean.contains(where: { ".,!;".contains($0) }) || words(clean) >= 8)
    }

    /// Among ingredients, "bake at 350 for 20 mins" is a step even without a full stop.
    private static func continuesAsStep(_ line: String) -> Bool {
        if looksLikeStep(line) { return true }
        return words(line) >= 2 && (imperativeStart.matches(line) || otherImperative.matches(line)) && !nounPhrase.matches(line)
            && imperativeObject.matches(line)
    }

    /// How many lines are clearly food with an amount. "12 books" isn't.
    static func ingredientEvidence(in text: String) -> Int {
        lines(text).filter { line in
            line.isListed || (looksLikeIngredient(line.text) && isFood(line.text))
        }.count
    }

    private static func isFood(_ line: String) -> Bool {
        unitWord.matches(line) || koreanAmount.matches(line) || Aisle.guess(for: line) != .other
    }

    struct Line {
        /// As written, without its bullet.
        let raw: String
        /// Without emoji.
        let text: String
        var hasBullet = false
        /// Part of a list written in one sentence, so already known to be an ingredient.
        var isListed = false

        init(_ raw: String, hasBullet: Bool = false, isListed: Bool = false) {
            self.raw = raw
            text = TextTools.removingEmoji(raw)
            self.hasBullet = hasBullet
            self.isListed = isListed
        }
    }

    private static let cutOff = Pattern(#"\s?(?:\.\.\.|…)\s?(?:(?:see|read|show) )?(?:more|mehr|más|plus|altro|mais|더 ?보기)\s*$"#)
    private static let inlineBullet = Pattern(#"\s[•·▪●]\s"#)

    /// The caption's lines, with headings and lists that were written into a sentence on lines of their own.
    static func lines(_ caption: String) -> [Line] {
        let caption = cutOff.replacing(in: TextTools.calmed(caption), with: "…")
        return TextTools.rawLines(caption).flatMap { written -> [Line] in
            let line = TextTools.stripBullet(written)
            let hasBullet = line != written
            return headingInside.replacing(in: line, with: "\n").components(separatedBy: "\n").flatMap(numberedParts).flatMap { part -> [Line] in
                let part = TextTools.trimmed(part)
                let pieces = inlineBullet.replacing(in: part, with: "\n").components(separatedBy: "\n").map(TextTools.trimmed)
                if pieces.count >= 3, let last = pieces.last {
                    let (item, rest) = firstSentence(last)
                    let items = pieces.dropLast() + [item]
                    if items.filter(looksLikeIngredient).count >= 2 {
                        return items.map { Line($0, hasBullet: true) } + sentences(rest).map { Line($0) }
                    }
                }
                return listInSentence(part) ?? [Line(part, hasBullet: hasBullet)]
            }
        }.filter { !$0.text.isEmpty }
    }

    /// The one that starts a list: at the start of the line, or of a sentence.
    private static let firstNumber = Pattern(#"(?:^|[.!?:…]\s)\s*1[.)]\s+\p{L}"#)
    /// A word has to follow, so "2. 5 cups", "$1.50" and "8.30" aren't numbers of steps.
    private static let inlineNumber = Pattern(#"(?<!\S)(\d{1,2})[.)]\s+(?=\p{L})"#)

    /// "1. Fry it 2. Warm them 3. Serve", written on one line, one step to a line.
    private static func numberedParts(_ line: String) -> [String] {
        guard firstNumber.matches(line) else { return [line] }
        var next = 1
        let split = inlineNumber.replacing(in: line) { groups in
            guard let number = groups[0], groups[1].flatMap({ Int($0) }) == next else { return nil }
            next += 1
            return "\n" + number
        }
        return next > 2 ? split.components(separatedBy: "\n") : [line]
    }

    /// "Lazy dinner: 1 can tuna, 2 tbsp mayo, 1 tsp sriracha. That's it." → the name, three ingredients and the rest.
    private static func listInSentence(_ line: String) -> [Line]? {
        guard !isHeading(line), !numberedStep.matches(line) else { return nil }
        var list = line, name: String?
        let plain = TextTools.removingEmoji(line)
        if !quantityStart.matches(plain) || otherNumber.matches(plain) {
            guard let colon = line.range(of: ": "), line.distance(from: line.startIndex, to: colon.lowerBound) <= 80 else { return nil }
            name = String(line[..<colon.lowerBound])
            list = String(line[colon.upperBound...])
        }
        let (first, rest) = firstSentence(list)
        let items = splitInline(first)
        let measured = items.filter { quantityStart.matches($0) && $0.count <= 60 && isFood($0) }.count
        guard items.count >= 3, measured * 2 >= items.count, measured >= 2 else { return nil }
        return (name.map { [Line($0)] } ?? []) + items.map { Line($0, isListed: true) } + sentences(rest).map { Line($0) }
    }

    // MARK: Reading

    public static func parse(_ caption: String) -> RecipeDetails { read(caption).recipe }

    /// `leftOut` is what ended up in neither list, as written.
    private static func read(_ caption: String) -> (recipe: RecipeDetails, leftOut: [String]) {
        let caption = TextTools.calmed(caption)
        let lines = lines(caption).filter { !TextTools.isTagLine($0.raw) }
        // One block per heading or part of the dish.
        var blocks: [(hasHeading: Bool, items: [String])] = [(false, [])]
        var steps: [String] = []
        var leftOut: [String] = []

        enum Section { case none, ingredients, steps, stopped }
        var section = Section.none
        var sawHeader = false
        var lastIngredient = -1
        let hasBullets = lines.contains { $0.hasBullet }
        var count: Int { blocks.reduce(0) { $0 + $1.items.count } }

        func add(_ item: String, at index: Int) {
            let item = cleanIngredient(item)
            if !item.isEmpty { blocks[blocks.count - 1].items.append(item) }
            lastIngredient = index
        }

        for (index, current) in lines.enumerated() {
            let line = current.text
            let next = index + 1 < lines.count ? lines[index + 1] : nil
            if bareNumber.matches(line) { continue }
            if current.isListed {
                add(line, at: index)
                continue
            }

            if let groups = ingredientHeader.firstMatch(in: line) {
                // The title came before the heading, however much it looks like an amount.
                if !sawHeader, count == 1, lastIngredient == 0 { blocks = [(false, [])] }
                sawHeader = true
                blocks.append((true, []))
                if let rest = groups[1] ?? groups[2] ?? groups[3], !TextTools.trimmed(rest).isEmpty {
                    // "Ingredients: a, b, c. Toast the bread…": the list ends at the first sentence break.
                    let (list, after) = firstSentence(rest)
                    for item in splitInline(list) { add(item, at: index) }
                    steps += splitSentences(after)
                    section = .none
                } else {
                    section = .ingredients
                }
                continue
            }
            if let groups = stepsHeader.firstMatch(in: line), !numberedStep.matches(line) {
                section = .steps
                sawHeader = true
                if let rest = groups[1] ?? groups[2], !TextTools.trimmed(rest).isEmpty { steps += splitSentences(rest) }
                continue
            }
            if metaLine.matches(line) {
                if !servings.matches(line), !time.matches(line) { leftOut.append(current.raw) }
                continue
            }
            if nutrition.matches(line) {
                leftOut.append(current.raw)
                continue
            }
            if nutritionHeader.matches(line) ? section != .none || count > 0
                : section != .none && (sectionStop.matches(line) || CaptionCleaner.isCallToAction(line)) {
                section = .stopped
                leftOut.append(current.raw)
                continue
            }
            if section != .stopped, isGroupHeading(current, next: next, among: section == .ingredients && hasBullets, inSteps: section == .steps) {
                if section != .steps { blocks.append((false, [])) }
                leftOut.append(current.raw)
                continue
            }

            let numbered = numberedStep.firstMatch(in: line)
            let body = numbered?[2] ?? line
            switch section {
            case .ingredients:
                let isFirst = blocks[blocks.count - 1].items.isEmpty
                if looksLikeIngredient(body) {
                    add(body, at: index)
                } else if numbered != nil ? words(body) > 5 || continuesAsStep(body) || !(isFirst || lastWasNumbered(lines, index)) : continuesAsStep(line) {
                    // People forget the steps header: a numbered/imperative line ends the ingredient list.
                    section = .steps
                    steps.append(cleanStep(line))
                } else if line.count <= 100 || quantityStart.matches(line) {
                    add(body, at: index)
                } else {
                    leftOut.append(current.raw)
                }
            case .steps:
                // "What should I make next?"
                if line.hasSuffix("?") { leftOut.append(current.raw) } else { steps.append(cleanStep(line)) }
            case .none:
                if looksLikeIngredient(body), numbered == nil || unitWord.matches(body) {
                    add(body, at: index)
                } else if looksLikeStep(line) || (count >= 2 && continuesAsStep(line)) {
                    steps.append(cleanStep(line))
                } else if count >= 2, lastIngredient == index - 1, words(line) <= 5, !line.contains(where: { ".!?:".contains($0) }),
                          let next, looksLikeIngredient(next.text) || continuesAsStep(next.text) {
                    // "Ice", between "¾ cup oat milk" and "Shake it all".
                    add(line, at: index)
                } else {
                    leftOut.append(current.raw)
                }
            case .stopped:
                // A tip or "save this" in the middle: the numbers carry on after it.
                if let number = numbered?[1].flatMap({ Int($0) }), number == steps.count + 1 {
                    section = .steps
                    steps.append(cleanStep(line))
                } else {
                    leftOut.append(current.raw)
                }
            }
        }

        var ingredients = withoutRepeats(blocks)
        // Without headers, a lone imperative sentence in a vlog caption isn't a recipe.
        if !sawHeader, ingredients.count < 2 { ingredients = [] }
        if !sawHeader, ingredients.isEmpty, steps.count < 2 { steps = [] }

        // A single paragraph of instructions reads better as sentences.
        steps = steps.flatMap { step in
            step.components(separatedBy: ". ").count >= 3 || step.count > 160 ? splitSentences(step) : [step]
        }

        var details = RecipeDetails(ingredients: ingredients, steps: steps.filter { !$0.isEmpty && !CaptionCleaner.isCallToAction($0) })
        if let groups = servings.firstMatch(in: caption), let n = groups[1] ?? groups[2] ?? groups[3] ?? groups[4] {
            details.servings = "\(TextTools.trimmed(n)) servings"
        }
        if let groups = time.firstMatch(in: caption) {
            if let value = groups[1] ?? groups[3] {
                details.totalTime = normalizeTime(value)
            } else if let minutes = groups[2] {
                details.totalTime = "\(minutes) min"
            }
        }
        return (details, leftOut)
    }

    private static func lastWasNumbered(_ lines: [Line], _ index: Int) -> Bool {
        index > 0 && numberedStep.firstMatch(in: lines[index - 1].text).map { looksLikeIngredient($0[2] ?? "") || words($0[2] ?? "") <= 5 } == true
    }

    /// "Dough:", "For the sauce", "To serve": names a part of the dish and isn't something to buy.
    private static func isGroupHeading(_ line: Line, next: Line?, among bullets: Bool, inSteps: Bool) -> Bool {
        let text = line.text
        guard words(text) <= 6, !quantityStart.matches(text), !text.contains(","), !looksLikeStep(text) else { return false }
        if text.hasSuffix(":") { return true }
        guard !inSteps else { return false }
        if groupPhrase.matches(text) { return true }
        guard let next, !line.hasBullet else { return false }
        if groupWord.matches(text) { return next.hasBullet || quantityStart.matches(next.text) }
        // The only line without a bullet: "Beef", above "- 1 lb ribeye".
        return bullets && next.hasBullet && words(text) <= 4 && !looksLikeIngredient(text)
    }

    /// The same caption can arrive twice, from the share and from the page. But salt in the dough and salt
    /// in the filling are both needed, so only a whole repeated list is dropped.
    private static func withoutRepeats(_ blocks: [(hasHeading: Bool, items: [String])]) -> [String] {
        var kept: [[String]] = []
        var seen = Set<String>()
        for block in blocks {
            var inBlock = Set<String>()
            let items = block.items.filter { inBlock.insert($0.lowercased()).inserted }
            let isRepeat = items.count >= 2 && (kept.contains { $0 == items } || (block.hasHeading && inBlock.isSubset(of: seen)))
            if isRepeat { continue }
            kept.append(items)
            seen.formUnion(inBlock)
        }
        return kept.flatMap { $0 }
    }

    private static let scaleButtons = Pattern(#"(?:^|\s)(?:\d(?:/\d)?x\s*){2,}$"#)

    /// Splits a recipe someone gave us on purpose, so unlike a caption it doesn't have to prove it is one.
    /// Without a heading, everything from the first amount to the first instruction is an ingredient,
    /// which keeps "salt" and "chicken thighs". Nil when ingredients and steps couldn't be told apart.
    public static func split(_ text: String) -> (recipe: RecipeDetails, leftOut: [String])? {
        // Recipe sites put "1x 2x 3x" buttons beside the heading, and they get copied along.
        var lines = TextTools.lines(text).map { TextTools.trimmed(scaleButtons.replacing(in: $0, with: "")) }.filter { !$0.isEmpty }
        if !lines.contains(where: { ingredientHeader.matches($0) }) {
            let end = lines.firstIndex { stepsHeader.matches($0) && !numberedStep.matches($0) } ?? lines.endIndex
            let amounts = lines[..<end].indices.filter { looksLikeIngredient(lines[$0]) }
            if let first = amounts.first, amounts.count > 1 || end < lines.endIndex || lines[first...].contains(where: looksLikeStep) {
                lines.insert("Ingredients", at: first)
            }
        }
        let result = read(lines.joined(separator: "\n"))
        return result.recipe.isEmpty ? nil : result
    }

    /// Drops the number from a step, which is shown numbered anyway. Nil for a number on its own.
    static func withoutNumber(_ step: String) -> String? {
        if bareNumber.matches(step) { return nil }
        return numberedStep.firstMatch(in: step)?[2].map(TextTools.trimmed) ?? step
    }

    private static let leading = Pattern(#"^(?:[\d½¼¾⅓⅔⅛/.,\-\s]+|(?:or|to)\s+(?=[\d½¼¾⅓⅔⅛])|a (?:pinch|handful|dash|splash|few) of\s+|one\s|two\s|three\s|half\s)*"#)
    private static let units = Pattern(#"^(?:cups?|c\.|tbsps?|tablespoons?|tsps?|teaspoons?|grams?|g|kg|ml|l|oz|ounces?|lbs?|pounds?|cloves?|cans?|sticks?|slices?|pinch|dash|bunch|sprigs?|large|medium|small|whole|pieces?)\b\s*(?:of\s+)?"#)

    /// A readable stand-in title from the main ingredients: "Eggs, avocado & chili flakes".
    public static func dishName(from ingredients: [String]) -> String? {
        let names = ingredients.prefix(3).compactMap { raw -> String? in
            var name = leading.replacing(in: raw, with: "")
            name = units.replacing(in: name, with: "")
            name = name.components(separatedBy: ",").first ?? name
            name = TextTools.trimmed(name)
            return name.isEmpty ? nil : name.lowercased()
        }
        guard !names.isEmpty else { return nil }
        let joined: String
        if names.count == 1 { joined = names[0] }
        else { joined = names.dropLast().joined(separator: ", ") + " & " + names.last! }
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    private static func normalizeTime(_ value: String) -> String {
        var v = TextTools.trimmed(value).lowercased()
        v = Pattern(#"\s*min(?:ute)?s?"#).replacing(in: v, with: " min")
        v = Pattern(#"\s*(?:hrs?|hours?)"#).replacing(in: v, with: " hr")
        return TextTools.trimmed(v)
    }

    /// Ends with a comma-separated thing about the ingredient before it: "butter, melted".
    private static let preparation = Pattern(#"^(?:(?:finely|roughly|thinly|freshly|lightly|at) )?(?:softened|melted|chopped|minced|diced|sliced|grated|shredded|crushed|cubed|peeled|drained|rinsed|toasted|beaten|cooked|divided|optional|packed|halved|room temp(?:erature)?|to taste|cut into .*|for (?:serving|garnish|dusting|frying)|plus .*)$"#)

    /// "1,000 g flour, 1 stick butter, softened, salt" → three ingredients.
    private static func splitInline(_ text: String) -> [String] {
        var pieces = [""]
        var depth = 0
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            if character == "(" { depth += 1 } else if character == ")" { depth = max(0, depth - 1) }
            let isInNumber = character == "," && index > 0 && index + 1 < characters.count && characters[index - 1].isNumber && characters[index + 1].isNumber
            if character == ";" || (character == "," && depth == 0 && !isInNumber) { pieces.append("") } else { pieces[pieces.count - 1].append(character) }
        }
        var items: [String] = []
        for piece in pieces.map(cleanIngredient) where !piece.isEmpty {
            if !items.isEmpty, preparation.matches(piece) { items[items.count - 1] += ", " + piece } else { items.append(piece) }
        }
        return items
    }

    /// Not after "tbsp." and the like.
    private static let sentenceEnd = Pattern(#"(?<!\b(?:tbsp|tsp|oz|lb|lbs|pkg|pck|approx|c|no|ca|\d))([.!?])\s+"#)

    private static func sentences(_ text: String) -> [String] {
        sentenceEnd.replacing(in: text, with: "$1\n").components(separatedBy: "\n").map(TextTools.trimmed).filter { !$0.isEmpty }
    }

    private static func firstSentence(_ text: String) -> (first: String, rest: String) {
        let parts = sentences(text)
        guard let first = parts.first else { return ("", "") }
        return (first.trimmingCharacters(in: CharacterSet(charactersIn: ".!")), parts.dropFirst().joined(separator: " "))
    }

    private static func splitSentences(_ text: String) -> [String] {
        sentences(text)
            .filter { $0.count > 3 }
            .map { $0.last.map { ".!?…".contains($0) } == true ? $0 : $0 + "." }
    }

    private static func cleanIngredient(_ line: String) -> String {
        TextTools.trimmed(TextTools.removingHashtags(line)).trimmingCharacters(in: CharacterSet(charactersIn: ",; "))
    }

    private static func cleanStep(_ line: String) -> String {
        let text = TextTools.removingHashtags(line)
        if let groups = numberedStep.firstMatch(in: text), let body = groups[2] { return TextTools.trimmed(body) }
        return TextTools.trimmed(text)
    }
}
