import Foundation

/// A LaTeX formula as a tree. A command that is not known becomes its own name, so that a formula
/// is never lost.
indirect enum MathNode: Equatable {
    /// How TeX sees a symbol, for the space around it.
    enum Kind { case ord, op, bin, rel, open, close, punct, inner }
    enum Letters { case italic, roman, bold, double, script, fraktur, sans, mono }
    enum Align { case left, center, right }

    case symbol(String, Kind)
    /// A large sign, such as a sum. `limits` puts its limits above and below it.
    case big(String, limits: Bool)
    case name(String, limits: Bool)
    case row([MathNode])
    case text(String, bold: Bool, italic: Bool)
    case fraction(MathNode, MathNode, line: Bool, display: Bool?)
    case root(MathNode, degree: MathNode?)
    case scripts(MathNode, sup: MathNode?, sub: MathNode?)
    case fence(String, String, MathNode)
    case bracket(String, size: Double, Kind)
    case grid([[MathNode]], [Align], tight: Bool)
    case accent(String, MathNode)
    case bar(MathNode, above: Bool)
    case brace(MathNode, above: Bool)
    case stack(MathNode, above: MathNode?, below: MathNode?)
    case box(MathNode)
    case strike(MathNode)
    case space(Double)
}

struct MathParser {
    private enum Token: Equatable {
        case command(String), letter(Character), open, close, sup, sub, cell, line
    }

    private var tokens: [Token] = []
    private var i = 0
    private var depth = 0
    private static let deepest = 120 // A strange formula must not fill the stack.

    static func parse(_ source: String) -> MathNode {
        var parser = MathParser()
        parser.tokens = scan(source)
        var all: [MathNode] = []
        while parser.i < parser.tokens.count {
            all.append(parser.row(.italic) { _ in false })
            parser.i += 1 // A bracket or a cell that has no partner.
        }
        return all.count == 1 ? all[0] : .row(all)
    }

    // MARK: Tokens

    private static func scan(_ source: String) -> [Token] {
        var result: [Token] = []
        let letters = Array(source)
        var i = 0
        while i < letters.count {
            let c = letters[i]
            i += 1
            switch c {
            case "\\":
                guard i < letters.count else { break }
                if letters[i].isASCII, letters[i].isLetter {
                    let start = i
                    while i < letters.count, letters[i].isASCII, letters[i].isLetter { i += 1 }
                    let name = String(letters[start..<i])
                    result.append(.command(name))
                    // Words keep their spaces, so read them as they are.
                    if words.contains(name) {
                        if i < letters.count, letters[i] == "*" { i += 1 }
                        while i < letters.count, letters[i] == " " { i += 1 }
                        guard i < letters.count, letters[i] == "{" else { break }
                        var level = 1
                        i += 1
                        result.append(.open)
                        while i < letters.count {
                            if letters[i] == "{" { level += 1 }
                            if letters[i] == "}" { level -= 1 }
                            if level == 0 { break }
                            result.append(.letter(letters[i]))
                            i += 1
                        }
                        i += 1
                        result.append(.close)
                    }
                } else {
                    result.append(letters[i] == "\\" ? .line : .command(String(letters[i])))
                    i += 1
                }
            case "{": result.append(.open)
            case "}": result.append(.close)
            case "^": result.append(.sup)
            case "_": result.append(.sub)
            case "&": result.append(.cell)
            case "~": result.append(.command(" "))
            case _ where c.isWhitespace: break
            default: result.append(.letter(c))
            }
        }
        return result
    }

    private static let words: Set = [
        "text", "textrm", "textbf", "textit", "texttt", "textsf", "mbox", "hbox", "operatorname", "begin", "end", "label", "tag", "color", "textcolor"
    ]

    // MARK: Tree

    private var next: Token? { i < tokens.count ? tokens[i] : nil }

    /// Reads until a token that ends this part. That token is not read.
    private mutating func row(_ letters: MathNode.Letters, until end: (Token) -> Bool) -> MathNode {
        depth += 1
        defer { depth -= 1 }
        var letters = letters
        var items: [MathNode] = []
        while let token = next {
            if end(token) || token == .close || token == .cell || token == .line { break }
            if case .command("right") = token { break }
            if case .command("end") = token { break }
            if depth > Self.deepest { i += 1; continue }
            if case .command(let name) = token, let new = Self.switches[name] {
                i += 1
                letters = new
                continue
            }
            if case .command(let name) = token, ["over", "choose"].contains(name) {
                i += 1
                let below = row(letters, until: end)
                let part = MathNode.fraction(.row(items), below, line: name == "over", display: nil)
                return name == "over" ? part : .fence("(", ")", part)
            }
            guard let atom = self.atom(letters) else { continue }
            items.append(scripts(on: atom, letters))
        }
        return items.count == 1 ? items[0] : .row(items)
    }

