import AppKit
import AgentMarkdown

// One display row, precomputed by the AppDelegate from its session model so
// the palette never duplicates ordering, status, or naming logic. Rows arrive
// already filtered (hidden and older rows flagged; acked rows present with a
// neutral icon and needsCheck false) and in /state order (engagement MRU).
struct PaletteRow {
    let sessionKey: String
    let mark: StatusMark
    let statusWord: String
    // Amber scheme: the amber mark alone says "needs your input" (no pill);
    // this flag drives the preview's ask-colored bullet and action line.
    let isAsking: Bool
    // Bold title = unread (done/attention/error, unacked).
    let isUnread: Bool
    // Read rows keep their slot but go quiet: regular weight, dim reply.
    let isRead: Bool
    let agent: String
    let name: String
    // Ages tick live (list and Working… runtime), so rows carry the start
    // date rather than a pre-rendered string.
    let ageStart: Date
    let detail: String?
    let reply: String?
    // The emitter cut the exchange at its cap; the breadcrumb and the
    // inline preview show the crop marker.
    let cropped: Bool
    // The action line's "where": derived from origin + host by the delegate
    // (terminal app name, tmux coords, host) - display data, not jump logic.
    let location: String
    // URL-only rows are information. Originless machine rows still offer Jump
    // so Enter can explain the current plain-terminal limitation.
    let jumpable: Bool
    let infoOnly: Bool
    let needsCheck: Bool
    // Drives next-to-check and Tab cycling; display order stays the hub's.
    let engagedDate: Date
    // Discreet session tags render quietly because they are filing aids, not
    // status; `#tag` search matches the same values.
    let tags: [String]
    // User-pinned: draws a quiet pin mark. Order is the hub's (pinned-first);
    // this flag never sorts locally.
    let pinned: Bool
    /// True when the hub confirmed the agent process exited.
    var processStopped = false
    // A hidden session: drawn dimmed under the Hidden divider, and inert (not
    // selectable, not reachable by keys). It resurfaces when the agent speaks
    // again, or on a click that fires `show`.
    var isHidden = false
    /// A live session not engaged inside the hub's horizon, drawn under Older.
    /// Derived from `engaged_ts` at render time, never a stored flag.
    var isOlder = false
    // Dividers are not sessions, so session actions must skip both sections.
    var isDivider = false
    /// Distinguishes Older from Hidden so each divider toggles its own section.
    var isOlderDivider = false
    var hiddenCount = 0
    /// The matching older count, so the divider reflects the current search.
    var olderCount = 0
    /// Explicit recorded relationship; no display-text or process inference.
    var parentSessionKey: String? = nil
    /// Ownership does not assert which in-process worker delegated the task.
    var parentRelation: String? = nil
    /// Parent links are valid only within this machine identity.
    var machineScope = ""
    /// Indentation assigned by the forest projection.
    var treeDepth = 0
    /// Whether the projected row has children.
    var hasChildren = false
    /// Current disclosure state, with search temporarily revealing ancestors.
    var treeExpanded = false
    /// Descendants requiring attention, including collapsed children.
    var childAttention = 0
    /// Descendants actively working.
    var childWorking = 0
    /// Descendants with unread output.
    var childUnread = 0
    /// A recorded parent whose session is unavailable; never a jump target.
    var isTreeContext = false
    /// Explicit parent terminal fallback, separate from the child's identity.
    var jumpSessionKey: String? = nil
    /// An explicit label for a jump that targets an ancestor terminal.
    var parentLocation: String? = nil
}

// Mark tints per the amber scheme: amber = needs your input (act), blue =
// output updated (look), red = failed (fix); neutral gray for ambient work;
// the read ring fades further so dealt-with rows go quiet without losing
// their slot. (Also used by the menu bar menu and status icon dot.)
func markColor(_ mark: StatusMark) -> NSColor {
    switch mark {
    case .attention: return Theme.attention
    case .unread: return .systemBlue
    case .failed: return .systemRed
    case .read: return NSColor.secondaryLabelColor.withAlphaComponent(0.65)
    case .working: return .secondaryLabelColor
    }
}

// MARK: - Theme

private extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

// Colors and metrics come verbatim from palette-interactive.html - the
// approved visual reference. Fixed (not dynamic) colors because the mock is
// dark-only; the panel forces dark appearance to match.
enum Theme {
    static let panelBG = NSColor(hex: 0x202023)
    static let terminalBG = NSColor(hex: 0x101012)
    static let panelBorder = NSColor(white: 1, alpha: 0.125) // #ffffff20
    static let hairline = NSColor(white: 1, alpha: 0.078) // #ffffff14
    static let selection = NSColor(hex: 0x303035)
    static let textMid = NSColor(hex: 0xB5B5BA) // brand, header verbs, glyph strokes
    static let textDim = NSColor(hex: 0x6E6E73) // breadcrumb, footer, action line
    static let title = NSColor(hex: 0xADADB2)
    static let titleUnread = NSColor(hex: 0xEDEDED)
    static let age = NSColor(hex: 0x98989D)
    static let accent = NSColor(hex: 0x0A84FF)
    // A solid badge separates unread counts from tags while keeping white digits legible.
    static let unreadBadge = NSColor(hex: 0x0070E0)
    // Inline code in the preview. A warm tone keeps code visually distinct
    // from links, which share the accent blue and an underline.
    static let codeText = NSColor(hex: 0xE5C07B)
    static let green = NSColor(hex: 0x32D74B)
    static let rust = NSColor(hex: 0xD97757) // claude sunburst
    static let vscode = NSColor(hex: 0x007ACC) // VS Code blue (host mark)
    static let amber = NSColor(hex: 0xE8B339) // Working… line
    // The scheme's "act" temperature (design/amber-scheme.svg) - hotter than
    // the Working… amber so an ask reads distinctly from ambient work.
    static let attention = NSColor(hex: 0xFF9F0A)
    static let keycapBG = NSColor(hex: 0x3A3A3F)
    static let keycapBorder = NSColor(white: 1, alpha: 0.10) // #ffffff1a
    static let keycapText = NSColor(hex: 0xD8D8DC)
    static let caret = NSColor(hex: 0x5A5A5F) // ❯ prefix, read bullet
    static let promptText = NSColor(hex: 0x98989D)
    static let replyText = NSColor(hex: 0xD8D8DC)
    static let readText = NSColor(hex: 0x8E8E93)
    static let spinFaint = NSColor(hex: 0x98989D, alpha: 0.25)
    static let spinArc = NSColor(hex: 0x98989D)
    static let ring = NSColor(hex: 0x98989D, alpha: 0.55)
}

// MARK: - UI scale (jumplist zoom)

// The jumplist zoom (⌘+/⌘−/⌘0). Geometry and font sizes multiply by this
// factor - never a layer transform - so text stays crisp at every step.
// Persisted in UserDefaults per components/specs/settings.html; the menu bar dropdown
// and Settings window deliberately do not scale.
@MainActor
enum PaletteScale {
    static let defaultsKey = "uiScale"
    static let minimum: CGFloat = 0.8
    static let maximum: CGFloat = 1.6
    static let step: CGFloat = 0.1

    static var current: CGFloat {
        let stored = UserDefaults.standard.object(forKey: defaultsKey) as? Double
        return stored.map { clamp(CGFloat($0)) } ?? 1.0
    }

    static func set(_ value: CGFloat) {
        UserDefaults.standard.set(Double(clamp(value)), forKey: defaultsKey)
    }

    // Snap to the 0.1 grid so repeated ⌘+/⌘− steps cannot drift on float error.
    static func clamp(_ value: CGFloat) -> CGFloat {
        min(max((value * 10).rounded() / 10, minimum), maximum)
    }
}

// Scales a design-reference point value (the mock's 1.0× metrics) by the
// current jumplist zoom.
@MainActor
private func s(_ value: CGFloat) -> CGFloat { value * PaletteScale.current }

// MARK: - SVG path support (octocat)

// Minimal SVG path-data parser: just enough commands for the glyph paths in
// the approved mock (the octocat uses M/C/c/s/A/z). Drawing the real path
// beats approximating the mark - there is no octocat SF Symbol.
enum SVGPath {
    static func bezierPath(_ d: String) -> NSBezierPath {
        var scanner = Scanner(d)
        let path = NSBezierPath()
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCubicControl: CGPoint?
        var command: Character?
        while true {
            if let next = scanner.consumeCommand() {
                command = next
            } else if !scanner.hasNumber() {
                break
            }
            guard let cmd = command else { break }
            let relative = cmd.isLowercase
            func point() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            switch Character(cmd.uppercased()) {
            case "M":
                guard let p = point() else { return path }
                path.move(to: p)
                current = p
                subpathStart = p
                // Extra coordinate pairs after a moveto are implicit linetos.
                command = relative ? "l" : "L"
                lastCubicControl = nil
            case "L":
                guard let p = point() else { return path }
                path.line(to: p)
                current = p
                lastCubicControl = nil
            case "H":
                guard let x = scanner.number() else { return path }
                current = CGPoint(x: relative ? current.x + x : x, y: current.y)
                path.line(to: current)
                lastCubicControl = nil
            case "V":
                guard let y = scanner.number() else { return path }
                current = CGPoint(x: current.x, y: relative ? current.y + y : y)
                path.line(to: current)
                lastCubicControl = nil
            case "C":
                guard let c1 = point(), let c2 = point(), let p = point() else { return path }
                path.curve(to: p, controlPoint1: c1, controlPoint2: c2)
                current = p
                lastCubicControl = c2
            case "S":
                // First control point reflects the previous curve's second one.
                let c1 = lastCubicControl.map {
                    CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y)
                } ?? current
                guard let c2 = point(), let p = point() else { return path }
                path.curve(to: p, controlPoint1: c1, controlPoint2: c2)
                current = p
                lastCubicControl = c2
            case "A":
                guard let rx = scanner.number(), let ry = scanner.number(),
                      let rotation = scanner.number(),
                      let largeArc = scanner.number(), let sweep = scanner.number(),
                      let p = point()
                else { return path }
                appendArc(
                    to: path, from: current, to: p, rx: rx, ry: ry,
                    rotationDegrees: rotation, largeArc: largeArc != 0, sweep: sweep != 0
                )
                current = p
                lastCubicControl = nil
            case "Z":
                path.close()
                current = subpathStart
                lastCubicControl = nil
            default:
                return path
            }
        }
        return path
    }

    // Endpoint→center arc conversion (SVG spec F.6.5) then cubic segments of
    // ≤90° - the standard construction, exact enough at glyph scale.
    private static func appendArc(
        to path: NSBezierPath, from p1: CGPoint, to p2: CGPoint,
        rx rxIn: CGFloat, ry ryIn: CGFloat, rotationDegrees: CGFloat,
        largeArc: Bool, sweep: Bool
    ) {
        var rx = abs(rxIn)
        var ry = abs(ryIn)
        guard rx > 0, ry > 0, p1 != p2 else {
            path.line(to: p2)
            return
        }
        let phi = rotationDegrees * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let dx = (p1.x - p2.x) / 2
        let dy = (p1.y - p2.y) / 2
        let x1p = cosPhi * dx + sinPhi * dy
        let y1p = -sinPhi * dx + cosPhi * dy
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let scale = sqrt(lambda)
            rx *= scale
            ry *= scale
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let denominator = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var coefficient = sqrt(max(0, numerator / denominator))
        if largeArc == sweep { coefficient = -coefficient }
        let cxp = coefficient * rx * y1p / ry
        let cyp = -coefficient * ry * x1p / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            var a = acos(min(1, max(-1, dot / len)))
            if ux * vy - uy * vx < 0 { a = -a }
            return a
        }
        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angle(
            (x1p - cxp) / rx, (y1p - cyp) / ry,
            (-x1p - cxp) / rx, (-y1p - cyp) / ry
        )
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        let segmentAngle = delta / CGFloat(segments)
        let k = 4 / 3 * tan(segmentAngle / 4)
        func pointAt(_ t: CGFloat) -> CGPoint {
            CGPoint(
                x: cx + rx * cos(t) * cosPhi - ry * sin(t) * sinPhi,
                y: cy + rx * cos(t) * sinPhi + ry * sin(t) * cosPhi
            )
        }
        func derivativeAt(_ t: CGFloat) -> CGPoint {
            CGPoint(
                x: -rx * sin(t) * cosPhi - ry * cos(t) * sinPhi,
                y: -rx * sin(t) * sinPhi + ry * cos(t) * cosPhi
            )
        }
        var t1 = theta1
        for _ in 0..<segments {
            let t2 = t1 + segmentAngle
            let e1 = pointAt(t1)
            let e2 = pointAt(t2)
            let d1 = derivativeAt(t1)
            let d2 = derivativeAt(t2)
            path.curve(
                to: e2,
                controlPoint1: CGPoint(x: e1.x + k * d1.x, y: e1.y + k * d1.y),
                controlPoint2: CGPoint(x: e2.x - k * d2.x, y: e2.y - k * d2.y)
            )
            t1 = t2
        }
    }

    private struct Scanner {
        private let chars: [Character]
        private var index = 0

        init(_ s: String) { chars = Array(s) }

        private mutating func skipSeparators() {
            while index < chars.count,
                  chars[index] == " " || chars[index] == "," || chars[index].isNewline {
                index += 1
            }
        }

        mutating func consumeCommand() -> Character? {
            skipSeparators()
            guard index < chars.count, chars[index].isLetter else { return nil }
            defer { index += 1 }
            return chars[index]
        }

        mutating func hasNumber() -> Bool {
            skipSeparators()
            guard index < chars.count else { return false }
            let c = chars[index]
            return c.isNumber || c == "." || c == "-" || c == "+"
        }

        // SVG packs numbers tightly (".4.07", "-.01-.53"): a sign or a second
        // dot terminates the current number.
        mutating func number() -> CGFloat? {
            skipSeparators()
            guard index < chars.count else { return nil }
            var text = ""
            if chars[index] == "-" || chars[index] == "+" {
                text.append(chars[index])
                index += 1
            }
            var seenDot = false
            while index < chars.count {
                let c = chars[index]
                if c.isNumber {
                    text.append(c)
                } else if c == ".", !seenDot {
                    seenDot = true
                    text.append(c)
                } else {
                    break
                }
                index += 1
            }
            return Double(text).map { CGFloat($0) }
        }
    }
}

// MARK: - Glyph views

// Brand mark: the beacon, exactly as the menu bar draws it - monochrome,
// one product mark everywhere.
final class BrandGlyphView: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: s(16), height: s(16)) }

    override func draw(_ dirtyRect: NSRect) {
        // Context scale keeps the mock's fixed coordinates while the vector
        // strokes render crisply at any zoom.
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.scaleBy(x: PaletteScale.current, y: PaletteScale.current)
        let center = NSPoint(x: 8, y: 8)
        Theme.textMid.setFill()
        NSBezierPath(
            ovalIn: NSRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)
        ).fill()
        for (radius, opacity) in [(CGFloat(4.6), 0.9), (CGFloat(7.2), 0.55)] {
            Theme.textMid.withAlphaComponent(opacity).setStroke()
            for arcUp in [true, false] {
                let arc = NSBezierPath()
                arc.lineWidth = 1.5
                arc.lineCapStyle = .round
                arc.appendArc(
                    withCenter: center, radius: radius,
                    startAngle: arcUp ? 45 : 225, endAngle: arcUp ? 135 : 315
                )
                arc.stroke()
            }
        }
    }
}

