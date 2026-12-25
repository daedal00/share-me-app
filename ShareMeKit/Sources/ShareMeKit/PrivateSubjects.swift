import Foundation

/// Health, pregnancy, beliefs, politics, sexuality and money trouble. The app never makes a collection about these by
/// itself: its name could be read by whoever looks at the screen. People can still make one.
enum PrivateSubjects {
    static func isIn(_ text: Words, category: ItemCategory = .idea) -> Bool {
        let joined = " \(text.words.joined(separator: " ")) "
        // A mosque somewhere to go says where they're going, not what they believe.
        let isSomewhereToGo = category == .place || category == .trip
        return text.mentionsPrEP || spoken.contains { joined.contains(" \($0)") } || short.contains { joined.contains(" \($0) ") && !($0 == "porn" && saysFoodPorn(joined)) }
            || saysMassTimes(joined)
            || korean.contains { joined.contains($0) } || text.tags.contains(where: isTag)
            || !isSomewhereToGo && worship.contains { place in joined.contains(" \(place)") || text.tags.contains { $0.contains(place) } }
    }

    /// One field of a save.
    static func isIn(field text: String, category: ItemCategory) -> Bool {
        // What `Words` doesn't look at can't be said to be fine.
        guard text.count <= Words.maximumText else { return true }
        // Without the "@", or `Words` would leave a mentioned account out.
        return isIn(Words(text.replacingOccurrences(of: "@", with: " ")), category: category)
    }

    /// A name with nothing between its words, such as "debtfreejourney", is read as a hashtag is.
    static func isInName(_ name: String) -> Bool { Words.split(name).contains(where: isTag) }

    private static let worship = ["mosque", "masjid", "mezquita"]

    /// "Food porn" is how people say that something looks good.
    private static func saysFoodPorn(_ joined: String) -> Bool {
        joined.components(separatedBy: " porn ").dropLast().allSatisfy { before in ["food", "car", "cake", "dessert", "cabin"].contains { before.hasSuffix(" \($0)") } }
    }

    /// When a church is open, not "mass times acceleration".
    private static func saysMassTimes(_ joined: String) -> Bool {
        joined.components(separatedBy: " mass time ").dropFirst().contains { after in !["acceleration", "velocity", "speed", "gravity", "height", "the "].contains { after.hasPrefix($0) } }
    }

    static func isTag(_ tag: String) -> Bool {
        short.contains(tag) || starts.contains { tag.hasPrefix($0) } || joinedStems.contains { tag.contains($0) } || korean.contains { tag.contains($0) }
    }