    private mutating func scripts(on base: MathNode, _ letters: MathNode.Letters) -> MathNode {
        var (sup, sub): (MathNode?, MathNode?) = (nil, nil)
        var base = base
        while let token = next {
            if case .command("limits") = token {
                i += 1
                if case .big(let sign, _) = base { base = .big(sign, limits: true) }
                if case .name(let name, _) = base { base = .name(name, limits: true) }
            } else if case .command("nolimits") = token {
                i += 1
                if case .big(let sign, _) = base { base = .big(sign, limits: false) }
            } else if token == .letter("'") {
                var primes = ""
                while next == .letter("'") { primes += "′"; i += 1 }
                sup = sup.map { Self.join($0, .symbol(primes, .ord)) } ?? .row([.symbol(primes, .ord)])
            } else if token == .sup {
                i += 1
                let new = argument(letters)
                sup = sup.map { Self.join($0, new) } ?? new
            } else if token == .sub {
                i += 1
                let new = argument(letters)
                sub = sub.map { Self.join($0, new) } ?? new
            } else {
                break
            }
        }
        guard sup != nil || sub != nil else { return base }
        if case .brace(let inside, let above) = base {
            return .stack(.brace(inside, above: above), above: above ? sup : nil, below: above ? nil : sub)
        }
        return .scripts(base, sup: sup, sub: sub)
    }

    /// One flat row, because a long chain of powers must not make a deep tree.
    private static func join(_ old: MathNode, _ new: MathNode) -> MathNode {
        if case .row(let nodes) = old { return .row(nodes + [new]) }
        return .row([old, new])
    }

    /// One token, or all in the curly brackets.
    private mutating func argument(_ letters: MathNode.Letters = .italic) -> MathNode {
        guard let token = next else { return .row([]) }
        if token == .open {
            i += 1
            var parts = [row(letters) { _ in false }]
            while let token = next, token != .close {
                i += 1 // A cell or a bracket that has no place here.
                parts.append(row(letters) { _ in false })
            }
            i += 1
            return parts.count == 1 ? parts[0] : .row(parts)
        }
        if token == .close || token == .cell || token == .line { return .row([]) }
        return atom(letters) ?? .row([])
    }

    private mutating func raw() -> String {
        guard next == .open else { return "" }
        i += 1
        var result = ""
        while let token = next, token != .close {
            if case .letter(let c) = token { result.append(c) }
            i += 1
        }
        i += 1
        return result
    }

    private mutating func optional() -> MathNode? {
        guard next == .letter("[") else { return nil }
        i += 1
        let inside = row(.italic) { $0 == .letter("]") }
        if next == .letter("]") { i += 1 }
        return inside
    }

    private mutating func delimiter() -> String {
        guard let token = next else { return "" }
        i += 1
        switch token {
        case .letter("."): return ""
        case .letter("<"): return "⟨"
        case .letter(">"): return "⟩"
        case .letter(let c): return String(c)
        case .command(let name): return Self.delimiters[name] ?? Self.symbols[name]?.0 ?? ""
        default: return ""
        }
    }

    private mutating func atom(_ letters: MathNode.Letters) -> MathNode? {
        guard let token = next else { return nil }
        i += 1
        depth += 1
        defer { depth -= 1 }
        if depth > Self.deepest { return nil }
        switch token {
        case .open:
            i -= 1
            let inside = argument(letters)
            if case .row = inside { return inside }
            return .row([inside]) // A group is one symbol, for example {=}.
        case .sup, .sub:
            i -= 1
            return .row([])
        case .letter(let c): return Self.letter(c, letters)
        case .command(let name): return command(name, letters)
        case .close, .cell, .line: return nil
        }
    }

