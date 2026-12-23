import Foundation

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
        """
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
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

    private static let foldedPolishVocabulary: Set<String> = Set(
        polishVocabulary.map { PolishTextNormalizer.fold($0) }.filter { $0.count >= 2 }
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

        let diacriticTokens = tokens.filter(containsPolishDiacritic)
        let cyrillicTokens = tokens.filter(isCyrillicToken)
        let latinTokens = tokens.filter { !isCyrillicToken($0) }
        let polishVocabularyHits = tokens.filter { token in
            guard token.count >= 2, !englishVocabulary.contains(token) else { return false }
            return polishVocabulary.contains(token) || foldedPolishVocabulary.contains(token)
        }
        let englishHits = tokens.filter { token in
            token.count >= 2 && englishVocabulary.contains(token) && !polishVocabulary.contains(token)
        }

        let polishEvidence = diacriticTokens.count + polishVocabularyHits.count
        let englishEvidence = englishHits.count

        if polishEvidence > 0 {
            if polishVocabularyHits.isEmpty && englishEvidence > polishEvidence {
                return .suppress(.pureEnglish)
            }
            if cyrillicTokens.isEmpty && englishEvidence == 0 {
                return .allow(.polish)
            }
            return .allow(.codeSwitchedPolish)
        }

        if !cyrillicTokens.isEmpty {
            if englishEvidence == 0 || cyrillicTokens.count >= max(1, latinTokens.count) {
                return .suppress(.pureUkrainian)
            }
            return .suppress(.pureEnglish)
        }

        if englishEvidence > 0 { return .suppress(.pureEnglish) }
        return .suppress(.noPolishSignal)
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