// Agent glyphs per the mock: claude sunburst (rust), opencode terminal with a
// green chevron, github octocat path, pi "π", generic ring. Drawn (not font
// glyphs) so they match the SVG reference at any backing scale.
final class AgentGlyphView: NSView {
    private let agent: String

    // Parsed once: the octocat outline from the mock, 16×16 viewBox.
    private static let octocat = SVGPath.bezierPath(
        "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 "
            + "0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13"
            + "-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07"
            + "-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08"
            + "-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27s1.36.09 2 "
            + ".27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 "
            + "2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 "
            + "2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8z"
    )

    init(agent: String) {
        self.agent = agent
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: s(22), height: s(20)) }

    // Unscaled: the menu bar renders glyphs through image(for:) at this fixed
    // slot - the jumplist zoom must not leak into the dropdown.
    static let slot = NSSize(width: 22, height: 20)

    override func draw(_ dirtyRect: NSRect) {
        // Context scale keeps drawGlyph's fixed coordinates shared with the
        // (unscaled) menu bar while the vectors stay crisp at any zoom.
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.scaleBy(x: PaletteScale.current, y: PaletteScale.current)
        Self.drawGlyph(agent)
    }

    // Shared drawing so the same glyphs render in the jumplist rows (this view)
    // and the menu bar list (rendered to an image below). The context is
    // top-left origin (flipped) in both, so the fixed coordinates line up.
    static func drawGlyph(_ agent: String) {
        // Editor-hosted agents carry a "<host>/<sub>" display name (e.g.
        // cursor/claude, vscode/claude): the editor's mark with the sub-agent
        // badged bottom-right. The bare host name draws the mark alone.
        if agent == "cursor" { drawCursor(); return }
        if agent.hasPrefix("cursor/") {
            drawCursor()
            drawBadge(String(agent.dropFirst("cursor/".count)))
            return
        }
        if agent == "vscode" { drawVSCode(); return }
        if agent.hasPrefix("vscode/") {
            drawVSCode()
            drawBadge(String(agent.dropFirst("vscode/".count)))
            return
        }
        switch agent {
        case "claude": drawClaude()
        case "opencode": drawOpencode()
        case "github": drawGithub()
        case "pi": drawPi()
        case "codex": drawCodex()
        default: drawGeneric()
        }
    }

    // The agent glyph as an NSImage, for NSMenuItem titles which take images,
    // not views.
    static func image(for agent: String) -> NSImage {
        NSImage(size: slot, flipped: true) { _ in
            drawGlyph(agent)
            return true
        }
    }

    private static func drawClaude() {
        // Eight 8pt rays from the center - the sunburst from the mock.
        let center = CGPoint(x: 11, y: 10)
        let path = NSBezierPath()
        path.lineWidth = 2.1
        path.lineCapStyle = .round
        for i in 0..<8 {
            let angle = CGFloat(i) * .pi / 4
            path.move(to: center)
            path.line(to: CGPoint(x: center.x + 8 * cos(angle), y: center.y + 8 * sin(angle)))
        }
        Theme.rust.setStroke()
        path.stroke()
    }

    private static func drawOpencode() {
        // Terminal frame, green prompt chevron, underscore cursor line.
        let frame = NSBezierPath(
            roundedRect: NSRect(x: 2.5, y: 3, width: 17, height: 14), xRadius: 3, yRadius: 3
        )
        frame.lineWidth = 1.6
        Theme.textMid.setStroke()
        frame.stroke()

        let chevron = NSBezierPath()
        chevron.lineWidth = 1.6
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        chevron.move(to: CGPoint(x: 7, y: 8))
        chevron.line(to: CGPoint(x: 10, y: 10.4))
        chevron.line(to: CGPoint(x: 7, y: 12.8))
        Theme.green.setStroke()
        chevron.stroke()

        let cursor = NSBezierPath()
        cursor.lineWidth = 1.6
        cursor.lineCapStyle = .round
        cursor.move(to: CGPoint(x: 12, y: 13))
        cursor.line(to: CGPoint(x: 15.5, y: 13))
        Theme.textMid.setStroke()
        cursor.stroke()
    }

    private static func drawCodex() {
        // A hexagon in OpenAI green - a simple stand-in for Codex's mark.
        let center = CGPoint(x: 11, y: 10)
        let radius: CGFloat = 8
        let path = NSBezierPath()
        for i in 0..<6 {
            let angle = CGFloat(i) * .pi / 3
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            if i == 0 { path.move(to: point) } else { path.line(to: point) }
        }
        path.close()
        path.lineWidth = 1.7
        path.lineJoinStyle = .round
        NSColor(hex: 0x10A37F).setStroke()
        path.stroke()
    }

    private static func drawGithub() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        // 19×19 target from a 16×16 viewBox, centered in the 22×20 slot.
        context.translateBy(x: 1.5, y: 0.5)
        context.scaleBy(x: 19.0 / 16.0, y: 19.0 / 16.0)
        Theme.textMid.setFill()
        Self.octocat.fill()
        context.restoreGState()
    }

    private static func drawPi() {
        let text = NSAttributedString(string: "π", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular),
            .foregroundColor: Theme.accent,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: (22 - size.width) / 2, y: (20 - size.height) / 2))
    }

    private static func drawGeneric() {
        let ring = NSBezierPath(ovalIn: NSRect(x: 4.5, y: 3.5, width: 13, height: 13))
        ring.lineWidth = 1.6
        Theme.textMid.setStroke()
        ring.stroke()
    }

    // Cursor's mark, approximated as an isometric cube (hexagon outline + the
    // three near-corner edges). Placeholder-grade - refined when the Cursor
    // integration lands; enough to read as "Cursor" on the board.
    private static func drawCursor() {
        let c = CGPoint(x: 11, y: 10)
        let r: CGFloat = 6.5
        let dx = r * 0.866, dy = r * 0.5
        let top = CGPoint(x: c.x, y: c.y - r)
        let ur = CGPoint(x: c.x + dx, y: c.y - dy)
        let lr = CGPoint(x: c.x + dx, y: c.y + dy)
        let bot = CGPoint(x: c.x, y: c.y + r)
        let ll = CGPoint(x: c.x - dx, y: c.y + dy)
        let ul = CGPoint(x: c.x - dx, y: c.y - dy)

        let hex = NSBezierPath()
        hex.move(to: top)
        for p in [ur, lr, bot, ll, ul] { hex.line(to: p) }
        hex.close()
        hex.lineWidth = 1.5
        hex.lineJoinStyle = .round
        Theme.textMid.setStroke()
        hex.stroke()

        // The Y - three edges from the near corner (center) to alternating
        // vertices, giving the cube its faces.
        let y = NSBezierPath()
        for p in [top, lr, ll] { y.move(to: c); y.line(to: p) }
        y.lineWidth = 1.5
        y.lineCapStyle = .round
        Theme.textMid.setStroke()
        y.stroke()
    }

    // VS Code's folded-ribbon mark, hand-drawn (not the shipped asset, per the
    // task): a spine on the right with two flaps folding to a point at the
    // left, filled in VS Code blue. Recognizably VS Code without embedding
    // Microsoft's logo - the counterpart to drawCursor for vscode/<sub>.
    private static func drawVSCode() {
        let ribbon = NSBezierPath()
        let points: [CGPoint] = [
            CGPoint(x: 16.5, y: 2.5),   // spine top
            CGPoint(x: 16.5, y: 17.5),  // spine bottom
            CGPoint(x: 9.5, y: 12.3),   // lower inner fold
            CGPoint(x: 5.3, y: 15.2),   // lower flap, outer corner
            CGPoint(x: 3.6, y: 13.9),   // lower flap, tip
            CGPoint(x: 10.6, y: 10.0),  // centre fold
            CGPoint(x: 3.6, y: 6.1),    // upper flap, tip
            CGPoint(x: 5.3, y: 4.8),    // upper flap, outer corner
            CGPoint(x: 9.5, y: 7.7),    // upper inner fold
        ]
        ribbon.move(to: points[0])
        for p in points.dropFirst() { ribbon.line(to: p) }
        ribbon.close()
        ribbon.lineJoinStyle = .round
        Theme.vscode.setFill()
        ribbon.fill()
    }

    // A sub-agent glyph badged into the bottom-right corner over the host mark
    // (Cursor or VS Code) - for an agent hosted in that editor's terminal
    // (cursor/claude, vscode/claude etc).
    private static func drawBadge(_ sub: String) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // Punch a clear halo so the badge reads as a separate mark, not part of
        // the cube's lines.
        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: 11, y: 10, width: 12, height: 12)).fill()
        ctx.restoreGState()
        // Draw the sub glyph scaled into that corner.
        ctx.saveGState()
        ctx.translateBy(x: 10.5, y: 9.5)
        ctx.scaleBy(x: 0.5, y: 0.5)
        drawGlyph(sub)
        ctx.restoreGState()
    }
}


// MARK: - Panel

// Borderless panels cannot become key unless they say so; key status without
// app activation is the whole point of the .nonactivatingPanel palette.
final class PalettePanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { RuntimeConfiguration.current.foreground }

    override func keyDown(with event: NSEvent) {
        // Swallow unhandled keys: a palette must never beep or type-select.
        _ = onKeyDown?(event)
    }
}

// A small amount of custom drawing keeps the status light borderless while
// still giving mouse users the hover and open-state affordance from the spec.
final class PaletteStatusButton: NSButton {
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var isOpen = false {
        didSet { updateBackground() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        self.trackingArea = trackingArea
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateBackground()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isEnabled, bounds.contains(point) else { return nil }
        return self
    }

    private func updateBackground() {
        let alpha: CGFloat = isOpen ? 0.08 : (isHovered ? 0.05 : 0)
        layer?.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
    }
}

// The session list. Right-clicking a row builds a context menu for that row,
// the mouse-discoverable form of the keyboard row actions (pin/rename/hide/
// remove). Keys still belong to the panel (refusesFirstResponder), so this
// only adds the menu.
final class PaletteTableView: NSTableView {
    var onContextMenu: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = row(at: point)
        guard clicked >= 0 else { return nil }
        return onContextMenu?(clicked)
    }
}

@MainActor
final class PaletteController: NSObject {
    private let monitor: HubHealthMonitor
    private let rowsProvider: @MainActor () -> [PaletteRow]
    private let onJump: @MainActor (String) -> Void
    private let onHide: @MainActor (String) -> Void
    // Unhide a session (fires `show`), used by a click on a hidden row.
    private let onShow: @MainActor (String) -> Void
    private let onRemove: @MainActor (String) -> Void
    private let onLabel: @MainActor (String, String) -> Void
    // Desired pinned state (true = pin, false = unpin) for the given session.
    private let onPin: @MainActor (String, Bool) -> Void
    private let onSettings: @MainActor (SettingsTab?) -> Void
    private let onOpen: @MainActor () -> Void
    // Runs a contents search against the hub. Returns why there are no results
    // as well as the results themselves, so the panel can tell "off" and "this
    // hub does not serve search" apart from "nothing matched".
    var searchProvider: (@MainActor (String, Int) async -> SearchAvailability)?
    /// Index progress, so the search row can say when results are incomplete.
    var searchStatusProvider: (@MainActor () async -> SearchIndexStatus?)?

    // All rows from the provider, and the slice that survives the search
    // filter - every selection/cycle operation works on the filtered view.
    private var allRows: [PaletteRow] = []
    private var treeExpansion = SessionTreeExpansion()
    private var sessionForest = SessionForest([])
    private var rows: [PaletteRow] = []
    private var visibleCount = 0
    // Revealed older rows remain selectable across the intervening divider.
    private var selectableIndices: [Int] = []
    // Whether the Hidden section is expanded. A search reveals it regardless.
    private var hiddenExpanded = false
    // Whether the Older section is expanded. A search reveals it regardless.
    private var olderExpanded = false
    private var query = ""
    // Contents search is an explicit second mode entered with Command-Return,
    // so filtering the live board never turns into an archive query by accident.
    private var contentMode = false
    private var contentResults: [SearchResult] = []
    // Complete matching-turn count. This is independent of the 50 grouped
    // session rows returned for display.
    private var contentHitCount: Int?
    // Typing must not issue one request per keystroke: each count is an HTTP
    // round trip, cheap but not free.
    private var hitCountWork: DispatchWorkItem?
    // Whether the hub behind this panel serves search at all.
    private var searchServed = false
    // Percent complete while the index builds, nil once it is current.
    private var indexPercent: Int?
    // The ended result the user pressed return on, which is shown its resume
    // instructions rather than being resumed for them.
    private var resumeHintUuid: String?
    private var shortcutsButton: NSButton!
    private var shortcutsPopover: NSView?
    private var reconnectButton: NSButton!
    private var reconnecting = false
    /// Retry the local hub connection and refresh the board.
    var onReconnect: (() async -> Void)?
    private var headerVerbs: NSStackView!
    private var panel: PalettePanel!
    private var tableView: NSTableView!
    private var emptyLabel: NSTextField!
    private var emptyContentsButton: NSButton!
    private var listHeading: NSTextField!
    private var contentsSummaryLabel: NSTextField!
    private var listBorder: NSView!
    private var previewView: NSView!
    private var listWidthConstraint: NSLayoutConstraint!
    private var listScrollTopConstraint: NSLayoutConstraint!
    private var termLabel: NSTextField!
    private var termScrollView: NSScrollView!
    // Working sessions redraw once a second, so tailing depends on a changed
    // session or document height instead of every attributed-string update.
    private var previewSessionKey: String?
    private var previewQuery = ""
    private var previewContentHeight: CGFloat = 0
    // The preview reads history from the hub, not from the row, so it is
    // fetched per selection and cached until the palette closes. A row with no
    // history yet falls back to its own breadcrumb.
    var exchangeProvider: ((String, Int) async -> [Exchange])?
    private var exchangeCache: [String: [Exchange]] = [:]
    private var exchangeRequest: [String: Bool] = [:]
    // Generation invalidation prevents a slow fetch from restoring history
    // after a close or reload.
    private var exchangeGeneration = 0
    private var actionRow: NSStackView!
    private var actionLabel: NSTextField!
    private var unsupportedJumpKey: String?
    private var searchField: NSTextField!
    private var labelBar: NSView!
    private var labelField: NSTextField!
    private var statusLightButton: PaletteStatusButton!
    private var statusLightDot: NSView!
    private var statusLightLabel: NSTextField!
    private var statusPopover: NSView!
    private var statusPopoverRows: NSStackView!
    private var statusPopoverOpen = false
    // Typing goes to the search field (its field editor is first responder);
    // a local monitor intercepts the command keys (⌃j/⌃k/⌃x/⌃r/⌃1-9/⌃⌫,
    // arrows, tab, ↩, esc) before the field editor sees them.
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    // The session being renamed; nil when the label editor is closed. Held by
    // key, not row index, so an SSE reload mid-edit cannot retarget the rename.
    private var labelEditingKey: String?
    private var tickTimer: Timer?
    private var spinIndex = 0

