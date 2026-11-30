#if canImport(AppKit)
import AppKit
import XCTest
import AgentMarkdown

final class PaintTests: XCTestCase {
    func testTerminalFontRetainsEmphasisAndCodeMetrics() throws {
        let font = try XCTUnwrap(NSFont(name: "Monaco", size: 12))
        var terminal = style
        terminal.font = font
        terminal.boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        terminal.italicFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        let text = render("**bold** and *italic* and `code`", style: terminal)
        func attributes(_ word: String) -> [NSAttributedString.Key: Any] {
            text.attributes(at: (text.string as NSString).range(of: word).location, effectiveRange: nil)
        }
        XCTAssertLessThan(try XCTUnwrap(attributes("bold")[.strokeWidth] as? Double), 0)
        XCTAssertGreaterThan(try XCTUnwrap(attributes("italic")[.obliqueness] as? Double), 0)
        for word in ["bold", "italic", "code"] {
            XCTAssertEqual((attributes(word)[.font] as? NSFont)?.fontName, font.fontName)
        }
        XCTAssertNil(attributes("code")[.strokeWidth])
        XCTAssertNil(attributes("code")[.obliqueness])
    }

    func testHeadingCodeDoesNotInheritSyntheticEmphasis() throws {
        let font = try XCTUnwrap(NSFont(name: "Monaco", size: 12))
        var terminal = style
        terminal.font = font
        terminal.boldFont = font
        let text = render("# Heading `code`", style: terminal)
        XCTAssertNotNil(text.attribute(.strokeWidth, at: 0, effectiveRange: nil))
        let code = (text.string as NSString).range(of: "code").location
        XCTAssertNil(text.attribute(.strokeWidth, at: code, effectiveRange: nil))
        XCTAssertEqual((text.attribute(.font, at: code, effectiveRange: nil) as? NSFont)?.fontName, font.fontName)
    }

    func testCroppedMarkerStaysOnFinalLineForSpanBlocks() {
        XCTAssertEqual(
            render(
                MarkdownDocument(blocks: [.paragraph([Span("body")])]),
                style: style,
                cropped: true
            ).string,
            "body\(AgentMarkdown.croppedMarker)"
        )
        XCTAssertEqual(
            render(
                MarkdownDocument(blocks: [.heading(level: 1, spans: [Span("heading")])]),
                style: style,
                cropped: true
            ).string,
            "heading\(AgentMarkdown.croppedMarker)"
        )
        XCTAssertEqual(
            render(
                MarkdownDocument(blocks: [
                    .bulletList([
                        [Span("one")],
                        [Span("two")]
                    ])
                ]),
                style: style,
                cropped: true
            ).string,
            "•\tone\n•\ttwo\(AgentMarkdown.croppedMarker)"
        )
        XCTAssertEqual(
            render(
                MarkdownDocument(blocks: [
                    .orderedList(start: 3, items: [
                        [Span("three")],
                        [Span("four")]
                    ])
                ]),
                style: style,
                cropped: true
            ).string,
            "3.\tthree\n4.\tfour\(AgentMarkdown.croppedMarker)"
        )
    }

    func testCroppedMarkerUsesOwnTrailingLineForSpanlessBlocks() {
        XCTAssertEqual(
            render(
                MarkdownDocument(blocks: [.codeBlock(language: nil, code: "code")]),
                style: style,
                cropped: true
            ).string,
            "code\n\(AgentMarkdown.croppedMarker)"
        )
        XCTAssertEqual(
            render(
                MarkdownDocument(blocks: [
                    .table(
                        header: [[Span("Header")]],
                        rows: [[[Span("value")]]]
                    )
                ]),
                style: style,
                cropped: true
            ).string,
            "Header\nvalue \n\(AgentMarkdown.croppedMarker)"
        )
    }

    private var style: TerminalStyle {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        return TerminalStyle(
            font: font,
            boldFont: NSFont.monospacedSystemFont(ofSize: 12, weight: .bold),
            italicFont: font,
            textColor: .textColor,
            codeColor: .textColor,
            headingColor: .textColor,
            linkColor: .linkColor,
            markerColor: .textColor,
            lineHeight: 14,
            paragraphSpacing: 0,
            indent: 16
        )
    }
}
#endif
