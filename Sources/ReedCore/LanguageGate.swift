import Foundation
import NaturalLanguage

/// Result of the local Language Gate.
public enum GateDecision: Equatable, Sendable {
    case allow(LanguageKind)
    case suppress(SuppressionReason)

    public var isAllowed: Bool {
        if case .allow = self { return true }
        return false
    }
}

public enum LanguageKind: String, Equatable, Sendable {
    case polish
    case codeSwitchedPolish
}

public enum SuppressionReason: String, Equatable, Sendable {
    case empty
    case tooShort
    case tooLong
    case pureEnglish
    case pureUkrainian
    case code
    case noPolishSignal
}

/// Local, deterministic filter that decides whether text is worth sending to the model.
/// Pure English, pure Ukrainian, code, and very short fragments never leave the Mac.
public enum LanguageGate {
    public static let maxCharacters = 4_000

    private static let polishDiacritics: Set<Character> = Set("ąćęłńóśźż")
    private static let polishDiacriticScalars: Set<Unicode.Scalar> = Set("ąćęłńóśźżĄĆĘŁŃÓŚŹŻ".unicodeScalars)

    private static let polishVocabulary: Set<String> = Set(
        """
        aby ale albo albo aczkolwiek ażeby bardzo bez będzie będę będziesz będziemy będą będziemy
        blisko bowiem bo bądź chcę chce chcieć chociaż choć chyba ci ciebie cię co coś cóż
        cicho ciemno ciepło czas czasu czasami czasem często czy czytam czyta czytać
        dać dam daje daleko dla dlaczego dlatego długi długa długie dni dnia do dobre dobry dobra dobre dobrego dobranoc dobrze dom domu drzewo drzewa dużo duży duża duże dzięki dziękuję
        gdy gdyby gdyż gdzie go głośno gorąco gwiazda
        i idę idzie ich iż inny inna inne
        ja jadę je jechać jedzie jego jej jem jest jestem jesteś jesteśmy jesteście jeśli jeść jutro już
        każdy każda każde kiedy kilka kim kto którą które którego której któregoś którym który których którymi ku
        lata lat lecz lub lubi lubią lubić lubię lubimy lubicie kawa kawę kawy kawie herbata herbatę herbaty ludzi ludzie
        ma macie mają mam masz mało miał miała miało mieć miesiąc miesiąca mi miasto miasta mnie mną mniej móc mogę może można mój moja moje mojego moim my myślę myśleć
        na nad nam nami naprawdę napisać nas nasz nasza nasze naszego naturze naturalnie nawet nic nie niech niego niej nią nigdy nim nimi nisko niski niska niskie no nocą nowy nowa nowe
        o ob obok około ona one oni ono oraz oprócz otóż
        pa pewnie pić piję pije pismo pisać piszę pies psa po pod podczas pojechać pokazać polska polski polskie polskiego pomoc pomocy pomóc pomogę pomaga pomagać pomiędzy ponieważ poniżej ponad potem powiedzieć powiedział powyżej prawda prawdy prawdę praca prace pracy pracę proszę przeciw przed przez przepraszam przy przeczytać herbata herbatę herbaty pada padać padnie spadać spaść
        rano robić robię rzadko rzecz rzeczy
        sam sama samo samochód auto są się siedzieć skoro słowo słowa słyszeć słyszę słyszy słońce szybko szybki szybka szybkie stać stoję stoi stary stara stare świat świata
        ta tak taki taka takie także tam tamta tamto te tego tej teraz ten tylko tym tych tę to tobie tobą tutaj trudno trudny trudna trudne twój twoja twoje ty tydzień tygodnia
        u usłyszeć usłyszeć
        w wam wami ważny ważna ważne was wasz wasza wasze wam wbrew wcale wczoraj we według wiedzieć wiem wiesz więcej widzieć widzę widzi witam witaj woda wody wolny wolna wolne wolno wszystko wszyscy wszędzie wziąć
        za zatem zawsze zaś zbyt ze zeszłego zima zimno zobaczyć zrobić zrobił zrobię zły zła złe źle
        żaden żadna żadne żeby
        biura biurze biuro chleb chleba dzisiaj jeszcze kupić kupiłem kupiła kupiłam kupili
        muszę musisz musi musimy musicie muszą pomysł pomysłu poszedł poszła poszło poszli poszłem
        potrzebuję potrzebuje potrzebujesz potrzebują raport raportu sklep sklepu sklepie
        spotkanie spotkania zrób zróbmy zróbcie
        """
        .split(whereSeparator: \.isWhitespace)
        .map(String.init)
    )