    /// Whole words only, because longer ones that start the same mean something else.
    private static let short: Set<String> = ["ttc", "ivf", "iui", "adhd", "ptsd", "ocd", "pcos", "hiv", "std", "sti", "aa", "bpd", "tdah", "sop", "lgbt", "lgbtq",
                                             "lgbtqia", "gay", "gays", "queer", "bi", "trans", "ftm", "mtf", "debt", "debts", "deuda", "deudas", "god", "dios", "allah", "quran", "coran",
                                             "bible", "biblia", "torah", "islam", "faith", "fe", "pray", "sober", "cancer", "autism", "vote", "bump",
                                             "hrt", "herpe", "herpes", "ictus", "ictu",
                                             "lupus", "lupu", "vih", "sida", "h i v", "a a", "porn", "porno", "sexo", "gravida", "enceinte", "demencia"]
    /// The start of a word or phrase. In a tag, anywhere.
    private static let spoken = split("""
    pregnan, postpartum, fertility, infertil, miscarr, trimester, prenatal, breastfeed, baby bump, conceive, embaraz, fertilidad, posparto, lactancia, aborto, abortion,
    depress, depresion, anxiety, ansiedad, bipolar, therapy, terapia, trauma, suicid, self harm, autolesion, mental health, salud mental, eating disorder, anorexi, bulimi,
    trastorno, chronic illness, chronic pain, enfermedad, diabet, chemo, quimio, tumor, epilep, endometri, menopaus, autistic, autismo, diagnos, symptom, sintoma, antidepress,
    weight loss, lose weight, perder peso, bajar de peso, adelgazar, ozempic, wegovy, semaglutid, sobriety, alcoholi, addiction, adiccion, rehab, disabilit, discapacidad,
    christian, cristian, jesus, catholic, catolic, muslim, musulman, islamic, ramadan, hijab, jewish, judaism, judio, hindu, buddhis, budis, prayer, oracion, scripture, devotional, church, iglesia, atheis, bible verse, god is, dios es,
    lesbian, bisexual, transgender, transexual, nonbinary, no binari, pride month, orgullo gay, coming out, trans woman, trans man, trans rights, trans joy, trans life, sexuality, sexualidad, sexual,
    debt free, debt payoff, get out of debt, bankrupt, bancarrota, salir de deudas, loan forgiveness, payday loan, eviction, desahucio, unemploy, desemple, food stamps,
    herpes simplex, genital herpes, truvada, descovy, hormone replacement, panic attack, panic disorder, ataque de panico, dysmorphi, dismorfi,
    had a stroke, after a stroke, suffered a stroke, mini stroke, ischemic stroke, stroke survivor, stroke recovery, stroke rehab, sign of a stroke, stroke warning, derrame cerebral,
    rosary, rosarie,
    psychiatr, psycholog, psiquiatr, psicolog, oncolog, mammogra, mamograf, schizophren, esquizofren, dementia, alzheimer, parkinson, dialys, dialisi, crohn, methadone, metadona,
    hospice, drug detox, alcohol detox, opioid detox, medical detox, detox center, detox centre, detox clinic, detox facility,
    planned parenthood, plan b pill, plan b one step, take plan b, morning after pill, birth control, egg freezing, freeze my egg, sperm donor, surrogacy, surrogate mother, surrogate mom,
    stillbirth, stillborn, vasectom, gravidez, schwanger,
    viagra, erectile, sex shop, sex toy, pornograph, pornhub, onlyfan, grindr, fetish, bdsm, lingerie, escort service, escort agency, escort girl, call girl, strip club, drag show, top surgery,
    synagogue, sinagoga, sunday mass, holy mass, latin mass, mass schedule, loan shark, food bank, bailiff, deportation, deported, deportacion, immigration lawyer, custody lawyer,
    divorc, domestic violence, violencia domestica, undocumented, indocumentad, asylum, republican, democrat, socialis, conservativ, election, eleccion
    """)
    /// These also end harmless words: decoración, selection.
    private static let onlyAtStart: Set<String> = ["oracion", "election", "eleccion"]
    private static let joinedStems = spoken.filter { !onlyAtStart.contains($0) }.map { $0.replacingOccurrences(of: " ", with: "") }
    private static let starts = onlyAtStart.union(["ttc", "ivf", "adhd", "ptsd", "pcos", "tdah", "lgbt", "gay", "queer", "debt", "deuda", "islam", "quran", "coran", "bible", "biblia", "cancer", "autism", "vote", "sober", "herpes"])
    private static let korean = split("""
    임신, 임산부, 출산, 난임, 시험관, 산후, 모유수유, 태교, 유산, 우울, 불안장애, 공황, 정신과, 심리상담, 자해, 자살, 암투병, 항암, 당뇨, 갱년기, 투병, 다이어트, 체중감량, 섭식장애,
    교회, 성경, 예수, 하나님, 기독교, 천주교, 성당, 불교, 이슬람, 기도문, 찬양, 동성애, 퀴어, 게이, 레즈비언, 트랜스젠더, 성소수자, 빚, 대출, 파산, 신용불량, 개인회생, 이혼, 선거, 정치, 뇌졸중, 뇌경색, 산부인과, 정신건강, 성인용품
    """)

    private static func split(_ list: String) -> [String] { list.split { $0 == "," || $0.isNewline }.map { TextTools.trimmed(String($0)) }.filter { !$0.isEmpty } }
}