    private static func letter(_ c: Character, _ letters: MathNode.Letters) -> MathNode {
        switch c {
        case "+", "*": return .symbol(c == "*" ? "∗" : "+", .bin)
        case "-": return .symbol("−", .bin)
        case "=", "<", ">", ":", "≤", "≥", "≠", "≈", "→", "∈", "⇒", "≡": return .symbol(String(c), .rel)
        case "·", "×", "÷", "±", "∪", "∩": return .symbol(String(c), .bin)
        case "(", "[": return .symbol(String(c), .open)
        case ")", "]", "!", "?": return .symbol(String(c), .close)
        case ",", ";": return .symbol(String(c), .punct)
        default: return .symbol(MathAlphabet.letter(c, letters), .ord)
        }
    }

    private mutating func command(_ name: String, _ letters: MathNode.Letters) -> MathNode? {
        if let (sign, kind) = Self.symbols[name] { return .symbol(sign, kind) }
        if let sign = Self.greek[name] { return .symbol(MathAlphabet.letter(sign, letters == .bold ? .bold : .italic), .ord) }
        if let (sign, limits) = Self.bigSigns[name] { return .big(sign, limits: limits) }
        if let sign = Self.accents[name] { return .accent(sign, argument(letters)) }
        if let width = Self.spaces[name] { return .space(width) }
        if Self.functions.contains(name) { return .name(name, limits: false) }
        if let title = Self.limitNames[name] { return .name(title, limits: true) }
        if let look = Self.alphabets[name] { return argument(look) }
        let stem = name.count > 3 && "lrm".contains(name.last ?? " ") ? String(name.dropLast()) : name
        if let size = Self.sizes[stem] {
            let kind: MathNode.Kind = name.hasSuffix("l") ? .open : name.hasSuffix("r") ? .close : name.hasSuffix("m") ? .rel : .ord
            return .bracket(delimiter(), size: size, kind)
        }
        switch name {
        case "frac": return .fraction(argument(letters), argument(letters), line: true, display: nil)
        case "dfrac", "cfrac": return .fraction(argument(letters), argument(letters), line: true, display: true)
        case "tfrac": return .fraction(argument(letters), argument(letters), line: true, display: false)
        case "binom", "dbinom", "tbinom":
            return .fence("(", ")", .fraction(argument(letters), argument(letters), line: false, display: nil))
        case "sqrt":
            let degree = optional()
            return .root(argument(letters), degree: degree)
        case "left":
            let left = delimiter()
            var parts = [row(letters) { $0 == .command("middle") }]
            while next == .command("middle") {
                i += 1
                parts.append(.bracket(delimiter(), size: 0, .rel))
                parts.append(row(letters) { $0 == .command("middle") })
            }
            // Something else can end the row, for example a cell inside the brackets.
            guard next == .command("right") else { return .row([.symbol(left, .open)] + parts) }
            i += 1
            return .fence(left, delimiter(), parts.count == 1 ? parts[0] : .row(parts))
        case "begin": return environment()
        case "end":
            _ = raw()
            return nil
        case "text", "textrm", "mbox", "hbox", "textsf": return .text(raw(), bold: false, italic: false)
        case "textbf": return .text(raw(), bold: true, italic: false)
        case "textit": return .text(raw(), bold: false, italic: true)
        case "texttt": return .text(raw(), bold: false, italic: false)
        case "operatorname": return .name(raw(), limits: false)
        case "overline": return .bar(argument(letters), above: true)
        case "underline": return .bar(argument(letters), above: false)
        case "overbrace": return .brace(argument(letters), above: true)
        case "underbrace": return .brace(argument(letters), above: false)
        case "overset", "stackrel":
            let above = argument(letters)
            return .stack(argument(letters), above: above, below: nil)
        case "underset":
            let below = argument(letters)
            return .stack(argument(letters), above: nil, below: below)
        case "xrightarrow", "xleftarrow":
            let below = optional()
            return .stack(.symbol(name == "xrightarrow" ? "⟶" : "⟵", .rel), above: argument(letters), below: below)
        case "substack":
            guard next == .open else { return nil }
            i += 1
            let rows = cells(letters).map { [MathNode.row($0)] }
            if next == .close { i += 1 }
            return .grid(rows, [.center], tight: true)
        case "boxed", "fbox": return .box(argument(letters))
        case "cancel", "bcancel", "xcancel", "sout": return .strike(argument(letters))
        case "not":
            let next = argument(letters)
            if case .symbol(let sign, let kind) = next { return .symbol(Self.negated[sign] ?? sign + "\u{338}", kind) }
            return .strike(next)
        case "pmod": return .row([.space(0.6), .symbol("(", .open), .name("mod", limits: false), .space(0.2), argument(letters), .symbol(")", .close)])
        case "bmod", "mod": return .row([.space(0.2), .name("mod", limits: false), .space(0.2)])
        case "textcolor", "color":
            _ = raw()
            return name == "color" ? nil : argument(letters)
        case "label", "tag":
            _ = raw()
            return nil
        case "phantom", "hphantom", "vphantom", "mathstrut":
            if name != "mathstrut" { _ = argument(letters) }
            return nil
        case "displaystyle", "textstyle", "scriptstyle", "hline", "nonumber", "notag", "limits", "nolimits", "relax", "middle", "right": return nil
        case "mathop", "mathrel", "mathbin", "mathord", "ensuremath", "smash": return argument(letters)
        default: return .text(name, bold: false, italic: false)
        }
    }