    private static let extraEnglishVocabulary: Set<String> = Set(
        """
        one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million zero dam auto pies us shall may might must need needs needed want wants wanted will whose who's stuff thing things something anything nothing everything someone anyone everyone nobody somebody anybody everybody today tomorrow tonight morning afternoon evening night week weeks weekend month months year years day days hour hours minute minutes time times people person world home house office store shop food water coffee tea car book books phone computer friend friends family company business customer product service question answer problem problems solution idea ideas example way reason result results case cases part number numbers group point fact facts information news document documents docs sheet slide deck note notes list step steps process system systems check checks checked checking send sends sent sending see sees saw seen use uses used using show shows showed shown share shares shared support supports supported remember remembers recommend recommends choose chooses chose click clicks clicked prepare prepares prepared finish finishes finished wait waits waited stay stays stayed launch launches launched install installs installed connect connects connected download downloads downloaded upload uploads uploaded verify verifies verified confirm confirms confirmed discuss discusses discussed decide decides decided explain explains explained describe describes described deliver delivers delivered remove removes removed replace replaces replaced rename renames renamed submit submits submitted publish publishes published manage manages managed handle handles handled listen listens listened pass passes passed pick picks picked compare compares compared ensure ensures ensured require requires required respond responds responded reply replies replied resolve resolves resolved return returns returned schedule schedules scheduled sign signs signed suggest suggests suggested follow follows followed laptop laptops ship ships shipped shipping okay ok yes yeah lot lots kind sort bit maybe probably actually especially usually simply fairly pretty quite rather almost enough either neither both each every all some any many much more most few less least other another same different new old good bad great nice fine sure ready done open closed start end stop go goes going went gone come comes coming came get gets getting got gotten give gives giving gave take takes taking took make makes making made know knows knowing knew known think thinks thinking thought want wants wanting wanted need needs needing needed like likes liking liked love loves loved look looks looking looked find finds finding found tell tells telling told ask asks asking asked try tries trying tried work works working worked call calls calling called help helps helping helped talk talks talking talked turn turns turning turned move moves moving moved live lives living lived believe believes believing believed hold holds holding held bring brings bringing brought happen happens happening happened write writes writing wrote provide provides providing provided sit sits sitting sat stand stands standing stood lose loses losing lost pay pays paying paid meet meets meeting met include includes including included continue continues continuing continued set sets setting learn learns learning learned change changes changing changed lead leads leading led understand understands understanding understood watch watches watching watched follow follows following followed stop stops stopping stopped speak speaks speaking spoke read reads reading allow allows allowing allowed add adds adding added spend spends spending spent grow grows growing grew
        """
        .split(whereSeparator: \.isWhitespace)
        .map(String.init)
    )

    private static let englishFunctionWords: Set<String> = Set(
        """
        a about above after again against all also although am an and any are as at because been before being below between both but by can cannot could did do does doing down during each either else even ever every few for from further had has have having he her here hers herself him himself his how however i if in into is it its itself just least less let like many may me might more most much must my myself near nearly neither never next no nor not nothing now of off often on once one only or other our ours ourselves out over own past per perhaps plus rather really same shall she should since so some still such than that the their theirs them themselves then there therefore these they this those though through thus to too toward towards under unless until up upon us very via was we well were what whatever when where whereas wherever whether which while who whoever whom whose why will with within without would yet you your yours yourself yourselves
        aren't can't couldn't didn't doesn't don't hadn't hasn't haven't he'd he'll he's here's how's i'd i'll i'm i've isn't it's let's mustn't shan't she'd she'll she's shouldn't that's there's they'd they'll they're they've wasn't we'd we'll we're we've weren't what's when's where's who's why's won't wouldn't you'd you'll you're you've
        """
        .split(whereSeparator: \.isWhitespace)
        .map(String.init)
    )