    // Working-state glyphs cycled once per second, matching the mock.
    // Braille, the CLI convention: the preview pane imitates a terminal, so a
    // glyph belongs there where the row uses the platform's own indicator. The
    // set it replaced was Claude Code's statusline spinner, which is the wrong
    // mark to wear on a codex or cursor session.
    private static let spinGlyphs = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
    private static let feedbackURL = URL(string: "https://github.com/dwmkerr/signalbox/issues/67")!

    // Reference geometry from hub-jumplist.html, multiplied by the current zoom.
    private static var panelSize: NSSize { NSSize(width: s(960), height: s(500)) }
    private static var headerHeight: CGFloat { s(50) }
    private static var footerHeight: CGFloat { s(30) }
    private static var listWidth: CGFloat { s(365) }
    private static var cornerRadius: CGFloat { s(16) }
    private static var rowHeight: CGFloat { s(51) }

    init(
        monitor: HubHealthMonitor,
        rowsProvider: @escaping @MainActor () -> [PaletteRow],
        onJump: @escaping @MainActor (String) -> Void,
        onHide: @escaping @MainActor (String) -> Void,
        onShow: @escaping @MainActor (String) -> Void,
        onRemove: @escaping @MainActor (String) -> Void,
        onLabel: @escaping @MainActor (String, String) -> Void,
        onPin: @escaping @MainActor (String, Bool) -> Void,
        onSettings: @escaping @MainActor (SettingsTab?) -> Void,
        onOpen: @escaping @MainActor () -> Void
    ) {
        self.monitor = monitor
        self.rowsProvider = rowsProvider
        self.onJump = onJump
        self.onHide = onHide
        self.onShow = onShow
        self.onRemove = onRemove
        self.onLabel = onLabel
        self.onPin = onPin
        self.onSettings = onSettings
        self.onOpen = onOpen
        super.init()
        buildPanel()
    }