    // MARK: Tables

    /// The cells until the end of an environment or a group.
    private mutating func cells(_ letters: MathNode.Letters) -> [[MathNode]] {
        var rows: [[MathNode]] = [[]]
        while true {
            rows[rows.count - 1].append(row(letters) { _ in false })
            guard let token = next, token == .cell || token == .line else { break }
            i += 1
            if token == .line {
                _ = optional() // The space after a line, such as \\[4pt].
                rows.append([])
            }
        }
        if rows.count > 1, rows.last == [MathNode.row([])] { rows.removeLast() }
        return rows
    }

    private mutating func environment() -> MathNode {
        let name = raw().replacingOccurrences(of: "*", with: "")
        var look: [MathNode.Align] = [.center]
        if name == "array" || name == "alignedat" {
            let columns = argument(.roman)
            if name == "array" { look = Self.columns(columns) }
        }
        let rows = cells(.italic)
        if case .command("end") = next {
            i += 1
            _ = raw()
        }
        let grid = { (align: [MathNode.Align], tight: Bool) in MathNode.grid(rows, align, tight: tight) }
        switch name {
        case "pmatrix": return .fence("(", ")", grid([.center], false))
        case "bmatrix": return .fence("[", "]", grid([.center], false))
        case "Bmatrix": return .fence("{", "}", grid([.center], false))
        case "vmatrix": return .fence("|", "|", grid([.center], false))
        case "Vmatrix": return .fence("‖", "‖", grid([.center], false))
        case "smallmatrix": return grid([.center], true)
        case "cases": return .fence("{", "", grid([.left], false))
        case "rcases": return .fence("", "}", grid([.left], false))
        case "aligned", "align", "split", "eqnarray", "alignedat", "alignat": return grid([.right, .left], true)
        default: return grid(look, name != "matrix" && name != "array")
        }
    }

    private static func columns(_ node: MathNode) -> [MathNode.Align] {
        let names: [MathNode]
        if case .row(let all) = node { names = all } else { names = [node] }
        let result = names.compactMap { node -> MathNode.Align? in
            guard case .symbol(let c, _) = node else { return nil }
            return ["l": .left, "c": .center, "r": .right][c]
        }
        return result.isEmpty ? [.center] : result
    }

    // MARK: Names