    private static let polishFunctionWords: Set<String> = Set(
        """
        aby ale albo bardzo bez bo bowiem być chcę chociaż choć chyba ci ciebie cię co coś cóż czy dla dlaczego dlatego do dobrze dokąd dopóki dzięki gdy gdyby gdzie gdziekolwiek gdyż go i ich idę idzie iż jak jakby jaki jaka jakie jako ja jednak jego jej jest jestem jesteś jesteśmy jeszcze jeśli już jutro każdy każda każde kiedy kilka kim kto którą które którego której którym który których którymi ku lecz lub lubi mam mamy masz mają ma może można mój moja moje na nad nam nami nas nasz nasza nasze nawet nic nie niech niego niej nigdy nim nimi niż no o ob obok od około ona one oni ono oraz oprócz otóż po pod podczas pomiędzy ponieważ potem przed przez przy się są sam sama samo skoro ta tak taki taka takie także tam te tego tej teraz ten tylko tym tych tę to tobie tobą tutaj u w wam wami was wasz wasza wasze wczoraj we według wiem wiesz więcej więc wszystko wtedy z za zatem zawsze ze że żeby żaden żadna żadne dzisiaj dziś
        """
        .split(whereSeparator: \.isWhitespace)
        .map(String.init)
    )

    private static let singleLetterPolishWords: Set<String> = ["w", "z"]

    private static let englishGateVocabulary: Set<String> = englishVocabulary
        .union(extraEnglishVocabulary)
        .union(englishFunctionWords)

    private static let foldedPolishVocabulary: Set<String> = Set(
        polishVocabulary.map { PolishTextNormalizer.fold($0) }.filter { $0.count >= 2 }
    )

    private static let foldedEnglishGateVocabulary: Set<String> = Set(
        englishGateVocabulary.map { PolishTextNormalizer.fold($0) }
    )

    private static let englishVocabulary: Set<String> = Set(
        """
        a about above after again against all am an and any are aren't as at be because been before being below between both but by can can't cannot could couldn't did didn't do does doesn't doing don't down during each few for from further had hadn't has hasn't have haven't having he he'd he'll he's her here here's hers herself him himself his how how's i i'd i'll i'm i've if in into is isn't it it's its itself just let's like me more most mustn't my myself no nor not of off on once only or other ought our ours ourselves out over own same shan't she she'd she'll she's should shouldn't so some such than that that's the their theirs them themselves then there there's these they they'd they'll they're they've this those through to too under until up very was wasn't we we'd we'll we're we've were weren't what what's when when's where where's which while who who's whom why why's with won't would wouldn't you you'd you'll you're you've your yours yourself yourselves
        review reviews reviewed reviewing approve approves approved approving merge merges merged merging branch branches commit commits committed committing push pushes pulled pull request requests issue issues ticket tickets sprint sprints meeting meetings deadline deadlines task tasks feature features bug bugs fix fixes fixed deploy deploys deployed release releases build builds test tests testing code codes file files update updates updated change changes changed create creates created delete deletes deleted project projects client clients user users team teams plan plans call calls email emails mail message messages feedback workshop workshops report reports dashboard dashboards design designs mockup mockups wireframe wireframes landing page pages website websites app apps api apis endpoint endpoints backend frontend database databases server servers cloud login logins password passwords token tokens key keys script scripts function functions method methods class classes component components view views model models data string strings array arrays object objects error errors warning warnings story stories backlog epic epics scope timeline milestone milestones estimate estimates estimation status progress blocker blockers
        please thanks thank hello hi hey good great nice awesome cool perfect done ready open close save start stop run running work works working need needs needed want wants wanted know knows known think thinks thought make makes made take takes took give gives gave look looks looked find finds found tell tells told ask asks asked try tries tried leave leaves left feel feels felt become becomes became put puts mean means meant keep keeps kept let lets begin begins began seem seems seemed help helps helped talk talks talked turn turns turned move moves moved live lives lived believe believes believed hold holds held bring brings brought happen happens happened write writes wrote provide provides provided sit sits sat stand stands stood lose loses lost pay pays paid meet meets met include includes included continue continues continued set sets learn learns learned change lead leads led understand understands understood watch watches watched follow follows followed stop stops stopped speak speaks spoke read reads allow allows allowed add adds added spend spends spent grow grows grew
        """
        .split(whereSeparator: \.isWhitespace)
        .map(String.init)
    )

    private static let foldedPolishFunctionWords: Set<String> = Set(
        polishFunctionWords.map { PolishTextNormalizer.fold($0) }
    )

    public static func evaluate(_ text: String) -> GateDecision {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .suppress(.empty) }
        if trimmed.utf16.count > maxCharacters { return .suppress(.tooLong) }

        let letterCount = trimmed.reduce(into: 0) { count, character in
            if character.isLetter { count += 1 }
        }
        guard letterCount >= 3 else { return .suppress(.tooShort) }

        if looksLikeCode(trimmed) { return .suppress(.code) }

        let tokens = words(in: trimmed)
        guard !tokens.isEmpty else { return .suppress(.noPolishSignal) }

