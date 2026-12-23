import Foundation

/// Health, pregnancy, beliefs, politics, sexuality and money trouble. The app never makes a collection about these by
/// itself: its name could be read by whoever looks at the screen. People can still make one.
enum PrivateSubjects {
    static func isIn(_ text: Words) -> Bool {
        let joined = " \(text.words.joined(separator: " ")) "
        return spoken.contains { joined.contains(" \($0)") } || short.contains { joined.contains(" \($0) ") }
            || korean.contains { joined.contains($0) } || text.tags.contains(where: isTag)
    }

    static func isTag(_ tag: String) -> Bool {
        short.contains(tag) || starts.contains { tag.hasPrefix($0) } || joinedStems.contains { tag.contains($0) } || korean.contains { tag.contains($0) }
    }

    /// Whole words only, because longer ones that start the same mean something else.
    private static let short: Set<String> = ["ttc", "ivf", "iui", "adhd", "ptsd", "ocd", "pcos", "hiv", "std", "sti", "aa", "bpd", "tdah", "sop", "lgbt", "lgbtq",
                                             "lgbtqia", "gay", "gays", "queer", "bi", "trans", "ftm", "mtf", "debt", "debts", "deuda", "deudas", "god", "dios", "allah", "quran", "coran",
                                             "bible", "biblia", "torah", "islam", "faith", "fe", "pray", "sober", "cancer", "autism", "vote", "bump"]
    /// The start of a word or phrase. In a tag, anywhere.
    private static let spoken = split("""
    pregnan, postpartum, fertility, infertil, miscarr, trimester, prenatal, breastfeed, baby bump, conceive, embaraz, fertilidad, posparto, lactancia, aborto, abortion,
    depress, depresion, anxiety, ansiedad, bipolar, therapy, terapia, trauma, suicid, self harm, autolesion, mental health, salud mental, eating disorder, anorexi, bulimi,
    trastorno, chronic illness, chronic pain, enfermedad, diabet, chemo, quimio, tumor, epilep, endometri, menopaus, autistic, autismo, diagnos, symptom, sintoma, antidepress,
    weight loss, lose weight, perder peso, bajar de peso, adelgazar, ozempic, wegovy, semaglutid, sobriety, alcoholi, addiction, adiccion, rehab, disabilit, discapacidad,
    christian, cristian, jesus, catholic, catolic, muslim, musulman, islamic, ramadan, hijab, jewish, judaism, judio, hindu, buddhis, budis, prayer, oracion, scripture, devotional, church, iglesia, atheis, bible verse, god is, dios es,
    lesbian, bisexual, transgender, transexual, nonbinary, no binari, pride month, orgullo gay, coming out, trans woman, trans man, trans rights, trans joy, trans life, sexuality, sexualidad, sexual,
    debt free, debt payoff, get out of debt, bankrupt, bancarrota, salir de deudas, loan forgiveness, payday loan, eviction, desahucio, unemploy, desemple, food stamps,
    divorc, domestic violence, violencia domestica, undocumented, indocumentad, asylum, republican, democrat, socialis, conservativ, election, eleccion
    """)
    /// These also end harmless words: decoración, selection.
    private static let onlyAtStart: Set<String> = ["oracion", "election", "eleccion"]
    private static let joinedStems = spoken.filter { !onlyAtStart.contains($0) }.map { $0.replacingOccurrences(of: " ", with: "") }
    private static let starts = onlyAtStart.union(["ttc", "ivf", "adhd", "ptsd", "pcos", "tdah", "lgbt", "gay", "queer", "debt", "deuda", "islam", "quran", "coran", "bible", "biblia", "cancer", "autism", "vote", "sober"])
    private static let korean = split("""
    임신, 임산부, 출산, 난임, 시험관, 산후, 모유수유, 태교, 유산, 우울, 불안장애, 공황, 정신과, 심리상담, 자해, 자살, 암투병, 항암, 당뇨, 갱년기, 투병, 다이어트, 체중감량, 섭식장애,
    교회, 성경, 예수, 하나님, 기독교, 천주교, 성당, 불교, 이슬람, 기도문, 찬양, 동성애, 퀴어, 게이, 레즈비언, 트랜스젠더, 성소수자, 빚, 대출, 파산, 신용불량, 개인회생, 이혼, 선거, 정치
    """)

    private static func split(_ list: String) -> [String] { list.split { $0 == "," || $0.isNewline }.map { TextTools.trimmed(String($0)) }.filter { !$0.isEmpty } }
}