    // MARK: - Show / hide

    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    func show() {
        // Every open starts with an empty search (Raycast/Spotlight model).
        hitCountWork?.cancel()
        searchField.stringValue = ""
        query = ""
        olderExpanded = false
        contentMode = false
        contentResults = []
        contentHitCount = nil
        searchServed = false
        indexPercent = nil
        resumeHintUuid = nil
        updateContentLayout()
        updateSearchChrome()
        reload(preservingSelection: false)
        restorePosition()
        startTicking()
        applyHubStatus()
        monitor.begin("palette") { [weak self] in self?.applyHubStatus() }
        // Nonactivating panel takes key focus while the previous app stays
        // active - Spotlight's pattern. Never call NSApp.activate here.
        WindowPresentation.show(panel)
        guard RuntimeConfiguration.current.foreground else { return }
        panel.makeFirstResponder(searchField)
        onOpen()
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Local monitors always fire on the main thread; NSEvent just
                // lacks a Sendable annotation to prove it, so only a Bool
                // (consumed or not) crosses the assumeIsolated boundary.
                nonisolated(unsafe) let event = event
                let consumed = MainActor.assumeIsolated {
                    self.map { $0.handleMonitoredKey(event) == nil } ?? false
                }
                return consumed ? nil : event
            }
        }
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) {
                [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.handleMonitoredMouseDown(event) }
                return event
            }
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        exchangeGeneration += 1
        exchangeCache.removeAll()
        exchangeRequest.removeAll()
        previewSessionKey = nil
        previewContentHeight = 0
        unsupportedJumpKey = nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        closeStatusPopover()
        closeShortcuts()
        monitor.end("palette")
        cancelLabelEdit()
        stopTicking()
        panel.orderOut(nil)
    }

    /// Called by the AppDelegate on every SSE-driven state change: both panes
    /// refresh (the preview re-renders from the reloaded selection).
    func reloadIfVisible() {
        guard panel.isVisible else { return }
        reload(preservingSelection: true)
    }

    // MARK: - Data

    private func reload(preservingSelection: Bool) {
        exchangeGeneration += 1
        exchangeCache.removeAll()
        exchangeRequest.removeAll()
        let previousKey = selectedKey()
        let previousIndex = tableView.selectedRow
        allRows = rowsProvider()
        rows = composeRows()
        tableView.reloadData()
        updateEmptyState()
        if contentMode {
            if !contentResults.isEmpty {
                select(min(max(previousIndex, 0), contentResults.count - 1))
            }
            return
        }
        if selectableIndices.isEmpty {
            tableView.deselectAll(nil)
            renderPreview()
            return
        }
        if preservingSelection,
           let previousKey,
           let index = rows.firstIndex(where: {
               $0.sessionKey == previousKey && !$0.isHidden && !$0.isDivider
           }) {
            // Never move the cursor under the user: follow the session_key
            // across reorders.
            select(index)
        } else if preservingSelection {
            // The selected row vanished (hidden or removed): land on the
            // round-robin next thing to deal with, else hold position.
            if let next = nextToCheckIndex() {
                select(next)
            } else if let index = selectableIndices.first(where: { $0 >= previousIndex })
                ?? selectableIndices.last {
                select(index)
            }
        } else if !selectableIndices.isEmpty {
            select(defaultSelectionIndex())
        }
        // selectRowIndexes only notifies on change; re-render explicitly so an
        // SSE update to the already-selected session reaches the preview.
        renderPreview()
    }

    // Naming a session takes priority over unread output that mentions it.
    // Within equally strong matches, keep the board's unread-first selection.
    private func defaultSelectionIndex() -> Int {
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty && !q.hasPrefix("#") {
            let named = selectableIndices.filter {
                !rows[$0].isTreeContext && rows[$0].name.localizedCaseInsensitiveContains(q)
            }
            let exact = named.filter { rows[$0].name.localizedCaseInsensitiveCompare(q) == .orderedSame }
            let preferred = exact.isEmpty ? named : exact
            if let index = preferred.first(where: { rows[$0].needsCheck }) ?? preferred.first {
                return index
            }
        }
        return nextToCheckIndex() ?? selectableIndices.first(where: { matchesQuery(rows[$0]) }) ?? selectableIndices.first ?? -1
    }

    // MARK: - Search

    // The filter matches what the row shows: name, prompt breadcrumb, agent.
    // A `#tag` query switches to tag mode - the discreet, no-new-UI way to
    // narrow the board to one tag (e.g. `#demo`); clearing it restores all.
    // Does a row survive the current search? An empty query matches everything;
    // a `#tag` query narrows to that tag.
    private func matchesQuery(_ row: PaletteRow) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if q.hasPrefix("#") {
            let tag = String(q.dropFirst()).trimmingCharacters(in: .whitespaces)
            guard !tag.isEmpty else { return true }
            return row.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
        }
        return row.name.localizedCaseInsensitiveContains(q)
            || (row.detail ?? "").localizedCaseInsensitiveContains(q)
            || (row.reply ?? "").localizedCaseInsensitiveContains(q)
            || row.agent.localizedCaseInsensitiveContains(q)
    }

    // Visible, Older, then Hidden keeps explicit dismissal separate from age.
    // A search reveals matching rows inside either collapsed section so the
    // board never hides what it knows about. Older has no zero-state divider:
    // automatic ageing adds no information when there is nothing older.
    private func contextRow(key: String, scope: String) -> PaletteRow {
        var row = PaletteRow(
            sessionKey: key, mark: .read, statusWord: "unavailable", isAsking: false,
            isUnread: false, isRead: true, agent: "", name: "Parent session unavailable",
            ageStart: Date(), detail: nil, reply: nil, cropped: false, location: "",
            jumpable: false, infoOnly: true, needsCheck: false, engagedDate: .distantPast,
            tags: [], pinned: false
        )
        row.isTreeContext = true
        row.machineScope = scope
        return row
    }

    private func composeRows() -> [PaletteRow] {
        var indexed = Dictionary(allRows.map { ($0.sessionKey, $0) }, uniquingKeysWith: { first, _ in first })
        var nodes: [SessionTreeNode] = []
        for row in allRows {
            var parent: String?
            if let key = row.parentSessionKey, key != row.sessionKey {
                if let owner = indexed[key], owner.machineScope == row.machineScope {
                    parent = key
                } else {
                    let contextKey = "tree-context:" + row.machineScope + ":" + key
                    if indexed[contextKey] == nil {
                        indexed[contextKey] = contextRow(key: contextKey, scope: row.machineScope)
                        nodes.append(SessionTreeNode(key: contextKey, parent: nil))
                    }
                    parent = contextKey
                }
            }
            nodes.append(SessionTreeNode(key: row.sessionKey, parent: parent))
        }
        sessionForest = SessionForest(nodes)
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let matches = Set(allRows.filter { matchesQuery($0) }.map(\.sessionKey))
        var included = matches
        for key in matches { included.formUnion(sessionForest.ancestors(of: key)) }
        var sections: [[PaletteRow]] = [[], [], []]
        for root in sessionForest.roots {
            let memberKeys = [root] + sessionForest.descendants(of: root)
            let members = memberKeys.compactMap { indexed[$0] }.filter { !$0.isTreeContext }
            guard memberKeys.contains(where: { included.contains($0) }) else { continue }
            let section = members.contains(where: { !$0.isHidden && !$0.isOlder }) ? 0
                : members.contains(where: { !$0.isHidden }) ? 1 : 2
            func append(_ key: String, depth: Int, targetSection: Int) {
                guard included.contains(key), var row = indexed[key] else { return }
                let children = (sessionForest.children[key] ?? []).filter { included.contains($0) }
                let descendants = sessionForest.descendants(of: key).compactMap { indexed[$0] }.filter { !$0.isHidden }
                // Dismissed branches belong under Hidden even when a sibling is
                // still active. Keep dismissed ancestors only as path context.
                if row.isHidden && targetSection != 2 && descendants.isEmpty {
                    append(key, depth: 0, targetSection: 2)
                    return
                }
                row.treeDepth = depth
                row.hasChildren = !children.isEmpty
                row.treeExpanded = treeExpansion.isExpanded(key, searching: searching)
                row.childAttention = descendants.filter { $0.isAsking || $0.mark == .failed && $0.needsCheck }.count
                row.childWorking = descendants.filter { $0.mark == .working }.count
                row.childUnread = descendants.filter { $0.needsCheck && !$0.isAsking }.count
                row.parentSessionKey = sessionForest.parents[key]
                if row.isHidden && targetSection != 2 && !children.isEmpty { row.isHidden = false; row.isTreeContext = true }
                if row.isTreeContext && targetSection == 2 { row.isHidden = true }
                if !row.jumpable && !row.isTreeContext {
                    for ancestor in sessionForest.ancestors(of: key) {
                        if let parent = indexed[ancestor], parent.jumpable {
                            row.jumpSessionKey = parent.sessionKey
                            row.parentLocation = "Jump to parent terminal: " + parent.name
                            break
                        }
                    }
                }
                sections[targetSection].append(row)
                if row.treeExpanded { for child in children { append(child, depth: depth + 1, targetSection: targetSection) } }
            }
            append(root, depth: 0, targetSection: section)
        }
        visibleCount = sections[0].count
        var display = sections[0]
        func divider(older: Bool, count: Int) -> PaletteRow {
            var row = contextRow(key: "", scope: "")
            row.isTreeContext = false
            row.isDivider = true
            row.isOlderDivider = older
            row.olderCount = older ? count : 0
            row.hiddenCount = older ? 0 : count
            return row
        }
        if !sections[1].isEmpty {
            display.append(divider(older: true, count: sections[1].count))
            if olderExpanded || searching { display.append(contentsOf: sections[1]) }
        }
        if !matches.isEmpty {
            display.append(divider(older: false, count: sections[2].count))
            if hiddenExpanded || searching { display.append(contentsOf: sections[2]) }
        }
        selectableIndices = display.indices.filter { !display[$0].isDivider && !display[$0].isHidden }
        return display
    }

    private func toggleTree(_ key: String) {
        treeExpansion.toggle(key)
        reload(preservingSelection: true)
        if let index = rows.firstIndex(where: { $0.sessionKey == key }) { select(index) }
        panel.makeFirstResponder(searchField)
    }

    private func navigateTree(expand: Bool) {
        guard !contentMode, query.isEmpty, rows.indices.contains(tableView.selectedRow) else { return }
        let row = rows[tableView.selectedRow]
        if expand {
            if row.hasChildren && !row.treeExpanded { toggleTree(row.sessionKey) }
            else if row.hasChildren, let child = sessionForest.children[row.sessionKey]?.first,
                    let index = rows.firstIndex(where: { $0.sessionKey == child }) { select(index) }
        } else if row.hasChildren && row.treeExpanded { toggleTree(row.sessionKey) }
        else if let parent = row.parentSessionKey, let index = rows.firstIndex(where: { $0.sessionKey == parent }) { select(index) }
    }


    // Query edits select the strongest match; live updates preserve the cursor.
    private func applyQuery(_ newQuery: String) {
        query = newQuery
        // Editing the query leaves contents mode: the results on screen answer
        // the old query, and silently re-running the new one against
        // transcripts would be a query the user never asked for.
        if contentMode { exitContentMode(reload: false) }
        rows = composeRows()
        tableView.reloadData()
        updateEmptyState()
        if !selectableIndices.isEmpty {
            select(defaultSelectionIndex())
        } else {
            tableView.deselectAll(nil)
        }
        renderPreview()
        scheduleHitCount()
    }

    // MARK: - Contents search

    // The header count trails typing rather than racing it: every update is an
    // HTTP round trip even though the indexed query itself is cheap.
    private func scheduleHitCount() {
        hitCountWork?.cancel()
        contentHitCount = nil
        contentResults = []
        searchServed = false
        indexPercent = nil
        updateSearchChrome()
        updateEmptyState()
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, !term.hasPrefix("#") else {
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { @MainActor in await self.refreshHitCount(term) }
        }
        hitCountWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    // Asked alongside the hit count rather than on a timer: the only moment the
    // build state matters is when someone is about to search.
    private func refreshIndexProgress() async {
        guard let searchStatusProvider else { return }
        guard let status = await searchStatusProvider(), status.filesPending > 0 else {
            indexPercent = nil
            return
        }
        let total = status.filesKnown + status.filesPending
        guard total > 0 else { indexPercent = nil; return }
        indexPercent = Int((Double(status.filesKnown) / Double(total)) * 100)
    }

    private func refreshHitCount(_ term: String) async {
        guard let searchProvider else { return }
        await refreshIndexProgress()
        let outcome = await searchProvider(term, Self.contentResultLimit)
        // The field may have moved on while the request was in flight.
        guard term == query.trimmingCharacters(in: .whitespaces) else { return }
        switch outcome {
        case .available(let response):
            searchServed = true
            contentHitCount = response.totalHits
            contentResults = response.results
        case .disabled, .notSupported, .unreachable:
            // An affordance that always fails is worse than no affordance.
            searchServed = false
            contentHitCount = nil
            contentResults = []
        }
        updateSearchChrome()
        updateEmptyState()
    }

    // The hub caps a search response at 50 sessions; asking for more would be
    // discarded there.
    private static let contentResultLimit = 50

    private func matchSummary(_ count: Int) -> String {
        "\(count) \(count == 1 ? "match" : "matches") in session contents"
    }

    // The main bar owns the transcript-search affordance. Keeping it out of
    // the table means Return can always retain its simple "jump" meaning.
    private func updateSearchChrome() {
        guard headerVerbs != nil else { return }
        headerVerbs.arrangedSubviews.forEach {
            headerVerbs.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        func label(_ text: String, color: NSColor = Theme.textMid) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: s(12))
            field.textColor = color
            field.setContentCompressionResistancePriority(.required, for: .horizontal)
            return field
        }

        if contentMode {
            headerVerbs.addArrangedSubview(headerAction("Open"))
            headerVerbs.addArrangedSubview(Self.keycap("↩"))
            return
        }

        let term = query.trimmingCharacters(in: .whitespaces)
        if searchServed, !term.isEmpty, !term.hasPrefix("#") {
            let summary = contentHitCount.map(matchSummary)
                ?? indexPercent.map { "indexing \($0)%" }
                ?? "search session contents"
            headerVerbs.addArrangedSubview(label(summary, color: Theme.age))
            headerVerbs.addArrangedSubview(Self.keycap("⌘↩"))
        } else if rows.indices.contains(tableView.selectedRow), rows[tableView.selectedRow].isTreeContext {
            headerVerbs.addArrangedSubview(label("Hide branch"))
            headerVerbs.addArrangedSubview(Self.keycap("⌃X"))
            headerVerbs.addArrangedSubview(label("Remove branch"))
            headerVerbs.addArrangedSubview(Self.keycap("⌃⌫"))
        } else {
            headerVerbs.addArrangedSubview(headerAction("Jump"))
            headerVerbs.addArrangedSubview(Self.keycap("↩"))
        }
    }

    private func headerAction(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(jumpFromHeader))
        button.isBordered = false
        button.font = .systemFont(ofSize: s(12))
        button.contentTintColor = Theme.textMid
        button.setAccessibilityIdentifier("palette-jump")
        button.isEnabled = contentMode ? !contentResults.isEmpty : selectedKey() != nil
        if rows.indices.contains(tableView.selectedRow), !contentMode {
            let row = rows[tableView.selectedRow]
            button.toolTip = row.parentLocation ?? row.location
        }
        return button
    }

    @objc private func jumpFromHeader() {
        if contentMode { activateContentResult(tableView.selectedRow) } else { jumpSelected() }
    }

    private func updateEmptyState() {
        guard emptyLabel != nil, emptyContentsButton != nil else { return }
        let isEmpty = contentMode ? contentResults.isEmpty : rows.isEmpty
        emptyLabel.isHidden = !isEmpty
        emptyContentsButton.isHidden = true

        if contentMode {
            emptyLabel.stringValue = "No sessions contain that"
            return
        }

        let term = query.trimmingCharacters(in: .whitespaces)
        emptyLabel.stringValue = term.isEmpty ? "No sessions" : "No live sessions match"
        guard isEmpty, searchServed, !term.isEmpty, !term.hasPrefix("#"),
              let count = contentHitCount, count > 0 else { return }

        let title = NSMutableAttributedString(string: matchSummary(count), attributes: [
            .font: NSFont.systemFont(ofSize: s(12)),
            .foregroundColor: Theme.textMid,
        ])
        title.append(NSAttributedString(string: "\n⌘↩  Show results", attributes: [
            .font: NSFont.systemFont(ofSize: s(10.5)),
            .foregroundColor: Theme.textDim,
        ]))
        emptyContentsButton.attributedTitle = title
        emptyContentsButton.isHidden = false
    }

    private func updateContentLayout() {
        guard listWidthConstraint != nil else { return }
        listWidthConstraint.constant = contentMode ? Self.panelSize.width : Self.listWidth
        previewView.isHidden = contentMode
        listBorder.isHidden = contentMode
        listHeading.isHidden = !contentMode
        listScrollTopConstraint.constant = s(contentMode ? 44 : 10)
        listHeading.attributedStringValue = NSAttributedString(
            string: contentMode ? "SESSION CONTENTS" : "SESSIONS",
            attributes: [
                .font: NSFont.systemFont(ofSize: s(10), weight: .semibold),
                .foregroundColor: Theme.textDim,
                .kern: s(1.5),
            ]
        )
        contentsSummaryLabel.stringValue = contentHitCount.map(matchSummary) ?? ""
        contentsSummaryLabel.isHidden = !contentMode
        if let column = tableView.tableColumns.first {
            column.width = contentMode ? Self.panelSize.width : Self.listWidth
        }
        updateSearchChrome()
    }

    @objc private func emptyContentsClicked() {
        enterContentMode()
    }

    // An ended session has no window to raise. Rather than resume the agent on
    // the user's behalf, which would start work they did not ask for, the panel
    // shows the command that picks the conversation back up.
    private func showResumeHint(for hit: SearchResult, at index: Int) {
        resumeHintUuid = resumeHintUuid == hit.sessionUuid ? nil : hit.sessionUuid
        tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: index))
        tableView.reloadData(forRowIndexes: IndexSet(integer: index), columnIndexes: IndexSet(integer: 0))
    }

    // The command that reopens an ended session, per agent. Empty when the
    // agent has no documented resume, in which case the preview says so instead
    // of printing something that will not work.
    private func resumeCommand(for hit: SearchResult) -> String {
        switch hit.agent {
        case "claude": return "claude --resume \(hit.sessionUuid)"
        case "codex": return "codex resume \(hit.sessionUuid)"
        default: return ""
        }
    }

    private func enterContentMode() {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard searchServed, !term.isEmpty, !term.hasPrefix("#") else { return }
        contentMode = true
        resumeHintUuid = nil
        updateContentLayout()
        tableView.reloadData()
        updateEmptyState()
        if !contentResults.isEmpty { select(0) }
    }

    private func exitContentMode(reload: Bool = true) {
        contentMode = false
        resumeHintUuid = nil
        updateContentLayout()
        guard reload else { return }
        rows = composeRows()
        tableView.reloadData()
        updateEmptyState()
        if !selectableIndices.isEmpty {
            select(defaultSelectionIndex())
        } else {
            tableView.deselectAll(nil)
        }
        renderPreview()
    }

    // Acting on a contents hit: a live session jumps, exactly as its board row
    // would. An ended one has no window to raise, so the panel says how to pick
    // the conversation back up instead of pretending it can.
    private func activateContentResult(_ index: Int) {
        guard contentResults.indices.contains(index) else { return }
        let hit = contentResults[index]
        if hit.isLive, let key = hit.sessionKey {
            onJump(key)
            hide()
            return
        }
        showResumeHint(for: hit, at: index)
    }

    private func clearQuery() {
        searchField.stringValue = ""
        applyQuery("")
    }

    // "Next to check": the first unread row from the top - reading order, so
    // where the cursor lands is always where the eye already is.
    private func nextToCheckIndex(excluding keys: Set<String> = []) -> Int? {
        rows.indices.first {
            rows[$0].needsCheck && !rows[$0].isHidden && !rows[$0].isDivider
                && !keys.contains(rows[$0].sessionKey) && matchesQuery(rows[$0])
        }
    }

    private func selectedKey() -> String? {
        guard !contentMode else { return nil }
        let index = tableView.selectedRow
        guard rows.indices.contains(index), !rows[index].isHidden, !rows[index].isDivider, !rows[index].isTreeContext else { return nil }
        return rows[index].sessionKey
    }

    private func select(_ index: Int) {
        let valid = contentMode ? contentResults.indices.contains(index) : selectableIndices.contains(index)
        guard valid else { return }
        tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tableView.scrollRowToVisible(index)
    }

    // MARK: - Live ticking

    // The mock's ages, spinner glyph, and Working… runtime advance every
    // second; one timer drives all three, and only while the panel shows.
    private func startTicking() {
        stopTicking()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func tick() {
        guard !contentMode else { return }
        spinIndex = (spinIndex + 1) % Self.spinGlyphs.count
        let now = Date()
        tableView.enumerateAvailableRowViews { rowView, _ in
            (rowView.view(atColumn: 0) as? SessionCellView)?.tick(now: now)
        }
        // Only the working preview shows a moving glyph/runtime; static
        // previews would just re-render identically.
        let index = tableView.selectedRow
        if rows.indices.contains(index), rows[index].mark == .working {
            renderPreview(now: now)
        }
    }

    // MARK: - Keys

    // Typing is searching, so list commands take ⌃ (⌃j/⌃k/⌃1-9/⌃r/⌃x/⌃⌫);
    // arrows, tab, ↩ and esc stay bare. Anything unhandled falls through to
    // the search field's editor. Returns nil when the event was consumed.
    private func handleMonitoredKey(_ event: NSEvent) -> NSEvent? {
        if event.keyCode == 36 || event.keyCode == 76 {
            NSLog("Signalbox: Return received (palette window: %d, editing label: %d)", event.window === panel, labelEditingKey != nil)
        }
        guard event.window === panel else { return event }
        if event.keyCode == 53, shortcutsPopover != nil {
            closeShortcuts()
            return nil
        }
        // While the label editor is up its field delegate owns ↩/esc; the
        // list must not react underneath the rename.
        guard labelEditingKey == nil else { return event }
        let ctrl = event.modifierFlags.contains(.control)
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let commandReturn = (event.keyCode == 36 || event.keyCode == 76)
            && flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option)
        if query.isEmpty, event.characters == "?", !flags.contains(.command), !flags.contains(.control), !flags.contains(.option) {
            toggleShortcuts()
            return nil
        }
        if commandReturn {
            if !contentMode { enterContentMode() }
            return nil
        }
        if unsupportedJumpKey != nil,
           !flags.contains(.control), !flags.contains(.command), !flags.contains(.option),
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            NSWorkspace.shared.open(Self.feedbackURL)
            return nil
        }
        switch event.keyCode {
        case 53: // esc steps back out: contents mode, then the query, then close
            if statusPopoverOpen {
                closeStatusPopover()
                return nil
            }
            if contentMode {
                exitContentMode()
                return nil
            }
            if query.isEmpty { hide() } else { clearQuery() }
            return nil
        case 36, 76: // return / keypad enter
            if contentMode {
                activateContentResult(tableView.selectedRow)
                return nil
            }
            jumpSelected()
            return nil
        case 48: // tab
            if !contentMode { cycleNeedsCheck() }
            return nil
        case 51 where ctrl, 117 where ctrl: // ⌃⌫ / ⌃⌦ (bare delete edits the search)
            if !contentMode { removeSelected() }
            return nil
        case 123 where query.isEmpty && !contentMode: navigateTree(expand: false); return nil
        case 124 where query.isEmpty && !contentMode: navigateTree(expand: true); return nil
        case 125: moveSelection(1); return nil // down arrow
        case 126: moveSelection(-1); return nil // up arrow
        default: break
        }
        // Bare-⌘ commands: ⌘, settings (the macOS convention, mirroring the
        // shortcuts popover) and ⌘+/⌘−/⌘0 zoom. ⌃/⌥ combinations fall through so
        // they cannot shadow other bindings.
        if event.modifierFlags.contains(.command),
           !event.modifierFlags.contains(.control),
           !event.modifierFlags.contains(.option),
           let chars = event.charactersIgnoringModifiers {
            switch chars {
            case ",":
                settingsClicked()
                return nil
            // "=" is the +/= key unshifted - ⌘= must zoom in like ⌘+.
            case "=", "+":
                setZoom(PaletteScale.current + PaletteScale.step)
                return nil
            case "-":
                setZoom(PaletteScale.current - PaletteScale.step)
                return nil
            case "0":
                setZoom(1.0)
                return nil
            default:
                break
            }
        }
        guard ctrl, let chars = event.charactersIgnoringModifiers else { return event }
        switch chars {
        case "j": moveSelection(1)
        case "k": moveSelection(-1)
        case "x" where !contentMode: hideSelected()
        case "r" where !contentMode: beginLabelEdit()
        case "p" where !contentMode: togglePinSelected()
        default:
            if contentMode { return nil }
            guard let digit = Int(chars), (1...9).contains(digit), digit <= selectableIndices.count else {
                return event
            }
            jumpRow(selectableIndices[digit - 1])
        }
        return nil
    }

    private func handleMonitoredMouseDown(_ event: NSEvent) {
        guard event.window === panel else { return }
        if let shortcutsPopover {
            let inButton = shortcutsButton.bounds.contains(shortcutsButton.convert(event.locationInWindow, from: nil))
            let inPopover = shortcutsPopover.bounds.contains(shortcutsPopover.convert(event.locationInWindow, from: nil))
            if !inButton && !inPopover { closeShortcuts() }
        }
        guard statusPopoverOpen else { return }
        let inLight = statusLightButton.bounds.contains(
            statusLightButton.convert(event.locationInWindow, from: nil)
        )
        let inPopover = statusPopover.bounds.contains(
            statusPopover.convert(event.locationInWindow, from: nil)
        )
        if !inLight && !inPopover { closeStatusPopover() }
    }

    private func moveSelection(_ delta: Int) {
        let indices = contentMode ? Array(contentResults.indices) : selectableIndices
        guard !indices.isEmpty else { return }
        let position = indices.firstIndex(of: tableView.selectedRow) ?? 0
        select(indices[min(max(position + delta, 0), indices.count - 1)])
    }

    // Tab cycles unread rows in list order, top to bottom - same reading
    // order as the topmost-unread default selection.
    private func cycleNeedsCheck() {
        let candidates = allRows.filter { $0.needsCheck && !$0.isHidden && matchesQuery($0) }
        guard !candidates.isEmpty else { return }
        let current = selectedKey()
        let next = candidates[((candidates.firstIndex(where: { $0.sessionKey == current }) ?? -1) + 1) % candidates.count]
        treeExpansion.reveal(ancestors: sessionForest.ancestors(of: next.sessionKey))
        if next.isOlder { olderExpanded = true }
        reload(preservingSelection: true)
        if let index = rows.firstIndex(where: { $0.sessionKey == next.sessionKey }) { select(index) }
    }

    private func jumpSelected() {
        jumpRow(tableView.selectedRow)
    }

    private func jumpRow(_ index: Int) {
        guard selectableIndices.contains(index) else {
            NSLog("Signalbox: jump ignored (no selected session)")
            return
        }
        let row = rows[index]
        guard !row.infoOnly && !row.isTreeContext else {
            NSLog("Signalbox: jump ignored (information/context row: %@)", row.sessionKey)
            return
        }
        guard row.jumpable || row.jumpSessionKey != nil else {
            NSLog("Signalbox: jump unavailable (no terminal: %@)", row.sessionKey)
            unsupportedJumpKey = row.sessionKey
            renderPreview()
            return
        }
        hide()
        NSLog("Signalbox: jump dispatched (%@)", row.jumpSessionKey ?? row.sessionKey)
        onJump(row.jumpSessionKey ?? row.sessionKey)
    }

    private func hideSelected() {
        guard let key = selectedBranchKey() else { return }
        let keys = branchSessionKeys(key)
        parkSelection(leaving: Set(keys + [key]))
        for target in keys { onHide(target) }
    }

    private func removeSelected() {
        guard let key = selectedBranchKey() else { return }
        // Snapshot before callbacks: removing a row can synchronously rebuild
        // the forest, but must not strand the remainder of the selected branch.
        let keys = branchSessionKeys(key)
        parkSelectionAfterRemoval(leaving: Set(keys + [key]))
        for target in keys { onRemove(target) }
    }

    private func selectedBranchKey() -> String? {
        guard !contentMode, selectableIndices.contains(tableView.selectedRow) else { return nil }
        return rows[tableView.selectedRow].sessionKey
    }

    private func branchSessionKeys(_ key: String) -> [String] {
        sessionForest.sessionKeys(inBranch: key, existingKeys: Set(allRows.map(\.sessionKey)))
    }

    // ⌃P / context menu: toggle the pin. Fires optimistically; the hub echoes
    // pin/unpin over SSE (mark updates) and returns pinned-first order on the
    // next /state, so the row keeps its slot until that resync.
    private func togglePinSelected() {
        guard let key = selectedKey(),
              let index = rows.firstIndex(where: { $0.sessionKey == key }) else { return }
        onPin(key, !rows[index].pinned)
    }

    // MARK: - Right-click context menu

    // Right-click exposes the keyboard row actions to the mouse. The clicked
    // row is selected first so the menu items (which act on the selection) and
    // the keyboard bindings always target the same row.
    private func contextMenu(forRow row: Int) -> NSMenu? {
        guard !contentMode else { return nil }
        guard rows.indices.contains(row) else { return nil }
        // Dividers have no session actions; a hidden row offers only Unhide.
        if rows[row].isDivider { return nil }
        let branch = branchSessionKeys(rows[row].sessionKey).count > 1 || rows[row].isTreeContext
        if rows[row].isHidden {
            let menu = NSMenu()
            let item = NSMenuItem(title: branch ? "Unhide Branch" : "Unhide", action: #selector(contextUnhide(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = rows[row].sessionKey
            menu.addItem(item)
            return menu
        }
        select(row)
        renderPreview()
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if !rows[row].isTreeContext {
            add(rows[row].pinned ? "Unpin" : "Pin", #selector(contextPin))
            add("Rename…", #selector(contextRename))
            menu.addItem(.separator())
        }
        add(branch ? "Hide Branch" : "Hide", #selector(contextHide))
        add(branch ? "Remove Branch" : "Remove", #selector(contextRemove))
        return menu
    }

    @objc private func contextPin() { togglePinSelected() }

    @objc private func contextUnhide(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        for target in branchSessionKeys(key) { onShow(target) }
    }
    @objc private func contextRename() { beginLabelEdit() }
    @objc private func contextHide() { hideSelected() }
    @objc private func contextRemove() { removeSelected() }

    // Move ahead of the SSE round trip: the acted-on row is dealt with
    // (vanishing, or staying as a seen busy row) and the cursor should
    // already sit on the next thing to deal with.
    private func parkSelection(leaving keys: Set<String>) {
        if let next = nextToCheckIndex(excluding: keys) {
            select(next)
            return
        }
        let index = tableView.selectedRow
        let candidates = selectableIndices.filter { !keys.contains(rows[$0].sessionKey) }
        if let next = candidates.first(where: { $0 > index }) ?? candidates.last {
            select(next)
        }
    }

    // Removal keeps the cursor at the same place in the list: select the next
    // row there, or the previous row when removing the last one. Hiding still
    // prefers the next unread row through parkSelection above.
    private func parkSelectionAfterRemoval(leaving keys: Set<String>) {
        let index = tableView.selectedRow
        let candidates = selectableIndices.filter { !keys.contains(rows[$0].sessionKey) }
        if let next = candidates.first(where: { $0 > index }) ?? candidates.last {
            select(next)
        }
    }

    // MARK: - Zoom (⌘+ / ⌘− / ⌘0)

    private func setZoom(_ value: CGFloat) {
        let clamped = PaletteScale.clamp(value)
        guard abs(clamped - PaletteScale.current) > 0.001 else { return }
        PaletteScale.set(clamped)
        // Rebuild outside the key-monitor callback - the rebuild removes and
        // re-registers that very monitor.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.rebuildPanel() }
        }
    }

    // Geometry and fonts are baked in at construction, so a zoom change
    // rebuilds the panel wholesale and re-shows it like a fresh open (search
    // reset included) - simpler than re-threading every metric live.
    private func rebuildPanel() {
        let wasVisible = panel.isVisible
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        closeStatusPopover()
        closeShortcuts()
        if wasVisible { monitor.end("palette") }
        stopTicking()
        labelEditingKey = nil
        // Detach the delegate first: orderOut resigns key, and the resign-key
        // hide would fight the re-show.
        panel.delegate = nil
        panel.orderOut(nil)
        panel.close()
        buildPanel()
        if wasVisible { show() }
    }

    // Mock interaction: single click selects (the preview is the payoff);
    // double click jumps. Enter remains the primary jump.
    @objc private func rowDoubleClicked(_ sender: Any?) {
        if contentMode {
            activateContentResult(tableView.clickedRow)
            return
        }
        jumpRow(tableView.clickedRow)
    }

    // Dividers toggle their sections; a hidden row unhides (fires `show`). An
    // older row selects like any live row: it is not hidden, so must not fire `show`.
    @objc private func rowClicked(_ sender: Any?) {
        guard !contentMode else { return }
        let index = tableView.clickedRow
        guard rows.indices.contains(index) else { return }
        let row = rows[index]
        if row.isOlderDivider {
            guard row.olderCount > 0 else { return }
            olderExpanded.toggle()
            reload(preservingSelection: true)
        } else if row.isDivider {
            // "Hidden (0)" has nothing to expand.
            guard row.hiddenCount > 0 else { return }
            hiddenExpanded.toggle()
            reload(preservingSelection: true)
        } else if row.isHidden {
            for target in branchSessionKeys(row.sessionKey) { onShow(target) }
        }
    }

    // MARK: - Label editing (`r`)

    // `r` opens an inline editor over the footer: type a signalbox display
    // label for the selected session (this is signalbox's own name, not the
    // agent's /rename - there is no reverse channel). Enter fires
    // `signalbox label`; empty text clears back to the agent title; Esc cancels.
    private func beginLabelEdit() {
        guard let key = selectedKey(), let index = rows.firstIndex(where: { $0.sessionKey == key })
        else { return }
        labelEditingKey = key
        labelField.stringValue = rows[index].name
        labelBar.isHidden = false
        panel.makeFirstResponder(labelField)
        // Select-all so typing replaces the prefilled name outright.
        labelField.currentEditor()?.selectAll(nil)
    }

    private func commitLabelEdit() {
        guard let key = labelEditingKey else { return }
        let text = labelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        endLabelEdit()
        // Empty commits too: it is the documented way to clear a label. The
        // hub echoes the label event over SSE and every surface re-renders.
        onLabel(key, text)
    }

    private func cancelLabelEdit() {
        guard labelEditingKey != nil else { return }
        endLabelEdit()
    }

    private func endLabelEdit() {
        labelEditingKey = nil
        labelBar.isHidden = true
        labelField.stringValue = ""
        // Hand the keyboard back to the search field so typing filters again.
        panel.makeFirstResponder(searchField)
    }

    // MARK: - Panel construction

    private func buildPanel() {
        let panel = PalettePanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        let foreground = RuntimeConfiguration.current.foreground
        panel.isFloatingPanel = foreground
        panel.level = foreground ? .floating : .normal
        panel.collectionBehavior = foreground ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
        panel.hidesOnDeactivate = false
        // Draggable like Alfred/Raycast: grab any background area to move it,
        // and the position is remembered across opens (restorePosition). The
        // search and rename fields handle their own mouse, so dragging inside
        // them selects text rather than moving the panel.
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        // The mock is dark-only; forcing dark keeps AppKit-provided chrome
        // (scrollers, symbol images) consistent with the fixed theme colors.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
        // Backstop only: the local monitor handles keys while the search
        // field is first responder; this swallows strays so the panel never
        // beeps or type-selects.
        panel.onKeyDown = { _ in true }

        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.panelBG.cgColor
        root.layer?.cornerRadius = Self.cornerRadius
        root.layer?.borderWidth = 1
        root.layer?.borderColor = Theme.panelBorder.cgColor
        root.layer?.masksToBounds = true
        panel.contentView = root

        let header = buildHeader()
        let footer = buildFooter()
        let body = buildBody()
        let labelBar = buildLabelBar()
        let statusPopover = buildStatusPopover()
        for view in [header, body, footer, labelBar, statusPopover] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Self.headerHeight),
            body.topAnchor.constraint(equalTo: header.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: Self.footerHeight),
            // The label editor covers the footer while renaming - same slot,
            // no layout jump.
            labelBar.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            labelBar.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            labelBar.topAnchor.constraint(equalTo: footer.topAnchor),
            labelBar.bottomAnchor.constraint(equalTo: footer.bottomAnchor),
            statusPopover.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: s(10)),
            statusPopover.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -s(6)),
            statusPopover.widthAnchor.constraint(equalToConstant: s(268)),
        ])

        self.panel = panel
        applyHubStatus()
    }

    // The rename editor: a footer-sized bar with a "Rename:" prompt and a
    // borderless field. Hidden until `r`.
    private func buildLabelBar() -> NSView {
        let bar = NSView()
        bar.wantsLayer = true
        // Opaque so the connection status does not show through the editor.
        bar.layer?.backgroundColor = Theme.panelBG.cgColor
        bar.isHidden = true

        let prompt = NSTextField(labelWithString: "Rename:")
        prompt.font = .systemFont(ofSize: s(11), weight: .semibold)
        prompt.textColor = Theme.textMid

        let field = NSTextField(string: "")
        field.font = .systemFont(ofSize: s(12))
        field.textColor = Theme.titleUnread
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderAttributedString = NSAttributedString(
            string: "session label - empty clears, ↩ saves, esc cancels",
            attributes: [
                .font: NSFont.systemFont(ofSize: s(12)),
                .foregroundColor: Theme.textDim,
            ]
        )
        field.delegate = self

        let border = Self.hairlineView()
        for view in [prompt, field, border] {
            view.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(view)
        }
        NSLayoutConstraint.activate([
            prompt.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: s(20)),
            prompt.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: prompt.trailingAnchor, constant: s(8)),
            field.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -s(20)),
            field.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            border.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            border.topAnchor.constraint(equalTo: bar.topAnchor),
        ])

        self.labelBar = bar
        self.labelField = field
        return bar
    }

    private func buildHeader() -> NSView {
        let header = NSView()

        let brandGlyph = BrandGlyphView()
        let brandLabel = NSTextField(labelWithString: "signalbox")
        brandLabel.font = .systemFont(ofSize: s(13), weight: .semibold)
        brandLabel.textColor = Theme.textMid
        let brand = NSStackView(views: [brandGlyph, brandLabel])
        brand.orientation = .horizontal
        brand.spacing = s(8)
        brand.alignment = .centerY

        func verb(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: s(12))
            label.textColor = Theme.textMid
            return label
        }
        let verbs = NSStackView(views: [verb("Jump"), Self.keycap("↩")])
        verbs.orientation = .horizontal
        verbs.spacing = s(10)
        verbs.alignment = .centerY

        let shortcuts = NSButton(title: "?", target: self, action: #selector(toggleShortcuts))
        shortcuts.isBordered = false
        shortcuts.font = .monospacedSystemFont(ofSize: s(11), weight: .regular)
        shortcuts.contentTintColor = Theme.keycapText
        shortcuts.wantsLayer = true
        shortcuts.layer?.backgroundColor = Theme.keycapBG.withAlphaComponent(0.5).cgColor
        shortcuts.layer?.cornerRadius = s(4)
        shortcuts.toolTip = "Keyboard shortcuts (?)"
        shortcuts.setAccessibilityLabel("Keyboard shortcuts")
        shortcuts.setAccessibilityIdentifier("palette-shortcuts")
        self.shortcutsButton = shortcuts

        // The search bar: always focused, type-to-filter (Raycast model).
        let search = NSTextField(string: "")
        search.font = .systemFont(ofSize: s(13))
        search.textColor = Theme.titleUnread
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.placeholderAttributedString = NSAttributedString(
            string: "Search sessions…",
            attributes: [
                .font: NSFont.systemFont(ofSize: s(13)),
                .foregroundColor: Theme.textDim,
            ]
        )
        search.delegate = self
        search.setAccessibilityIdentifier("palette-search")

        let border = Self.hairlineView()
        for view in [brand, search, verbs, shortcuts, border] {
            view.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(view)
        }
        NSLayoutConstraint.activate([
            brand.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: s(20)),
            brand.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            search.leadingAnchor.constraint(equalTo: brand.trailingAnchor, constant: s(16)),
            search.trailingAnchor.constraint(equalTo: verbs.leadingAnchor, constant: -s(16)),
            search.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            verbs.trailingAnchor.constraint(equalTo: shortcuts.leadingAnchor, constant: -s(16)),
            shortcuts.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -s(20)),
            shortcuts.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            shortcuts.widthAnchor.constraint(equalToConstant: s(22)),
            shortcuts.heightAnchor.constraint(equalToConstant: s(22)),
            verbs.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            border.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            border.bottomAnchor.constraint(equalTo: header.bottomAnchor),
        ])

        self.searchField = search
        self.headerVerbs = verbs
        return header
    }

    private func buildFooter() -> NSView {
        let footer = NSView()
        let light = PaletteStatusButton()
        light.isBordered = false
        light.title = ""
        light.wantsLayer = true
        light.layer?.cornerRadius = s(5)
        light.target = self
        light.action = #selector(statusLightClicked)
        light.toolTip = "Hub status. Click for details."

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = s(3.5)

        let lightLabel = NSTextField(labelWithString: "Hub starting")
        lightLabel.font = .systemFont(ofSize: s(10.5))
        lightLabel.textColor = Theme.textDim
        lightLabel.setContentHuggingPriority(.required, for: .horizontal)
        lightLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        for view in [dot, lightLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            light.addSubview(view)
        }
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: light.leadingAnchor, constant: s(6)),
            dot.centerYAnchor.constraint(equalTo: light.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: s(7)),
            dot.heightAnchor.constraint(equalToConstant: s(7)),
            lightLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: s(6)),
            lightLabel.trailingAnchor.constraint(equalTo: light.trailingAnchor, constant: -s(6)),
            lightLabel.centerYAnchor.constraint(equalTo: light.centerYAnchor),
            light.heightAnchor.constraint(equalToConstant: s(22)),
        ])

        let reconnect = NSButton(title: "Reconnect", target: self, action: #selector(reconnectClicked))
        reconnect.isBordered = false
        reconnect.font = .systemFont(ofSize: s(10.5))
        reconnect.contentTintColor = Theme.accent
        reconnect.setAccessibilityIdentifier("hub-reconnect")
        let border = Self.hairlineView()
        for view in [light, reconnect, border] {
            view.translatesAutoresizingMaskIntoConstraints = false
            footer.addSubview(view)
        }
        NSLayoutConstraint.activate([
            light.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: s(10)),
            light.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            reconnect.leadingAnchor.constraint(equalTo: light.trailingAnchor, constant: s(6)),
            reconnect.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            reconnect.trailingAnchor.constraint(lessThanOrEqualTo: footer.trailingAnchor, constant: -s(16)),
            border.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            border.topAnchor.constraint(equalTo: footer.topAnchor),
        ])
        self.reconnectButton = reconnect
        self.statusLightButton = light
        self.statusLightDot = dot
        self.statusLightLabel = lightLabel
        return footer
    }

    @objc private func reconnectClicked() {
        guard !reconnecting else { return }
        reconnecting = true
        applyHubStatus()
        Task { [weak self] in
            guard let self else { return }
            await self.onReconnect?()
            await self.monitor.refreshNow()
            self.reconnecting = false
            self.applyHubStatus()
        }
    }

    @objc private func closeShortcuts() {
        shortcutsPopover?.removeFromSuperview()
        shortcutsPopover = nil
    }

    @objc private func toggleShortcuts() {
        if shortcutsPopover != nil { closeShortcuts(); return }
        closeStatusPopover()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = s(7)
        let title = NSTextField(labelWithString: "Keyboard shortcuts")
        title.font = .systemFont(ofSize: s(12), weight: .semibold)
        let close = NSButton(title: "×", target: self, action: #selector(closeShortcuts))
        close.isBordered = false
        close.setAccessibilityLabel("Close keyboard shortcuts")
        let heading = NSStackView(views: [title, NSView(), close])
        stack.addArrangedSubview(heading)
        let bindings = [
            ("Move between sessions", "↑ ↓ / ⌃K ⌃J"),
            ("Expand / collapse a branch", "→ / ←"),
            ("Next unread session", "Tab"),
            ("Jump to session 1-9", "⌃1-9"),
            ("Jump / show resume", "↩"),
            ("Search session contents", "⌘↩"),
            ("Pin / unpin", "⌃P"),
            ("Rename", "⌃R"),
            ("Hide / remove a branch", "⌃X / ⌃⌫"),
            ("Zoom in / out / reset", "⌘+ / ⌘− / ⌘0"),
            ("Back to search / close", "Esc"),
        ]
        for (description, keys) in bindings {
            let label = NSTextField(labelWithString: description)
            label.font = .systemFont(ofSize: s(11))
            label.textColor = .secondaryLabelColor
            let row = NSStackView(views: [label, NSView(), Self.keycap(keys, fontSize: 10)])
            row.alignment = .centerY
            stack.addArrangedSubview(row)
        }
        let settings = NSButton(title: "Settings…  ⌘,", target: self, action: #selector(settingsClicked))
        settings.isBordered = false
        settings.contentTintColor = Theme.accent
        settings.font = .systemFont(ofSize: s(11))
        stack.addArrangedSubview(settings)
        // Keep focus in the panel; a separate popover window would dismiss it on resign-key.
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(hex: 0x2E2E33).cgColor
        card.layer?.borderColor = Theme.panelBorder.cgColor
        card.layer?.borderWidth = 1
        card.layer?.cornerRadius = s(9)
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.6
        card.layer?.shadowRadius = s(17)
        card.layer?.shadowOffset = NSSize(width: 0, height: -s(8))
        card.setAccessibilityIdentifier("palette-shortcuts-card")
        card.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        panel.contentView?.addSubview(card)
        for row in stack.arrangedSubviews.dropLast() {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: s(330)),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: s(14)),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -s(14)),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: s(12)),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -s(12)),
            card.topAnchor.constraint(equalTo: shortcutsButton.bottomAnchor, constant: s(8)),
            card.trailingAnchor.constraint(equalTo: shortcutsButton.trailingAnchor),
        ])
        shortcutsPopover = card
    }

    @objc private func settingsClicked() {
        hide()
        onSettings(nil)
    }

    @objc private func statusLightClicked() {
        closeShortcuts()
        statusPopoverOpen.toggle()
        statusLightButton.isOpen = statusPopoverOpen
        statusPopover.isHidden = !statusPopoverOpen
        if statusPopoverOpen { applyHubStatus() }
        panel.makeFirstResponder(searchField)
    }

    // The popover stays inside the panel because an NSPopover would become key,
    // make this borderless floating panel resign key, and dismiss both surfaces.
    private func buildStatusPopover() -> NSView {
        let container = NSView()
        container.isHidden = true

        let arrow = NSView()
        arrow.wantsLayer = true
        arrow.layer?.backgroundColor = NSColor(hex: 0x2E2E33).cgColor
        arrow.layer?.borderColor = Theme.panelBorder.cgColor
        arrow.layer?.borderWidth = 1
        arrow.layer?.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 4))

        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(hex: 0x2E2E33).cgColor
        card.layer?.borderColor = Theme.panelBorder.cgColor
        card.layer?.borderWidth = 1
        card.layer?.cornerRadius = s(9)
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.6
        card.layer?.shadowRadius = s(17)
        card.layer?.shadowOffset = NSSize(width: 0, height: -s(8))

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = s(1)

        let separator = Self.hairlineView()

        func link(_ title: String, action: Selector) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.isBordered = false
            button.font = .systemFont(ofSize: s(11.5))
            button.contentTintColor = Theme.accent
            button.setContentHuggingPriority(.required, for: .horizontal)
            return button
        }
        let openSettings = link("Open Settings", action: #selector(openHubSettingsFromStatus))
        let openLog = link("Open log", action: #selector(openLogFromStatus))
        let links = NSStackView(views: [openSettings, openLog])
        links.orientation = .horizontal
        links.alignment = .centerY
        links.spacing = s(14)

        for view in [arrow, card] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        for view in [rows, separator, links] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
        }
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: container.topAnchor),
            card.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -s(7)),
            arrow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: s(16)),
            arrow.centerYAnchor.constraint(equalTo: card.bottomAnchor),
            arrow.widthAnchor.constraint(equalToConstant: s(10)),
            arrow.heightAnchor.constraint(equalToConstant: s(10)),
            rows.topAnchor.constraint(equalTo: card.topAnchor, constant: s(11)),
            rows.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: s(13)),
            rows.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -s(13)),
            separator.topAnchor.constraint(equalTo: rows.bottomAnchor, constant: s(8)),
            separator.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: s(13)),
            separator.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -s(13)),
            links.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: s(7)),
            links.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: s(9)),
            links.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -s(7)),
        ])

        self.statusPopover = container
        self.statusPopoverRows = rows
        return container
    }

    private func applyHubStatus() {
        let status = HubStatus(
            health: monitor.health,
            lastGood: monitor.lastGood,
            intentMode: SharedSettings.intentMode,
            isStarting: monitor.isStarting,
            lanIP: LANAddress.primary()
        )

        let dotColor: NSColor
        switch status.condition {
        case .healthy: dotColor = .systemGreen
        case .warning: dotColor = .systemOrange
        case .starting: dotColor = Theme.age
        }
        statusLightDot.layer?.backgroundColor = dotColor.cgColor
        let disconnected = monitor.health == nil || monitor.health?.upstream?.connected == false
        statusLightLabel.stringValue = reconnecting ? "Reconnecting…"
            : disconnected ? (monitor.health == nil && monitor.isStarting ? "Connecting…" : "Hub disconnected")
            : status.condition == .healthy ? "Connected" : status.lightText
        statusLightButton.setAccessibilityLabel(statusLightLabel.stringValue + ". Hub status")
        reconnectButton.isHidden = !disconnected
        reconnectButton.isEnabled = !reconnecting
        statusLightLabel.textColor = status.condition == .warning
            ? .systemOrange
            : Theme.textDim

        statusPopoverRows.arrangedSubviews.forEach {
            statusPopoverRows.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        addStatusRow("Mode", value: status.mode.rawValue)
        addStatusRow(
            "Address",
            value: status.addressRow,
            warning: status.addressRow == "not answering"
        )
        addStatusRow("Hub version", value: status.versionRow)
        if let uplink = status.uplinkRow {
            addStatusRow(
                "Uplink",
                value: uplink,
                warning: status.condition == .warning
            )
        }
    }

    private func addStatusRow(_ key: String, value: String, warning: Bool = false) {
        let keyLabel = NSTextField(labelWithString: key)
        keyLabel.font = .systemFont(ofSize: s(11.5))
        keyLabel.textColor = Theme.readText
        keyLabel.widthAnchor.constraint(equalToConstant: s(78)).isActive = true

        let valueLabel = NSTextField(labelWithString: value)
        valueLabel.font = .monospacedSystemFont(ofSize: s(11), weight: .regular)
        valueLabel.textColor = warning ? .systemOrange : Theme.titleUnread
        valueLabel.isSelectable = true
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [keyLabel, valueLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = s(8)
        // Add before constraining: activating a constraint between views with
        // no common ancestor throws, and AppKit swallowing that exception at
        // launch left the whole app half-initialized (dead Settings, dead
        // hotkey).
        statusPopoverRows.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: statusPopoverRows.widthAnchor).isActive = true
    }

    private func closeStatusPopover() {
        guard statusPopoverOpen else { return }
        statusPopoverOpen = false
        statusLightButton.isOpen = false
        statusPopover.isHidden = true
        if panel.isVisible { panel.makeFirstResponder(searchField) }
    }

    @objc private func openHubSettingsFromStatus() {
        hide()
        onSettings(.hub)
    }

    @objc private func openLogFromStatus() {
        hide()
        onSettings(.logs)
    }

    private func buildBody() -> NSView {
        let body = NSView()

        // Contents results retain a heading; the board gives that space to sessions.
        let list = NSView()
        let heading = NSTextField(labelWithString: "SESSIONS")
        heading.isHidden = true
        heading.font = .systemFont(ofSize: s(10), weight: .semibold)
        heading.textColor = Theme.textDim
        heading.attributedStringValue = NSAttributedString(string: "SESSIONS", attributes: [
            .font: NSFont.systemFont(ofSize: s(10), weight: .semibold),
            .foregroundColor: Theme.textDim,
            .kern: s(1.5),
        ])

        let table = PaletteTableView()
        table.onContextMenu = { [weak self] row in self?.contextMenu(forRow: row) }
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.style = .fullWidth
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = false
        // Keys stay with the panel itself so one keyDown handles j/k/enter/
        // digits/tab/x/⌫ without fighting NSTableView's own key handling.
        table.refusesFirstResponder = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("session"))
        column.width = Self.listWidth
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.doubleAction = #selector(rowDoubleClicked(_:))

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let empty = NSTextField(labelWithString: "No sessions")
        empty.font = .systemFont(ofSize: s(13))
        empty.textColor = Theme.textDim
        empty.isHidden = true

        let emptyContents = NSButton(title: "", target: self, action: #selector(emptyContentsClicked))
        emptyContents.isBordered = false
        emptyContents.image = NSImage(
            systemSymbolName: "magnifyingglass",
            accessibilityDescription: "Search session contents"
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: s(15), weight: .regular))
        emptyContents.imagePosition = .imageLeading
        emptyContents.imageHugsTitle = true
        emptyContents.contentTintColor = Theme.accent
        emptyContents.alignment = .left
        emptyContents.isHidden = true

        let contentsSummary = NSTextField(labelWithString: "")
        contentsSummary.font = .systemFont(ofSize: s(11))
        contentsSummary.textColor = Theme.textDim
        contentsSummary.alignment = .right
        contentsSummary.isHidden = true

        let listBorder = NSView()
        listBorder.wantsLayer = true
        listBorder.layer?.backgroundColor = Theme.hairline.cgColor

        for view in [heading, contentsSummary, scroll, empty, emptyContents, listBorder] {
            view.translatesAutoresizingMaskIntoConstraints = false
            list.addSubview(view)
        }
        listScrollTopConstraint = scroll.topAnchor.constraint(equalTo: list.topAnchor, constant: s(10))
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: list.topAnchor, constant: s(20)),
            heading.leadingAnchor.constraint(equalTo: list.leadingAnchor, constant: s(24)),
            contentsSummary.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
            contentsSummary.trailingAnchor.constraint(equalTo: list.trailingAnchor, constant: -s(24)),
            contentsSummary.leadingAnchor.constraint(greaterThanOrEqualTo: heading.trailingAnchor, constant: s(12)),
            listScrollTopConstraint,
            scroll.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.bottomAnchor, constant: -s(12)),
            empty.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: list.centerYAnchor, constant: -s(28)),
            emptyContents.topAnchor.constraint(equalTo: empty.bottomAnchor, constant: s(12)),
            emptyContents.centerXAnchor.constraint(equalTo: list.centerXAnchor),
            listBorder.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            listBorder.topAnchor.constraint(equalTo: list.topAnchor),
            listBorder.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            listBorder.widthAnchor.constraint(equalToConstant: 1),
        ])

        // Recent exchanges keep terminal styling. Jump destinations live in the
        // header tooltip; only an actionable failure occupies the bottom row.
        let preview = NSView()
        preview.wantsLayer = true
        preview.layer?.backgroundColor = Theme.terminalBG.cgColor
        let term = TerminalPreviewTextField(wrappingLabelWithString: "")
        // Making the field selectable lets users copy preview text and activate
        // rendered links.
        term.isSelectable = true
        term.allowsEditingTextAttributes = true
        term.preferredMaxLayoutWidth =
            Self.panelSize.width - Self.listWidth - s(44)
        term.translatesAutoresizingMaskIntoConstraints = false

        let termScroll = NSScrollView()
        termScroll.documentView = term
        termScroll.hasVerticalScroller = true
        termScroll.hasHorizontalScroller = false
        termScroll.autohidesScrollers = true
        termScroll.drawsBackground = false

        let keycap = Self.keycap("↩", fontSize: 10.5)
        let action = NSTextField(labelWithString: "")
        action.font = .systemFont(ofSize: s(11))
        action.textColor = Theme.textDim
        action.lineBreakMode = .byTruncatingTail
        let actionRow = NSStackView(views: [keycap, action])
        actionRow.orientation = .horizontal
        actionRow.spacing = s(6)
        actionRow.alignment = .centerY

        for view in [termScroll, actionRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            preview.addSubview(view)
        }
        NSLayoutConstraint.activate([
            termScroll.topAnchor.constraint(equalTo: preview.topAnchor, constant: s(18)),
            termScroll.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: s(22)),
            termScroll.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -s(22)),
            termScroll.bottomAnchor.constraint(equalTo: actionRow.topAnchor, constant: -s(16)),
            actionRow.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: s(22)),
            actionRow.trailingAnchor.constraint(lessThanOrEqualTo: preview.trailingAnchor, constant: -s(22)),
            actionRow.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -s(18)),
            term.leadingAnchor.constraint(equalTo: termScroll.contentView.leadingAnchor),
            term.trailingAnchor.constraint(equalTo: termScroll.contentView.trailingAnchor),
            term.topAnchor.constraint(equalTo: termScroll.contentView.topAnchor),
        ])

        for view in [list, preview] {
            view.translatesAutoresizingMaskIntoConstraints = false
            body.addSubview(view)
        }
        let listWidth = list.widthAnchor.constraint(equalToConstant: Self.listWidth)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            list.topAnchor.constraint(equalTo: body.topAnchor),
            list.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            listWidth,
            preview.leadingAnchor.constraint(equalTo: list.trailingAnchor),
            preview.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            preview.topAnchor.constraint(equalTo: body.topAnchor),
            preview.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])

        self.tableView = table
        self.emptyLabel = empty
        self.emptyContentsButton = emptyContents
        self.listHeading = heading
        self.contentsSummaryLabel = contentsSummary
        self.listBorder = listBorder
        self.previewView = preview
        self.listWidthConstraint = listWidth
        self.termLabel = term
        self.termScrollView = termScroll
        self.actionRow = actionRow
        self.actionLabel = action
        self.previewSessionKey = nil
        self.previewContentHeight = 0
        return body
    }

    private static func hairlineView() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.hairline.cgColor
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    // The mock's <kbd>: dark cap, hairline border, mono glyph.
    static func keycap(_ text: String, fontSize: CGFloat = 11) -> NSView {
        let cap = NSView()
        cap.wantsLayer = true
        cap.layer?.backgroundColor = Theme.keycapBG.cgColor
        cap.layer?.borderColor = Theme.keycapBorder.cgColor
        cap.layer?.borderWidth = 1
        cap.layer?.cornerRadius = s(4)
        let label = NSTextField(labelWithString: text)
        label.font = .monospacedSystemFont(ofSize: s(fontSize), weight: .regular)
        label.textColor = Theme.keycapText
        label.translatesAutoresizingMaskIntoConstraints = false
        cap.addSubview(label)
        cap.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: s(6)),
            label.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -s(6)),
            label.topAnchor.constraint(equalTo: cap.topAnchor, constant: 1),
            label.bottomAnchor.constraint(equalTo: cap.bottomAnchor, constant: -1),
        ])
        return cap
    }

    // MARK: - Preview rendering

    private func renderPreview(now: Date = Date()) {
        guard !contentMode else { return }
        updateSearchChrome()
        let index = tableView.selectedRow
        guard rows.indices.contains(index) else {
            termLabel.attributedStringValue = NSAttributedString()
            actionRow.isHidden = true
            unsupportedJumpKey = nil
            previewSessionKey = nil
            previewContentHeight = 0
            return
        }
        let row = rows[index]
        if unsupportedJumpKey != row.sessionKey || row.jumpable || row.jumpSessionKey != nil || row.infoOnly {
            unsupportedJumpKey = nil
        }
        actionRow.isHidden = unsupportedJumpKey != row.sessionKey

        let key = row.sessionKey
        let history = exchangeCache[key] ?? []
        if !row.isTreeContext, exchangeCache[key] == nil, exchangeRequest[key] != true {
            exchangeRequest[key] = true
            let generation = exchangeGeneration
            Task { [weak self] in
                guard let self else { return }
                let list = await self.exchangeProvider?(key, 3) ?? []
                guard self.exchangeGeneration == generation else { return }
                self.exchangeCache[key] = list
                self.exchangeRequest[key] = nil
                self.renderPreview()
            }
        }

        let exchanges = history.isEmpty
            ? [Exchange(prompt: row.isTreeContext ? nil : row.detail, reply: row.isTreeContext ? "This parent is unavailable or hidden. Expand it to inspect its children. ⌃X hides this branch; ⌃⌫ removes it." : row.reply, ts: "", cropped: row.cropped, seq: 0)]
            : Array(history.suffix(3))
        let mono = NSFont(name: "Monaco", size: s(12)) ?? NSFont.monospacedSystemFont(ofSize: s(12), weight: .regular)
        let boldMono = NSFontManager.shared.convert(mono, toHaveTrait: .boldFontMask)
        let italicMono = NSFontManager.shared.convert(mono, toHaveTrait: .italicFontMask)
        let promptTerminalStyle = TerminalStyle(
            font: mono,
            boldFont: boldMono,
            italicFont: italicMono,
            textColor: Theme.promptText,
            codeColor: Theme.codeText,
            headingColor: Theme.replyText,
            linkColor: Theme.accent,
            markerColor: Theme.caret,
            lineHeight: s(17),
            paragraphSpacing: s(6),
            indent: s(16)
        )
        let replyTerminalStyle = TerminalStyle(
            font: mono,
            boldFont: boldMono,
            italicFont: italicMono,
            textColor: Theme.replyText,
            codeColor: Theme.codeText,
            headingColor: Theme.replyText,
            linkColor: Theme.accent,
            markerColor: Theme.caret,
            lineHeight: s(17),
            paragraphSpacing: s(6),
            indent: s(16)
        )
        let text = NSMutableAttributedString()
        let path = sessionForest.ancestors(of: row.sessionKey).reversed().compactMap { key in
            allRows.first(where: { $0.sessionKey == key })?.name
        }
        if !path.isEmpty {
            let prefix = row.parentRelation == "owned" ? "Owned by: " : ""
            text.append(NSAttributedString(string: prefix + (path + [row.name]).joined(separator: " › ") + "\n\n", attributes: [
                .font: NSFont.systemFont(ofSize: s(10)), .foregroundColor: Theme.textDim,
            ]))
        }

        for (exchangeIndex, exchange) in exchanges.enumerated() {
            let newest = exchangeIndex == exchanges.count - 1
            if exchangeIndex > 0 {
                let separator = NSMutableParagraphStyle()
                separator.minimumLineHeight = s(17)
                separator.maximumLineHeight = s(17)
                text.append(NSAttributedString(string: "\n\n", attributes: [.font: mono, .paragraphStyle: separator]))
            }

            var promptStyle = promptTerminalStyle
            if !newest {
                promptStyle.textColor = Theme.caret
                promptStyle.headingColor = Theme.caret
            }
            let prompt = (exchange.prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !prompt.isEmpty {
                let paragraph = NSMutableParagraphStyle()
                paragraph.minimumLineHeight = s(17)
                paragraph.maximumLineHeight = s(17)
                paragraph.paragraphSpacing = s(6)
                paragraph.lineBreakMode = .byWordWrapping
                text.append(NSAttributedString(string: "❯ ", attributes: [
                    .font: mono, .foregroundColor: Theme.caret, .paragraphStyle: paragraph,
                ]))
                text.append(render(prompt, style: promptStyle, cropped: exchange.cropped))
                text.append(NSAttributedString(string: "\n", attributes: [
                    .font: mono, .foregroundColor: Theme.caret, .paragraphStyle: paragraph,
                ]))
            }

            // The prefix owns the first paragraph so wrapped lines align with
            // the reply body while markdown keeps its own block indentation.
            let bodyParagraph = NSMutableParagraphStyle()
            bodyParagraph.minimumLineHeight = s(17)
            bodyParagraph.maximumLineHeight = s(17)
            bodyParagraph.paragraphSpacing = s(6)
            bodyParagraph.lineBreakMode = .byWordWrapping
            bodyParagraph.headIndent = s(16)
            bodyParagraph.tabStops = [NSTextTab(textAlignment: .left, location: s(16))]

            if newest, row.mark == .working {
                let runtime = ageString(from: row.ageStart, to: now)
                let glyph = Self.spinGlyphs[spinIndex]
                // Not amber: amber means "needs your input" on this board, and
                // one colour cannot mean two things.
                text.append(NSAttributedString(string: "\(glyph)\tWorking… (\(runtime))", attributes: [
                    .font: mono, .foregroundColor: Theme.textMid, .paragraphStyle: bodyParagraph,
                ]))
                continue
            }

            let reply = (exchange.reply ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reply.isEmpty else { continue }

            let bulletColor: NSColor
            let bodyColor: NSColor
            if !newest {
                bulletColor = Theme.caret
                bodyColor = Theme.readText
            } else if row.mark == .failed {
                bulletColor = .systemRed
                bodyColor = Theme.replyText
            } else if row.isAsking {
                bulletColor = Theme.attention
                bodyColor = Theme.replyText
            } else if row.isRead {
                bulletColor = Theme.caret
                bodyColor = Theme.readText
            } else {
                bulletColor = Theme.accent
                bodyColor = Theme.replyText
            }
            var replyStyle = replyTerminalStyle
            replyStyle.textColor = bodyColor
            replyStyle.headingColor = bodyColor
            text.append(NSAttributedString(string: "●\t", attributes: [
                .font: mono, .foregroundColor: bulletColor, .paragraphStyle: bodyParagraph,
            ]))
            text.append(render(reply, style: replyStyle, cropped: exchange.cropped))
        }
        highlightPreviewMatches(in: text)
        termLabel.attributedStringValue = text
        tailPreviewIfNeeded(for: key)

        actionLabel.stringValue = "Jump not supported for this session yet (plain terminal). Press F to send feedback."
    }

    // Board filtering also makes the reason for a match visible in the normal
    // transcript preview. This is a literal, case-insensitive highlight and
    // deliberately leaves all markdown styling intact.
    private func highlightPreviewMatches(in text: NSMutableAttributedString) {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, !term.hasPrefix("#") else { return }
        let source = text.string as NSString
        var remaining = NSRange(location: 0, length: source.length)
        while remaining.length > 0 {
            let match = source.range(of: term, options: .caseInsensitive, range: remaining)
            guard match.location != NSNotFound else { break }
            text.addAttribute(
                .backgroundColor,
                value: Theme.accent.withAlphaComponent(0.22),
                range: match
            )
            let next = NSMaxRange(match)
            remaining = NSRange(location: next, length: source.length - next)
        }
    }

    private func tailPreviewIfNeeded(for key: String) {
        termLabel.invalidateIntrinsicContentSize()
        panel.contentView?.layoutSubtreeIfNeeded()

        let contentHeight = termLabel.frame.height
        let sessionChanged = previewSessionKey != key
        let contentGrew = previewSessionKey == key && contentHeight > previewContentHeight + 0.5
        let queryChanged = previewQuery != query
        previewSessionKey = key
        previewQuery = query
        previewContentHeight = contentHeight
        let shouldScroll = sessionChanged || queryChanged || (contentGrew && query.isEmpty)
        guard shouldScroll, contentHeight > 0 else { return }

        // A filtered search is an inspection task: start at the beginning of
        // the selected conversation so the first matching context is visible.
        // Outside search, keep the terminal-style tail-follow for new output.
        let y = query.isEmpty
            ? (termLabel.isFlipped ? termLabel.bounds.maxY - 1 : termLabel.bounds.minY)
            : (termLabel.isFlipped ? termLabel.bounds.minY : termLabel.bounds.maxY - 1)
        termLabel.scrollToVisible(NSRect(x: termLabel.bounds.minX, y: y, width: 1, height: 1))
    }

    // The remembered panel origin (bottom-left, screen coordinates). A dragged
    // position should survive both reopening and app relaunches.
    private static let frameOriginKey = "paletteFrameOrigin"

    // Restore the dragged position if it is still reachable, else center. A
    // remembered origin can fall offscreen when a display is unplugged, so the
    // header (drag handle and search) must land on some screen's visible area.
    private func restorePosition() {
        guard let saved = UserDefaults.standard.string(forKey: Self.frameOriginKey) else {
            position()
            return
        }
        let origin = NSPointFromString(saved)
        let frame = NSRect(origin: origin, size: panel.frame.size)
        let header = NSPoint(x: frame.midX, y: frame.maxY - Self.headerHeight / 2)
        let reachable = NSScreen.screens.contains { NSMouseInRect(header, $0.visibleFrame, false) }
        if reachable {
            panel.setFrameOrigin(origin)
        } else {
            // Stale offscreen origin (screen change): recenter and forget it.
            if RuntimeConfiguration.current.foreground {
                UserDefaults.standard.removeObject(forKey: Self.frameOriginKey)
            }
            position()
        }
    }

    private func savePosition() {
        guard RuntimeConfiguration.current.foreground else { return }
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: Self.frameOriginKey)
    }

    private func position() {
        // Summon onto the screen the user is looking at: the one with the mouse.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let screen else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let x = visible.midX - size.width / 2
        // Spotlight-style placement: panel top sits a sixth of the way down,
        // keeping the list in the top third of the screen.
        let top = visible.maxY - visible.height / 6
        let y = max(visible.minY, top - size.height)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

// Selection is the mock's rounded #2C2C31 pill, inset to the row margins -
// never AppKit's accent-colored bar.
private final class PaletteRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        Theme.selection.setFill()
        NSBezierPath(
            roundedRect: bounds.insetBy(dx: s(10), dy: 0), xRadius: s(9), yRadius: s(9)
        ).fill()
    }
}