    private static let switches: [String: MathNode.Letters] = ["rm": .roman, "bf": .bold, "it": .italic, "cal": .script]
    private static let alphabets: [String: MathNode.Letters] = [
        "mathrm": .roman, "mathbf": .bold, "boldsymbol": .bold, "bm": .bold, "mathbb": .double, "mathcal": .script, "mathscr": .script,
        "mathfrak": .fraktur, "mathsf": .sans, "mathtt": .mono, "mathit": .italic, "mathnormal": .italic
    ]
    private static let sizes = ["big": 1.2, "Big": 1.8, "bigg": 2.4, "Bigg": 3.0]
    private static let spaces: [String: Double] = [
        ",": 1 / 6, ":": 2 / 9, ">": 2 / 9, ";": 5 / 18, "!": -1 / 6, " ": 1 / 4, "quad": 1, "qquad": 2, "enspace": 0.5, "thinspace": 1 / 6
    ]
    private static let accents = [
        "hat": "\u{302}", "widehat": "\u{302}", "bar": "\u{304}", "vec": "\u{20D7}", "dot": "\u{307}", "ddot": "\u{308}",
        "tilde": "\u{303}", "widetilde": "\u{303}", "check": "\u{30C}", "breve": "\u{306}", "acute": "\u{301}", "grave": "\u{300}",
        "overrightarrow": "\u{20D7}", "mathring": "\u{30A}"
    ]
    private static let functions: Set = [
        "sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "coth", "arcsin", "arccos", "arctan", "exp", "log", "ln", "lg",
        "deg", "dim", "ker", "arg", "hom"
    ]
    private static let limitNames = [
        "lim": "lim", "max": "max", "min": "min", "sup": "sup", "inf": "inf", "det": "det", "gcd": "gcd", "Pr": "Pr",
        "limsup": "lim sup", "liminf": "lim inf", "argmax": "arg max", "argmin": "arg min"
    ]
    private static let bigSigns: [String: (String, Bool)] = [
        "sum": ("∑", true), "prod": ("∏", true), "coprod": ("∐", true), "bigcup": ("⋃", true), "bigcap": ("⋂", true),
        "bigoplus": ("⨁", true), "bigotimes": ("⨂", true), "bigvee": ("⋁", true), "bigwedge": ("⋀", true), "bigsqcup": ("⨆", true),
        "int": ("∫", false), "iint": ("∬", false), "iiint": ("∭", false), "oint": ("∮", false)
    ]
    private static let greek: [String: Character] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "iota": "ι",
        "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "omicron": "ο", "pi": "π", "rho": "ρ", "varsigma": "ς", "sigma": "σ",
        "tau": "τ", "upsilon": "υ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ",
        "Psi": "Ψ", "Omega": "Ω", "epsilon": "ϵ", "phi": "ϕ", "vartheta": "ϑ", "varrho": "ϱ", "varpi": "ϖ", "partial": "∂", "nabla": "∇"
    ]
    static let delimiters = [
        "{": "{", "}": "}", "|": "‖", "lbrace": "{", "rbrace": "}", "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋",
        "lceil": "⌈", "rceil": "⌉", "vert": "|", "lvert": "|", "rvert": "|", "Vert": "‖", "lVert": "‖", "rVert": "‖", "backslash": "\\",
        "lbrack": "[", "rbrack": "]"
    ]
    private static let negated = ["=": "≠", "∈": "∉", "⊂": "⊄", "⊆": "⊈", "≡": "≢", "∃": "∄", "∣": "∤", "∥": "∦", "∼": "≁", "≈": "≉"]
    private static let symbols: [String: (String, MathNode.Kind)] = {
        var all: [String: (String, MathNode.Kind)] = [
            "{": ("{", .open), "}": ("}", .close), "|": ("‖", .ord), "lbrace": ("{", .open), "rbrace": ("}", .close), "langle": ("⟨", .open),
            "rangle": ("⟩", .close), "lfloor": ("⌊", .open), "rfloor": ("⌋", .close), "lceil": ("⌈", .open), "rceil": ("⌉", .close),
            "lvert": ("|", .open), "rvert": ("|", .close), "lVert": ("‖", .open), "rVert": ("‖", .close), "colon": (":", .punct),
            "ldots": ("…", .inner), "dots": ("…", .inner), "dotsc": ("…", .inner), "cdots": ("⋯", .inner), "dotsb": ("⋯", .inner),
            "vdots": ("⋮", .ord), "ddots": ("⋱", .inner)
        ]
        for (name, sign) in [
            "infty": "∞", "ell": "ℓ", "hbar": "ℏ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "wp": "℘", "forall": "∀", "exists": "∃", "nexists": "∄",
            "emptyset": "∅", "varnothing": "∅", "neg": "¬", "lnot": "¬", "top": "⊤", "bot": "⊥", "angle": "∠", "triangle": "△", "prime": "′",
            "square": "□", "Box": "□", "checkmark": "✓", "degree": "°", "vert": "|", "Vert": "‖", "backslash": "\\", "%": "%", "$": "$",
            "#": "#", "&": "&", "_": "_", "imath": "𝚤", "jmath": "𝚥", "dagger": "†", "ddagger": "‡", "S": "§", "surd": "√", "blacksquare": "■",
            "diamond": "⋄", "star": "⋆", "therefore": "∴", "because": "∵"
        ] { all[name] = (sign, .ord) }
        for (name, sign) in [
            "cdot": "⋅", "times": "×", "div": "÷", "pm": "±", "mp": "∓", "ast": "∗", "circ": "∘", "bullet": "∙", "oplus": "⊕", "ominus": "⊖",
            "otimes": "⊗", "odot": "⊙", "cup": "∪", "cap": "∩", "setminus": "∖", "wedge": "∧", "land": "∧", "vee": "∨", "lor": "∨",
            "sqcup": "⊔", "sqcap": "⊓", "rtimes": "⋊", "ltimes": "⋉"
        ] { all[name] = (sign, .bin) }
        for (name, sign) in [
            "le": "≤", "leq": "≤", "leqslant": "≤", "ge": "≥", "geq": "≥", "geqslant": "≥", "ne": "≠", "neq": "≠", "approx": "≈", "equiv": "≡",
            "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫", "subset": "⊂", "supset": "⊃", "subseteq": "⊆",
            "supseteq": "⊇", "in": "∈", "notin": "∉", "ni": "∋", "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←",
            "leftrightarrow": "↔", "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "implies": "⟹", "impliedby": "⟸", "iff": "⟺",
            "longrightarrow": "⟶", "longleftarrow": "⟵", "mapsto": "↦", "longmapsto": "⟼", "uparrow": "↑", "downarrow": "↓",
            "rightleftharpoons": "⇌", "hookrightarrow": "↪", "perp": "⟂", "parallel": "∥", "mid": "∣", "nmid": "∤", "vdash": "⊢",
            "models": "⊨", "asymp": "≍", "doteq": "≐", "prec": "≺", "succ": "≻", "preceq": "⪯", "succeq": "⪰", "rightharpoonup": "⇀",
            "nearrow": "↗", "searrow": "↘", "coloneqq": "≔", "triangleq": "≜", "lesssim": "≲", "gtrsim": "≳", "leadsto": "⇝"
        ] { all[name] = (sign, .rel) }
        return all
    }()
}

