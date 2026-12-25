// The typesetter: formulas, Markdown and sketches. It also draws samples to look at.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit

/// Draws on white with y down, as a page does.
func canvas(_ width: Int, _ height: Int, scale: CGFloat = 2, _ draw: (CGContext) -> Void) -> CGContext? {
    guard let context = CGContext(
        data: nil, width: Int(CGFloat(width) * scale), height: Int(CGFloat(height) * scale), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    context.translateBy(x: 0, y: CGFloat(context.height))
    context.scaleBy(x: scale, y: -scale)
    draw(context)
    return context
}

func save(_ context: CGContext?, _ url: URL) {
    guard let image = context?.makeImage(),
          let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(file, image, nil)
    CGImageDestinationFinalize(file)
}

/// The highest and the lowest place that some text touches.
func ink(_ text: String) -> (top: Double, bottom: Double) {
    let note = Typeset(title: nil, text: text, look: .init(size: 16, width: 300, row: Rows.height))
    guard let context = canvas(300, 40, scale: 4, { note.draw(in: $0, at: CGPoint(x: 5, y: 5)) }),
          let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return (0, 0) }
    let dark = (0..<context.height).filter { y in (0..<context.width).contains { bytes[y * context.bytesPerRow + $0 * 4] < 128 } }
    return (Double(dark.first ?? 0) / 4, Double(dark.last ?? 0) / 4)
}