// A contents hit: which session, when, how many times, and the matching text
// with the match itself picked out. Live and ended are marked because only a
// live session can be jumped to.
private final class ContentResultCellView: NSView {
    init(hit: SearchResult, resumeCommand: String?, expanded: Bool) {
        super.init(frame: .zero)
        let glyph = AgentGlyphView(agent: hit.agent)
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glyph)

        let name = (hit.cwd?.split(separator: "/").last).map(String.init) ?? hit.agent
        let title = NSTextField(labelWithString: name)
        title.font = .systemFont(ofSize: s(13), weight: .semibold)
        title.textColor = Theme.titleUnread
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        addSubview(title)

        let agent = NSTextField(labelWithString: hit.agent)
        agent.font = .systemFont(ofSize: s(10.5))
        agent.textColor = Theme.textDim
        agent.translatesAutoresizingMaskIntoConstraints = false
        addSubview(agent)

        let path = NSTextField(labelWithString: hit.cwd ?? "")
        path.font = .monospacedSystemFont(ofSize: s(10.5), weight: .regular)
        path.textColor = NSColor(hex: 0x5F5F64)
        path.lineBreakMode = .byTruncatingMiddle
        path.translatesAutoresizingMaskIntoConstraints = false
        addSubview(path)

        let snippet = NSTextField(labelWithAttributedString: attributedSnippet(hit.snippet))
        snippet.lineBreakMode = .byTruncatingTail
        snippet.maximumNumberOfLines = 2
        snippet.translatesAutoresizingMaskIntoConstraints = false
        addSubview(snippet)