        let profile = tokenProfile(for: tokens)
        let signals = recognizerSignals(for: trimmed)
        let polishCount = profile.polishTokens.count
        let englishCount = profile.englishTokens.count
        let cyrillicCount = profile.cyrillicTokens.count
        let polishDominant = signals.dominant == .polish
        let englishDominant = signals.dominant == .english

        if polishCount == 0 {
            let hasCyrillic = !profile.cyrillicTokens.isEmpty
            let cyrillicDominates =
                hasCyrillic
                && (cyrillicCount >= max(1, profile.latinTokens.count) || signals.dominant == .ukrainian)
            if cyrillicDominates { return .suppress(.pureUkrainian) }
            if englishCount > 0 || englishDominant { return .suppress(.pureEnglish) }
            if hasCyrillic { return .suppress(.pureUkrainian) }
            if polishDominant && signals.polishConfidence >= 0.5 { return .allow(.polish) }
            return .suppress(.noPolishSignal)
        }

        let totalTokenCount = max(1, polishCount + englishCount + cyrillicCount)
        let cyrillicShare = Double(cyrillicCount) / Double(totalTokenCount)
        if cyrillicCount > 0 && (cyrillicCount >= polishCount || cyrillicShare >= 0.4) {
            return .suppress(.pureUkrainian)
        }

        var polishScore = Double(polishCount)
        polishScore += 0.5 * Double(profile.polishLexicalCount)
        polishScore += 0.5 * Double(profile.polishFunctionCount)
        polishScore += 0.5 * Double(profile.polishDiacriticCount)
        let englishScore = Double(englishCount) + Double(profile.englishFunctionCount)

        if englishCount > 0 {
            if polishCount < 2 || englishScore > polishScore {
                return .suppress(.pureEnglish)
            }
            if englishScore == polishScore,
                englishDominant,
                signals.englishConfidence >= 0.6,
                profile.englishFunctionCount > 0
            {
                return .suppress(.pureEnglish)
            }
        }

        if polishCount <= 1 && englishDominant && signals.englishConfidence >= 0.6 {
            return .suppress(.pureEnglish)
        }

        if let dominant = signals.dominant,
            dominant != .polish,
            dominant != .english,
            dominant != .ukrainian,
            polishCount <= 1
        {
            return .suppress(.noPolishSignal)
        }

