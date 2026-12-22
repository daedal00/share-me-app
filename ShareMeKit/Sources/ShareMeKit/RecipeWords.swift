/// Words the recipe rules look for, in the languages captions often come in. Written as pattern fragments.
enum RecipeWords {
    static let ingredientHeadings = #"ingredients?|what you(?:['’]?ll)? need|you['’]?ll need|shopping list|ingredientes|ingr[eé]dients|zutaten|du brauchst|ingredienti|재료|준비물"#
    static let stepHeadings = #"instructions?|method|directions?|steps?|how to make(?: it| this)?|preparation|recipe steps|(?:modo de )?preparaci[oó]n|elaboraci[oó]n|pasos|instrucciones|pr[eé]paration|[eé]tapes|zubereitung|so geht['’]?s|anleitung|procedimento|procedimiento|preparazione|modo de (?:preparo|fazer)|preparo|prepara[cç][aã]o|만드는\s?(?:법|방법|순서)|조리\s?(?:법|방법|순서)"#

    static let units = #"cups?|c\.?|tbsps?|tablespoons?|tsps?|teaspoons?|grams?|g|kg|ml|cl|dl|l|lit(?:er|re)s?|oz|ounces?|lbs?|pounds?|pints?|quarts?|cloves?|cans?|tins?|jars?|sticks?|slices?|pinch(?:es)?|dash(?:es)?|handfuls?|bunch(?:es)?|sprigs?|stalks?|heads?|shots?|large|medium|small|whole|pieces?|packets?|scoops?|blocks?"#
        // Spanish, French, German, Italian, Portuguese
        + #"|tazas?|cucharad(?:it)?as?|cdas?|cditas?|dientes?|pizcas?|cuill[eè]res?|gousses?|sachets?|pinc[eé]es?|verres?|EL|TL|Prisen?|Pck|Päckchen|Zehen?|Bund|Becher|cucchiai(?:o|no|ni)?|spicchi(?:o)?|bicchier[ei]|pizzico|x[ií]caras?|colher(?:es)?|dentes?|copos?|pitadas?"#
    /// Korean puts the amount after the name: "고추장 1작은술".
    static let koreanAmount = #"(?:\d{1,4}(?:[./]\d{1,3})?|[½¼¾⅓⅔]|반|한|두|세)\s?(?:큰\s?술|작은\s?술|스푼|숟갈|컵|공기|개|알|쪽|줌|꼬집|모|대|장|봉지?|캔|단|마리|g|kg|ml|L)(?:\s?\([^)]{0,20}\))?$"#

    static let people = #"(?:people|personas?|personnes?|personen|persone|pessoas?|porciones|portions?|portionen|porzioni|por[cç][oõ]es|servings?)"#
}