        let when = NSTextField(labelWithString: metaText(hit))
        when.font = .systemFont(ofSize: s(10.5))
        when.textColor = Theme.age
        when.alignment = .right
        when.translatesAutoresizingMaskIntoConstraints = false
        addSubview(when)

        let state = NSTextField(labelWithString: hit.isLive ? "live" : "ended")
        state.font = .systemFont(ofSize: s(10.5))
        state.textColor = hit.isLive ? Theme.green : Theme.textDim
        state.alignment = .right
        state.translatesAutoresizingMaskIntoConstraints = false
        addSubview(state)

        let action = NSTextField(labelWithString: "↩  \(hit.isLive ? "Jump" : "Show resume")")
        action.font = .systemFont(ofSize: s(10.5))
        action.textColor = Theme.accent
        action.alignment = .right
        action.translatesAutoresizingMaskIntoConstraints = false
        addSubview(action)

        NSLayoutConstraint.activate([
            glyph.leadingAnchor.constraint(equalTo: leadingAnchor, constant: s(24)),
            glyph.topAnchor.constraint(equalTo: topAnchor, constant: s(12)),
            glyph.widthAnchor.constraint(equalToConstant: s(22)),
            glyph.heightAnchor.constraint(equalToConstant: s(20)),
            title.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: s(12)),
            title.topAnchor.constraint(equalTo: topAnchor, constant: s(9)),
            agent.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: s(8)),
            agent.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            agent.trailingAnchor.constraint(lessThanOrEqualTo: when.leadingAnchor, constant: -s(12)),
            path.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            path.trailingAnchor.constraint(equalTo: when.leadingAnchor, constant: -s(12)),
            path.topAnchor.constraint(equalTo: title.bottomAnchor, constant: s(1)),
            snippet.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            snippet.trailingAnchor.constraint(equalTo: when.leadingAnchor, constant: -s(12)),
            snippet.topAnchor.constraint(equalTo: path.bottomAnchor, constant: s(4)),
            when.topAnchor.constraint(equalTo: topAnchor, constant: s(9)),
            when.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -s(24)),
            when.widthAnchor.constraint(equalToConstant: s(185)),
            state.topAnchor.constraint(equalTo: when.bottomAnchor, constant: s(5)),
            state.trailingAnchor.constraint(equalTo: when.trailingAnchor),
            action.topAnchor.constraint(equalTo: state.bottomAnchor, constant: s(2)),
            action.trailingAnchor.constraint(equalTo: when.trailingAnchor),
        ])

        if expanded {
            let command = NSTextField(labelWithString:
                resumeCommand.flatMap { $0.isEmpty ? nil : $0 }
                    ?? "Resume is not available for this agent"
            )
            command.font = .monospacedSystemFont(ofSize: s(11), weight: .regular)
            command.textColor = Theme.textMid
            command.isSelectable = true
            command.wantsLayer = true
            command.layer?.backgroundColor = NSColor.black.cgColor
            command.layer?.cornerRadius = s(6)
            command.translatesAutoresizingMaskIntoConstraints = false
            addSubview(command)
            NSLayoutConstraint.activate([
                command.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                command.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -s(24)),
                command.topAnchor.constraint(equalTo: snippet.bottomAnchor, constant: s(7)),
                command.heightAnchor.constraint(equalToConstant: s(27)),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func metaText(_ hit: SearchResult) -> String {
        let when = hit.ts.flatMap(SearchDate.string) ?? "Date unavailable"
        let count = "×\(hit.hitCount)"
        return [when, count].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    // The hub marks matches with <mark>; drawn raw the user would read the tags.
    private func attributedSnippet(_ snippet: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let compact = snippet.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        for run in snippetRuns(compact) {
            out.append(NSAttributedString(string: run.text, attributes: [
                .font: NSFont.monospacedSystemFont(
                    ofSize: s(11.5), weight: run.isMatch ? .bold : .regular),
                .foregroundColor: run.isMatch ? Theme.accent : Theme.title,
            ]))
        }
        return out
    }
}

// MARK: - Section divider

private final class SectionDividerView: NSView {
    init(title: String, count: Int, expanded: Bool) {
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: s(12), weight: .medium)
        label.textColor = Theme.textDim
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        if count == 0 {
            // No chevron: nothing to expand.
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: s(20)),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            return
        }

        let chevron = NSImageView()
        chevron.image = NSImage(
            systemSymbolName: expanded ? "chevron.down" : "chevron.right",
            accessibilityDescription: expanded ? "Collapse \(title)" : "Expand \(title)"
        )
        chevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: s(10), weight: .semibold)
        chevron.contentTintColor = Theme.textDim
        chevron.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chevron)

        NSLayoutConstraint.activate([
            chevron.leadingAnchor.constraint(equalTo: leadingAnchor, constant: s(20)),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: s(9)),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: - Table data source / delegate

extension PaletteController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        contentMode ? contentResults.count : rows.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PaletteRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        if contentMode {
            guard contentResults.indices.contains(index) else { return nil }
            let hit = contentResults[index]
            return ContentResultCellView(
                hit: hit,
                resumeCommand: resumeCommand(for: hit),
                expanded: resumeHintUuid == hit.sessionUuid && !hit.isLive
            )
        }
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index]
        if row.isDivider {
            return row.isOlderDivider
                ? SectionDividerView(title: "Older (\(row.olderCount))", count: row.olderCount, expanded: olderExpanded)
                : SectionDividerView(title: "Hidden (\(row.hiddenCount))", count: row.hiddenCount, expanded: hiddenExpanded)
        }
        let cell = SessionCellView(row: row, toggle: { [weak self] in self?.toggleTree(row.sessionKey) })
        // Hidden rows read as dismissed: dimmed, and inert (see shouldSelectRow).
        cell.alphaValue = row.isHidden ? 0.45 : 1
        return cell
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard contentMode, contentResults.indices.contains(row) else { return Self.rowHeight }
        let expanded = resumeHintUuid == contentResults[row].sessionUuid
            && !contentResults[row].isLive
        return s(expanded ? 116 : 84)
    }

    // Revealed older rows are live sessions too. Dividers and hidden rows are
    // inert to selection and the keyboard; a click on them is handled separately.
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if contentMode { return contentResults.indices.contains(row) }
        return selectableIndices.contains(row)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        // The terminal preview follows board selection. Contents results carry
        // their context inline and deliberately have no right-hand preview.
        guard contentMode else {
            renderPreview()
            return
        }
        guard let expandedUuid = resumeHintUuid,
              contentResults.indices.contains(tableView.selectedRow),
              contentResults[tableView.selectedRow].sessionUuid != expandedUuid,
              let oldRow = contentResults.firstIndex(where: { $0.sessionUuid == expandedUuid })
        else { return }
        resumeHintUuid = nil
        let changed = IndexSet(integer: oldRow)
        tableView.noteHeightOfRows(withIndexesChanged: changed)
        tableView.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integer: 0))
    }
}