/// The math letters of Unicode: italic, bold, double and so on.
enum MathAlphabet {
    static func letter(_ c: Character, _ look: MathNode.Letters) -> String {
        guard c.unicodeScalars.count == 1, let scalar = c.unicodeScalars.first else { return String(c) }
        let value = scalar.value
        func shifted(_ start: UInt32, _ first: UInt32) -> String {
            Unicode.Scalar(start + value - first).map { String(Character($0)) } ?? String(c)
        }
        switch value {
        case 0x41...0x5A:
            if let special = holes[look]?[c] { return special }
            return upper[look].map { shifted($0, 0x41) } ?? String(c)
        case 0x61...0x7A:
            if let special = holes[look]?[c] { return special }
            return upper[look].map { shifted($0 + 26, 0x61) } ?? String(c)
        case 0x30...0x39: return digits[look].map { shifted($0, 0x30) } ?? String(c)
        case 0x3B1...0x3C9:
            if look == .bold { return shifted(0x1D6C2, 0x3B1) }
            return look == .italic ? shifted(0x1D6FC, 0x3B1) : String(c)
        case 0x391...0x3A9: return look == .bold ? shifted(0x1D6A8, 0x391) : String(c)
        default: return look == .italic ? variants[c] ?? String(c) : String(c)
        }
    }

    private static let upper: [MathNode.Letters: UInt32] = [
        .italic: 0x1D434, .bold: 0x1D400, .double: 0x1D538, .script: 0x1D49C, .fraktur: 0x1D504, .sans: 0x1D5A0, .mono: 0x1D670
    ]
    private static let digits: [MathNode.Letters: UInt32] = [.bold: 0x1D7CE, .double: 0x1D7D8, .sans: 0x1D7E2, .mono: 0x1D7F6]
    private static let variants: [Character: String] = ["ϵ": "𝜖", "ϕ": "𝜙", "ϑ": "𝜗", "ϱ": "𝜚", "ϖ": "𝜛", "∂": "𝜕"]
    /// Unicode had these letters before it got the others.
    private static let holes: [MathNode.Letters: [Character: String]] = [
        .italic: ["h": "ℎ"],
        .double: ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"],
        .script: ["B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ", "M": "ℳ", "R": "ℛ", "e": "ℯ", "g": "ℊ", "o": "ℴ"],
        .fraktur: ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"]
    ]
}