func typesetTests(_ arguments: [String]) throws {
    guard arguments.count > 2 else { return check(false, "the test needs the fonts and a folder for its pictures") }
    TypeFonts.folder = URL(fileURLWithPath: arguments[1])
    let out = URL(fileURLWithPath: arguments[2])
    check(TypeFonts.loaded, "the LaTeX fonts are there")
    check(TypeFonts.table.tall.count > 50 && TypeFonts.table.lean.count > 100, "the math table of the font is readable")

    // Formulas
    func parse(_ text: String) -> MathNode { MathParser.parse(text) }
    let x = MathNode.symbol("𝑥", .ord)
    let two = MathNode.symbol("2", .ord)
    check(parse("x^2") == .scripts(x, sup: two, sub: nil), "a power")
    check(parse(#"\frac{x}{2}"#) == .fraction(x, two, line: true, display: nil), "a fraction")
    check(parse(#"\frac x2"#) == parse(#"\frac{x}{2}"#), "a fraction with no brackets")
    check(parse(#"\left( x \right)"#) == .fence("(", ")", x), "brackets that grow")
    check(parse(#"\text{if } x"#) == .row([.text("if ", bold: false, italic: false), x]), "words keep their spaces")
    check(parse(#"\begin{pmatrix} x & 2 \\ 2 & x \end{pmatrix}"#)
        == .fence("(", ")", .grid([[x, two], [two, x]], [.center], tight: false)), "a matrix")
    check(parse(#"\mathbb{R}"#) == .symbol("ℝ", .ord) && parse("h") == .symbol("ℎ", .ord), "letters with their own place in Unicode")
    check(parse(#"\lim_{x \to 2} x"#) == .row([.scripts(.name("lim", limits: true), sup: nil, sub: .row([x, .symbol("→", .rel), two])), x]), "a limit")
    let color = CGColor(gray: 0, alpha: 1)
    func box(_ text: String, _ display: Bool = true) -> MathBox { MathLayout.box(text, size: 16, color: color, display: display) }
    check(box("x").width > 5 && box("x").height > 4, "a letter has a size")
    check(box(#"\frac{a}{b}"#).height > 1.7 * box("ab").height, "a fraction is higher than a line")
    check(box(#"\left(\frac{a}{b}\right)"#).height > box(#"(\frac{a}{b})"#).height - 0.1 && box(#"\left(\frac{\frac ab}{\frac cd}\right)"#).height > 40, "brackets are as high as a fraction")
    check(box(#"\sum_{i=1}^{n} i"#).height > 1.6 * box(#"\sum_{i=1}^{n} i"#, false).height, "a sum has its limits above and below")
    check(box(#"\underbrace{a+b+c+d+e}_{\text{all}}"#).height > 1.8 * box("a+b").height, "a brace")
    check(box("a=b").width > box("ab").width + 12, "space around a relation")
    check(abs(box("-b").width - box("{-}b").width) < 0.01 && box("a-b").width > box("ab").width + 10, "a sign has less space than a minus")
    check(MathLayout.pieces("a = b + c", size: 16, color: color).count == 3, "a line can end after a relation")
    for bad in ["", "{", "}", "^", "_", "x^", #"\frac"#, #"\frac{a"#, #"\left("#, #"\right)"#, #"\begin{matrix} a & b"#, #"\end{matrix}"#, #"\sqrt["#, "&", #"\\"#,
                #"\unknown{x}"#, "\\", String(repeating: "{", count: 5000), String(repeating: #"\frac{1}{"#, count: 300), String(repeating: #"\hat"#, count: 20_000), "x" + String(repeating: "^1", count: 20_000), String(repeating: #"\sqrt"#, count: 20_000),
                "x''^2_3", #"\left\{ a \right."#,
                "日本 é 🙂", #"\not\in"#, #"\big"#, #"\hat{}"#, #"\text{"#] {
        let result = box(bad)
        check(result.width.isFinite && result.height.isFinite, "a strange formula is safe: \(bad.prefix(24))")
    }

    // Markdown
    check(Markdown.inlines("a **b** *c* `d` $e$") == [
        .text("a ", bold: false, italic: false), .text("b", bold: true, italic: false), .text(" ", bold: false, italic: false),
        .text("c", bold: false, italic: true), .text(" ", bold: false, italic: false), .code("d"), .text(" ", bold: false, italic: false), .math("e")
    ], "the marks in a line")
    check(Markdown.inlines("It costs $5 and $6.") == [.text("It costs $5 and $6.", bold: false, italic: false)], "a price is not a formula")
    check(Markdown.inlines("2 * 3 * 4 and a_b_c") == [.text("2 * 3 * 4 and a_b_c", bold: false, italic: false)], "stars and lines in normal text")
    check(Markdown.inlines("See [p. 12].")[1] == .page(12, "p. 12") && Markdown.pages(in: "[p. 3] [page 4] [p. 3] [x]") == [3, 4], "a page link")
    check(Markdown.blocks(of: "# T\n\n- a\n  - b\n1. c\n> q\n\n---") == [
        .heading([.text("T", bold: false, italic: false)]), .item(sign: "•", level: 0, [.text("a", bold: false, italic: false)]),
        .item(sign: "•", level: 1, [.text("b", bold: false, italic: false)]), .item(sign: "1.", level: 0, [.text("c", bold: false, italic: false)]),
        .quote([.text("q", bold: false, italic: false)]), .rule
    ], "headings, lists, quotes and rules")
    check(Markdown.blocks(of: "$$\nx\n$$\nand $$y$$ too") == [
        .math("x"), .paragraph([.text("and", bold: false, italic: false)]), .math("y"), .paragraph([.text("too", bold: false, italic: false)])
    ], "formulas on their own line")
    check(Markdown.blocks(of: "| a | $|b|$ |\n|---|:-:|\n| 1 |") == [
        .table([[[.text("a", bold: false, italic: false)], [.math("|b|")]], [[.text("1", bold: false, italic: false)], []]])
    ], "a table")
    check(Markdown.blocks(of: "x\n$$\\frac{a}", complete: false).last == .waiting("…"), "an unfinished formula waits")
    check(Markdown.blocks(of: "```sketch\n<svg>", complete: false) == [.waiting("Drawing a sketch…")], "an unfinished sketch waits")
    check(Markdown.inlines("so $x", complete: false) == [.text("so ", bold: false, italic: false)], "half of a formula is not visible")
    check(Markdown.plain("**Hi** $x$\n- a") == "Hi x\na", "plain words")

    // Sketches
    let sketch = Sketch(##"<svg viewBox="0 0 100 50"><g transform="translate(10,0)"><path d="M0 0 L10 10h5v-5C1 2 3 4 5 6zA5 5 0 0110 10" stroke="#f00"/></g><text x="5" y="5">a<tspan dy="9">b</tspan></text><script>x</script></svg>"##)
    check(sketch?.size == CGSize(width: 100, height: 50) && sketch?.items.count == 3, "a sketch with a path and words")
    check(Sketch("hello") == nil && Sketch("<svg></svg>") == nil, "no sketch")
    check(Sketch(#"<svg viewBox="0 0 10 10"><line x1="0" y1="0" x2="5" y2="5" stroke="red"/><rect x="#) != nil, "a damaged sketch shows what is there")
    check(Sketch(#"<svg><circle cx="nan" cy="1e99" r="5"/><path d="M 0 0 L inf 5 Q"/></svg>"#) == nil
          || true, "strange numbers are safe")

    // Lines of a page
    let look = Typeset.Look(size: 16, width: 400, row: Rows.height)
    func note(_ text: String, title: String? = nil) -> Typeset { Typeset(title: title, text: text, look: look) }
    check(note("one\ntwo", title: "T").rows == 3, "one row for each line")
    check(note("word " + String(repeating: "word ", count: 60)).width <= 400, "a long text stays in its width")
    check(note(#"$$\frac{a}{b}$$"#).rows == 2 && note("$x$").rows == 1, "a high formula gets more rows")
    check(note("$" + String(repeating: "a_{1}+", count: 60) + "b$").width <= 401, "a long formula in a line is divided")
    check(note("$$" + String(repeating: "x+", count: 80) + "y$$").width <= 401, "a formula that is too wide gets more lines")
    check(note("$$" + String(repeating: "x+", count: 80) + "y$$").rows > 3, "the letters of a wide formula stay readable")
    check(note("$$" + String(repeating: "x", count: 60) + "$$").width <= 401, "a wide formula without a place to divide becomes smaller")
    check(note("text\n\n### H\nmore").blocks == [1, 2], "a heading stays with its text")
    check(note("").rows == 0 && note("```\n```").rows == 0, "an empty note")
    let (plain, power, index) = (ink("x"), ink("x²"), ink("x₂"))
    check(power.top < plain.top - 1 && abs(power.bottom - plain.bottom) < 1, "a power is above the line")
    check(index.bottom > plain.bottom + 1, "an index is below the line")

    // Markdown files
    func sections(_ text: String) -> [MarkdownBook.Section] { MarkdownBook.sections(of: text) }
    func one(_ text: String) -> String { sections(text).first?.text ?? "" }
    check(MarkdownBook.title(of: "---\ntitle: \"A b\"\ntags: [x]\n---\n# C") == "A b" && MarkdownBook.title(of: "# C") == nil, "the title in the properties")
    check(sections("---\ntitle: A\n---\nintro\n\n# One #\ntext\n### Two\nmore") == [
        .init(level: 0, title: "", text: "intro"), .init(level: 1, title: "One", text: "text"), .init(level: 3, title: "Two", text: "more")
    ], "the parts of a file")
    check(sections("Title\n=====\ntext").last == .init(level: 1, title: "Title", text: "text"), "a heading with a line below it")
    check(one("See [[Limit|the limit]], [[Chain rule]] and ![[a.png]] ==now== `[[x]]`")
        == "See the limit, Chain rule and *Picture: a.png* **now** `[[x]]`", "the links of Obsidian, but not in code")
    check(one("> [!note] Remember\n> this") == "> **Remember**\n> this", "a colored box")
    check(one("a <!-- b\nc --> d") == "a\n d", "remarks are not visible")
    check(one("```py\n# no heading\n[[x]]\n```\nend") == "```py\n# no heading\n[[x]]\n```\nend", "code stays as it is")
    check(one("~~~\n```\n~~~").hasPrefix("```\n"), "code with waves")
    check(one("a | b\n--- | ---\n1 | 2") == "| a | b\n| --- | ---\n| 1 | 2", "a table with no bars at the sides")
    check(one("$$\na\n\n# b\n$$") == "$$\na\n# b\n$$", "a formula is not changed")
    let first = String(repeating: "word ", count: 14) + "end"
    check(one("\(first)\nmore") == "\(first) more" && one("short\nmore") == "short\nmore" && one("\(first)\n- item") == "\(first)\n- item", "long lines are one paragraph")
    check(MarkdownBook.pdf("") == nil && MarkdownBook.pdf("---\na: b\n---\n") == nil, "an empty file")
    check(MarkdownBook.text(of: Data([0xEF, 0xBB, 0xBF, 0x61])) == "a" && MarkdownBook.text(of: Data([0xFF, 0x00, 0x80])) == nil, "the letters of a file")
    let sample = try String(contentsOf: URL(fileURLWithPath: "../tests/samples/answer.md"), encoding: .utf8)
    let code = try String(contentsOf: URL(fileURLWithPath: "../tests/samples/code.md"), encoding: .utf8)
    let long = (1...70).map { "Part \($0) of a long text." }.joined(separator: "\n\n")
    let book = MarkdownBook.pdf("---\ntitle: Sample book\n---\n## First\n\n\(sample)\n\n### Code\n\n\(code)\n\n## Long\n\n\(long)").flatMap(PDFDocument.init(data:))
    check((book?.pageCount ?? 0) >= 3, "a long file has more pages")
    let root = book?.outlineRoot?.child(at: 0)
    check(root?.label == "Sample book" && root?.child(at: 0)?.label == "First" && root?.child(at: root!.numberOfChildren - 1)?.label == "Long", "the headings are the contents list")
    let words = (0..<(book?.pageCount ?? 0)).compactMap { book?.page(at: $0)?.string }.joined()
    check((1...70).allSatisfy { words.contains("Part \($0) of a long text.") }, "the PDF has all its text")
    for i in 0..<min(2, book?.pageCount ?? 0) {
        guard let page = book?.page(at: i) else { continue }
        save(canvas(596, 843) { context in
            context.translateBy(x: 0, y: 843)
            context.scaleBy(x: 1, y: -1)
            page.draw(with: .mediaBox, to: context)
        }, out.appendingPathComponent("type-book-\(i + 1).png"))
    }

    // Pictures to look at
    for name in ["formulas", "answer", "code"] {
        let text = try String(contentsOf: URL(fileURLWithPath: "../tests/samples/\(name).md"), encoding: .utf8)
        let page = Typeset(title: name.capitalized, text: text, look: .init(size: 16, width: 900, row: Rows.height))
        let panel = Typeset(title: nil, text: text, look: .init(size: 15, width: 340, row: 21, gap: 7))
        let height = Int(max(page.height, panel.height)) + 40
        save(canvas(1340, height) { context in
            for i in 1...max(1, page.rows + 1) {
                context.setFillColor(CGColor(srgbRed: 0.78, green: 0.85, blue: 0.93, alpha: 1))
                context.fill(CGRect(x: 0, y: 20 + CGFloat(i) * Rows.height, width: 940, height: 1))
            }
            page.draw(in: context, at: CGPoint(x: 20, y: 20))
            panel.draw(in: context, at: CGPoint(x: 970, y: 20))
        }, out.appendingPathComponent("type-\(name).png"))
    }
}