/// Terminal fonts keep their regular weight without AppKit's extra font smoothing.
private final class TerminalPreviewTextField: NSTextField {
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { super.draw(dirtyRect); return }
        context.saveGState()
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)
        super.draw(dirtyRect)
        context.restoreGState()
    }
}

// MARK: - Session cell

/// Terminal glyph with a drawn slash overlay, matching the disconnected mark
/// used by VS Code without depending on a terminal.slash SF Symbol variant.
private final class StoppedProcessIconView: NSImageView {
    override var intrinsicContentSize: NSSize { NSSize(width: 12, height: 12) }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let inset = min(bounds.width, bounds.height) * 0.22
        let slash = NSBezierPath()
        slash.lineWidth = 1.35
        slash.lineCapStyle = .round
        slash.move(to: NSPoint(x: inset, y: inset))
        slash.line(to: NSPoint(x: bounds.maxX - inset, y: bounds.maxY - inset))
        Theme.textDim.setStroke()
        slash.stroke()
    }
}

private final class SessionCellView: NSTableCellView {
    private static var glyphCenterX: CGFloat { s(28) }
    private static var textLeading: CGFloat { s(44) }

    private let row: PaletteRow
    private let toggle: () -> Void
    private let titleLabel = NSTextField(labelWithString: "")
    private let ageLabel = NSTextField(labelWithString: "")
    // The platform's own activity indicator: it animates itself, so no tick
    // drives it, and it borrows no agent's mark. The glyph cycle it replaced was
    // Claude Code's statusline spinner, which is wrong on a codex row.
    private let spinner = NSProgressIndicator()

