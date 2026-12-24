import CoreText
import Foundation

/// The LaTeX fonts, and the part of the math font that says how brackets, roots and signs grow.
/// Only Core Text, so that the tests run on a Mac without a simulator.
enum TypeFonts {
    /// The test on the Mac sets this. The app finds the files in its bundle.
    static var folder: URL?

    static func serif(_ size: CGFloat) -> CTFont {
        guard loaded else { return CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil) }
        // Math symbols that the text font does not have come from its partner font.
        let math = CTFontDescriptorCreateWithNameAndSize(mathName, size)
        let look = [kCTFontNameAttribute: "CMUSerif-Roman", kCTFontCascadeListAttribute: [math]] as [CFString: Any]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(look as CFDictionary), size, nil)
    }

    static func math(_ size: CGFloat) -> CTFont { CTFontCreateWithName(mathName, size, nil) }
    static func code(_ size: CGFloat) -> CTFont { CTFontCreateWithName("Menlo-Regular" as CFString, size, nil) }

    private static let mathName = "LatinModernMath-Regular" as CFString

    static let loaded: Bool = {
        // An app playground has no Bundle.module. Its files are in the main bundle or in one inside it.
        let inner = Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? []
        let bundles = [Bundle.main] + inner.compactMap { Bundle(url: $0) }
        for name in ["cmunrm", "latinmodern-math"] {
            let url = folder?.appendingPathComponent("\(name).otf")
                ?? bundles.lazy.compactMap { $0.url(forResource: name, withExtension: "otf") }.first
            if let url { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
        let font = CTFontCreateWithName(mathName, 10, nil)
        return CTFontCopyPostScriptName(font) == mathName
    }()

    /// The sizes of a glyph from small to large, and the parts for a glyph without a limit.
    struct Growth {
        struct Part {
            let glyph: CGGlyph
            let start: Int
            let end: Int
            let advance: Int
            let repeats: Bool
        }

        var sizes: [(glyph: CGGlyph, advance: Int)] = []
        var parts: [Part] = []
    }

    static let table: Table = {
        guard loaded, let data = CTFontCopyTable(math(10), CTFontTableTag(0x4D41_5448), []) as Data? else { return Table(data: Data()) }
        return Table(data: data)
    }()

    /// The OpenType table "MATH". All numbers are in thousandths of the font size.
    struct Table {
        private(set) var tall: [CGGlyph: Growth] = [:]
        private(set) var wide: [CGGlyph: Growth] = [:]
        /// How much the top of a slanted glyph leans to the right.
        private(set) var lean: [CGGlyph: Int] = [:]
        /// Where the center of an accent goes.
        private(set) var accent: [CGGlyph: Int] = [:]

        init(data: Data) {
            let bytes = [UInt8](data)
            func u16(_ at: Int) -> Int { at + 1 < bytes.count && at >= 0 ? Int(bytes[at]) << 8 | Int(bytes[at + 1]) : 0 }
            func i16(_ at: Int) -> Int { Int(Int16(truncatingIfNeeded: u16(at))) }
            guard bytes.count > 10 else { return }

            func coverage(_ at: Int) -> [CGGlyph] {
                let count = u16(at + 2)
                if u16(at) == 1 { return (0..<count).map { CGGlyph(u16(at + 4 + 2 * $0)) } }
                return (0..<count).flatMap { i -> [CGGlyph] in
                    let (first, last) = (u16(at + 4 + 6 * i), u16(at + 6 + 6 * i))
                    return last >= first ? (first...last).map { CGGlyph($0) } : []
                }
            }
            func values(_ at: Int) -> [CGGlyph: Int] {
                Dictionary(zip(coverage(at + u16(at)), (0..<u16(at + 2)).map { i16(at + 4 + 4 * $0) })) { a, _ in a }
            }
            let info = u16(6)
            if u16(info) > 0 { lean = values(info + u16(info)) }
            if u16(info + 2) > 0 { accent = values(info + u16(info + 2)) }

            func growth(_ at: Int) -> Growth {
                var result = Growth()
                for i in 0..<u16(at + 2) { result.sizes.append((CGGlyph(u16(at + 4 + 4 * i)), u16(at + 6 + 4 * i))) }
                if u16(at) > 0 {
                    let parts = at + u16(at)
                    result.parts = (0..<u16(parts + 4)).map { i in
                        let p = parts + 6 + 10 * i
                        return .init(glyph: CGGlyph(u16(p)), start: u16(p + 2), end: u16(p + 4), advance: u16(p + 6), repeats: u16(p + 8) & 1 == 1)
                    }
                }
                return result
            }
            let variants = u16(8)
            let (tallCount, wideCount) = (u16(variants + 6), u16(variants + 8))
            func read(_ coverageAt: Int, _ first: Int, _ count: Int) -> [CGGlyph: Growth] {
                guard u16(coverageAt) > 0 else { return [:] }
                let glyphs = coverage(variants + u16(coverageAt))
                return Dictionary(glyphs.prefix(count).enumerated().map { i, glyph in
                    (glyph, growth(variants + u16(variants + 10 + 2 * (first + i))))
                }) { a, _ in a }
            }
            tall = read(variants + 2, 0, tallCount)
            wide = read(variants + 4, tallCount, wideCount)
        }
    }
}