        if cyrillicCount > 0 || englishCount > 0 {
            return .allow(.codeSwitchedPolish)
        }
        return .allow(.polish)
    }

    private struct TokenProfile {
        let polishTokens: [String]
        let englishTokens: [String]
        let cyrillicTokens: [String]
        let latinTokens: [String]
        let polishLexicalCount: Int
        let polishFunctionCount: Int
        let polishDiacriticCount: Int
        let englishFunctionCount: Int
    }

    private struct LanguageSignals {
        let dominant: NLLanguage?
        let polishConfidence: Double
        let englishConfidence: Double
    }

    private static func tokenProfile(for tokens: [String]) -> TokenProfile {
        var polishTokens: [String] = []
        var englishTokens: [String] = []
        var cyrillicTokens: [String] = []
        var latinTokens: [String] = []
        var polishLexicalCount = 0
        var polishFunctionCount = 0
        var polishDiacriticCount = 0
        var englishFunctionCount = 0

        for token in tokens {
            if isCyrillicToken(token) {
                cyrillicTokens.append(token)
                continue
            }
            latinTokens.append(token)

            let folded = PolishTextNormalizer.fold(token)
            let hasPolishDiacritic = containsPolishDiacritic(token)
            let inPolishLexicon =
                polishVocabulary.contains(token)
                || foldedPolishVocabulary.contains(folded)
                || singleLetterPolishWords.contains(token)
            let inEnglishLexicon =
                englishGateVocabulary.contains(token)
                || foldedEnglishGateVocabulary.contains(folded)
            let isPolishToken = hasPolishDiacritic || (inPolishLexicon && !inEnglishLexicon)

            if isPolishToken {
                polishTokens.append(token)
                if inPolishLexicon { polishLexicalCount += 1 }
                if singleLetterPolishWords.contains(token) || foldedPolishFunctionWords.contains(folded) {
                    polishFunctionCount += 1
                }
                if hasPolishDiacritic { polishDiacriticCount += 1 }
            } else if inEnglishLexicon && !inPolishLexicon {
                englishTokens.append(token)
                if englishFunctionWords.contains(token) { englishFunctionCount += 1 }
            }
        }

        return TokenProfile(
            polishTokens: polishTokens,
            englishTokens: englishTokens,
            cyrillicTokens: cyrillicTokens,
            latinTokens: latinTokens,
            polishLexicalCount: polishLexicalCount,
            polishFunctionCount: polishFunctionCount,
            polishDiacriticCount: polishDiacriticCount,
            englishFunctionCount: englishFunctionCount
        )
    }

    private static func recognizerSignals(for text: String) -> LanguageSignals {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 6)
        return LanguageSignals(
            dominant: recognizer.dominantLanguage,
            polishConfidence: hypotheses[.polish] ?? 0,
            englishConfidence: hypotheses[.english] ?? 0
        )
    }

    public static func containsPolishDiacritic(_ text: String) -> Bool {
        text.unicodeScalars.contains { polishDiacriticScalars.contains($0) }
    }

    public static func isEnglishLoanword(_ token: String) -> Bool {
        let lowered = token.lowercased(with: Locale(identifier: "pl_PL"))
        return englishVocabulary.contains(lowered) && !polishVocabulary.contains(lowered)
    }

    public static func isLoanwordLike(_ token: String) -> Bool {
        isCyrillicToken(token) || isEnglishLoanword(token)
    }

    /// Conservative code detector tuned for short everyday writing fields.
    public static func looksLikeCode(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.hasPrefix("```") || trimmed.contains("```") { return true }
        if trimmed.range(of: #"(?i)^[a-z][a-z0-9+.-]*://\S+$"#, options: .regularExpression) != nil {
            return true
        }

        let patterns = [
            #"(?m)^\s*(let|var|const|func|def|class|struct|enum|import|return|if|else|for|while|switch|case|SELECT|INSERT|UPDATE|DELETE|CREATE|function|public|private|static|package|using)\b[^\n]*[=({;:]"#,
            #"(?m)^\s*(//|/\*|\*|#include|#import|#!/|--\s)"#,
            #"</?[A-Za-z][A-Za-z0-9-]*(\s[^>]*)?/?>"#,
            #"=>|->|::|==|!=|&&|\|\||<=|>=|\+\+|--|\+=|-=|\*=|/=|:=|\?\."#,
            #"\b[A-Za-z_][A-Za-z0-9_]*\s*\([^)\n]*\)\s*\{"#,
            #"(?m)^\s*(npm|yarn|pnpm|git|sudo|docker|kubectl|curl|brew|cd|ls|mkdir|rm|cp|mv)\s+\S"#,
            #"(?m)^\s*\$ \S"#,
            #"(?m)^\s*[\{\[].*[\}\]]\s*$"#,
        ]
        for pattern in patterns {
            if trimmed.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }

        if trimmed.range(of: #"^[a-z]+([A-Z][a-z0-9]+)+$"#, options: .regularExpression) != nil {
            return true
        }
        if trimmed.range(of: #"^[a-z0-9]+(_[a-z0-9]+)+$"#, options: .regularExpression) != nil {
            return true
        }

        let nonWhitespace = trimmed.filter { !$0.isWhitespace }
        guard !nonWhitespace.isEmpty else { return false }
        let codeSymbols: Set<Character> = Set("{}[]();=<>+*/%&|!\\_#@$~^:?")
        let symbolCount = nonWhitespace.reduce(into: 0) { count, character in
            if codeSymbols.contains(character) { count += 1 }
        }
        let density = Double(symbolCount) / Double(nonWhitespace.count)
        if density >= 0.16 && trimmed.contains(where: { "{};=<>()".contains($0) }) {
            return true
        }

        return false
    }

    private static func words(in text: String) -> [String] {
        let lowered = text.lowercased(with: Locale(identifier: "pl_PL"))
        var tokens: [String] = []
        var current = ""
        for character in lowered {
            if character.isLetter || character == "'" || character == "’" {
                current.append(character == "’" ? "'" : character)
            } else if !current.isEmpty {
                tokens.append(current.trimmingCharacters(in: CharacterSet(charactersIn: "'")))
                current = ""
            }
        }
        if !current.isEmpty {
            tokens.append(current.trimmingCharacters(in: CharacterSet(charactersIn: "'")))
        }
        return tokens.filter { !$0.isEmpty }
    }

    private static func isCyrillicToken(_ token: String) -> Bool {
        token.unicodeScalars.contains { scalar in
            (0x0400...0x04FF).contains(scalar.value) || (0x0500...0x052F).contains(scalar.value)
        }
    }
}