    init(row: PaletteRow, toggle: @escaping () -> Void) {
        self.row = row
        self.toggle = toggle
        super.init(frame: .zero)
        build()
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // Selection turns the title white (mock: .row.sel .t); status and age retain their colors.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    func tick(now: Date) {
        ageLabel.stringValue = row.isTreeContext ? "" : ageString(from: row.ageStart, to: now)
    }

    @objc private func toggleDisclosure() { toggle() }

    private func build() {
        let indent = s(CGFloat(min(row.treeDepth, 8) * 16 + 16))
        if row.hasChildren {
            let disclosure = NSButton()
            disclosure.isBordered = false
            disclosure.image = NSImage(systemSymbolName: row.treeExpanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
            disclosure.contentTintColor = Theme.age
            disclosure.target = self
            disclosure.action = #selector(toggleDisclosure)
            disclosure.setAccessibilityLabel((row.treeExpanded ? "Collapse " : "Expand ") + row.name)
            disclosure.translatesAutoresizingMaskIntoConstraints = false
            addSubview(disclosure)
            NSLayoutConstraint.activate([
                disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: s(10) + indent - s(16)),
                disclosure.centerYAnchor.constraint(equalTo: centerYAnchor),
                disclosure.widthAnchor.constraint(equalToConstant: s(16)),
                disclosure.heightAnchor.constraint(equalToConstant: s(22)),
            ])
        }
        let glyph = AgentGlyphView(agent: row.agent)
        glyph.alphaValue = 0.7
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glyph)

        titleLabel.font = .systemFont(ofSize: s(13), weight: row.isUnread ? .semibold : .regular)
        titleLabel.stringValue = row.name
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let titleRow = NSStackView()
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = s(6)
        titleRow.addArrangedSubview(titleLabel)
        let collapsed = row.hasChildren && !row.treeExpanded
        let attention = (row.needsCheck && (row.isAsking || row.mark == .failed) ? 1 : 0)
            + (collapsed ? row.childAttention : 0)
        let unread = (row.needsCheck ? 1 : 0) + (collapsed ? row.childUnread : 0)
        if attention > 0 {
            let label = NSTextField(labelWithString: attention == 1 ? "Needs you" : "\(attention) need you")
            label.font = .systemFont(ofSize: s(9.5), weight: .medium)
            label.textColor = Theme.attention
            label.toolTip = "Sessions needing input or an error to review, including collapsed children"
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            titleRow.addArrangedSubview(label)
        } else if unread > 0 {
            let badge = unreadBadge(unread)
            badge.toolTip = "\(unread) unread sessions, including collapsed children"
            badge.setAccessibilityLabel("\(unread) unread")
            titleRow.addArrangedSubview(badge)
        }
        for tag in row.tags.prefix(3) {
            titleRow.addArrangedSubview(tagPill(tag))
        }
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleRow)

        ageLabel.font = .monospacedDigitSystemFont(ofSize: s(10), weight: .regular)
        ageLabel.textColor = Theme.age
        ageLabel.stringValue = row.isTreeContext ? "" : ageString(from: row.ageStart)
        ageLabel.alignment = .right

        // Activity stays separate from the single attention or unread badge.
        let right = NSStackView()
        right.orientation = .horizontal
        right.alignment = .centerY
        right.spacing = s(5)
        if row.pinned {
            let pin = NSImageView()
            let config = NSImage.SymbolConfiguration(pointSize: s(12), weight: .semibold)
            pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")?
                .withSymbolConfiguration(config)
            pin.contentTintColor = Theme.titleUnread
            pin.toolTip = "Pinned - stays at the top"
            pin.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                pin.widthAnchor.constraint(equalToConstant: s(14)),
                pin.heightAnchor.constraint(equalToConstant: s(16)),
            ])
            right.addArrangedSubview(pin)
        }
        if row.processStopped {
            let stopped = StoppedProcessIconView()
            let config = NSImage.SymbolConfiguration(pointSize: s(11), weight: .regular)
            stopped.image = NSImage(
                systemSymbolName: "terminal",
                accessibilityDescription: "Agent process not running"
            )?.withSymbolConfiguration(config)
            stopped.contentTintColor = Theme.textDim
            right.addArrangedSubview(stopped)
        }
        if row.mark == .working || (collapsed && row.childWorking > 0) {
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.isIndeterminate = true
            spinner.startAnimation(nil)
            spinner.toolTip = row.mark == .working ? "Working" : "\(row.childWorking) child sessions working"
            NSLayoutConstraint.activate([
                spinner.widthAnchor.constraint(equalToConstant: s(10)),
                spinner.heightAnchor.constraint(equalToConstant: s(10)),
            ])
            right.addArrangedSubview(spinner)
        }
        right.addArrangedSubview(ageLabel)
        right.translatesAutoresizingMaskIntoConstraints = false
        right.setContentHuggingPriority(.required, for: .horizontal)
        right.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(right)

        NSLayoutConstraint.activate([
            glyph.centerXAnchor.constraint(equalTo: leadingAnchor, constant: Self.glyphCenterX + indent),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.widthAnchor.constraint(equalToConstant: s(16)),
            glyph.heightAnchor.constraint(equalToConstant: s(16)),
            titleRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textLeading + indent),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -s(20)),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.leadingAnchor.constraint(greaterThanOrEqualTo: titleRow.trailingAnchor, constant: s(8)),
        ])

        let prompt = (row.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = (row.reply ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = row.mark == .working ? prompt : (reply.isEmpty ? prompt : reply)
        if detail.isEmpty {
            titleRow.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        } else {
            let font = NSFont.systemFont(ofSize: s(10.5))
            let breadcrumbStyle = TerminalStyle(
                font: font,
                boldFont: .systemFont(ofSize: s(10.5), weight: .bold),
                italicFont: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask),
                textColor: NSColor(hex: 0x97979E),
                codeColor: Theme.codeText,
                headingColor: NSColor(hex: 0x97979E),
                linkColor: Theme.accent,
                markerColor: Theme.textDim,
                lineHeight: s(13),
                paragraphSpacing: 0,
                indent: 0
            )
            let breadcrumb = NSTextField(labelWithString: "")
            let spans = previewLine(detail, cropped: row.cropped)
            breadcrumb.attributedStringValue = render(spans: spans, style: breadcrumbStyle)
            breadcrumb.font = font
            breadcrumb.textColor = NSColor(hex: 0x97979E)
            breadcrumb.lineBreakMode = .byTruncatingTail
            breadcrumb.maximumNumberOfLines = 1
            breadcrumb.translatesAutoresizingMaskIntoConstraints = false
            addSubview(breadcrumb)
            NSLayoutConstraint.activate([
                titleRow.topAnchor.constraint(equalTo: topAnchor, constant: s(8)),
                breadcrumb.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: s(2)),
                breadcrumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textLeading + indent),
                breadcrumb.trailingAnchor.constraint(
                    lessThanOrEqualTo: right.leadingAnchor, constant: -s(8)
                ),
            ])
        }
    }

    private func unreadBadge(_ count: Int) -> NSView {
        let label = NSTextField(labelWithString: String(count))
        label.font = .monospacedDigitSystemFont(ofSize: s(10), weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.cornerRadius = s(9)
        badge.layer?.backgroundColor = Theme.unreadBadge.cgColor
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(label)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        let inset = s(count < 10 ? 3 : 5)
        NSLayoutConstraint.activate([
            badge.heightAnchor.constraint(equalToConstant: s(18)),
            badge.widthAnchor.constraint(greaterThanOrEqualTo: badge.heightAnchor),
            label.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: inset),
            label.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -inset),
        ])
        return badge
    }

    // A tag is a filing aid, not a status: it gets the quietest treatment on
    // the row - lowercase, dim, no glow - so the mark and the title keep the
    // eye. Marks and ages own colour here; a coloured tag would read as state.
    private func tagPill(_ tag: String) -> NSView {
        let label = NSTextField(labelWithString: tag.lowercased())
        label.font = .systemFont(ofSize: s(9.5), weight: .medium)
        label.textColor = Theme.textDim
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.cornerRadius = s(4)
        pill.layer?.backgroundColor = Theme.hairline.cgColor
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(label)
        pill.setContentHuggingPriority(.required, for: .horizontal)
        pill.setContentCompressionResistancePriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: s(5)),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -s(5)),
            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: s(1)),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -s(1)),
        ])
        return pill
    }

    private func applyColors() {
        let selected = backgroundStyle == .emphasized
        titleLabel.textColor = selected
            ? .white
            : (row.isUnread ? Theme.titleUnread : Theme.title)
    }
}

// MARK: - Label field delegate

extension PaletteController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === searchField else { return }
        applyQuery(field.stringValue)
    }

    func control(
        _ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector
    ) -> Bool {
        // Only the label editor gets command handling here - the search
        // field's ↩/esc/arrows are consumed by the key monitor first.
        guard control === labelField else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            commitLabelEdit()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            // Esc cancels the rename only - the palette stays up.
            cancelLabelEdit()
            return true
        default:
            return false
        }
    }
}

// MARK: - Window delegate

extension PaletteController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        // Clicked elsewhere: dismiss, matching Spotlight/Raycast behaviour.
        hide()
    }

    func windowDidMove(_ notification: Notification) {
        // Persist only real user drags: the programmatic restore/center happens
        // before the panel is ordered in, so it is skipped here.
        guard panel.isVisible else { return }
        savePosition()
    }
}
