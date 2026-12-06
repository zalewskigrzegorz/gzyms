import AppKit
import GzymsCore
import SwiftUI

/// The black island that drops from the top edge (from the notch, where there is one) with one notification.
public struct BannerView: View {
    let n: GzymsNotification
    let icon: NSImage?
    let remaining: Double?
    let total: Double?
    /// false while the pointer holds the banner: the bar stands still.
    let running: Bool
    /// Shown while Ctrl is held.
    let hints: ChordHints?
    /// Height of the notch above the content; 0 on a screen without one.
    let topInset: CGFloat
    /// Banners waiting under this one, the next first: one edge each in its level's colour, at most three (M3c).
    let queue: [GzymsNotification]
    var waiting: Int { queue.count }
    /// The pointer went onto (true) or off (false) a hint with this action.
    var onHintHover: (ChordAction?, Bool) -> Void = { _, _ in }
    /// Icon first, while only the icon shows: the text waits, then fades in as the island opens.
    let textHidden: Bool
    /// own: the banner draws its level outline. window: the island draws it around the whole window (icon first, so it
    /// wraps the narrow pill and grows with it), and this view leaves it out. only: just that outline, for the island.
    public enum Outline: Sendable { case own, window, only }
    let outline: Outline
    @Environment(\.theme) private var theme

    public static let width: CGFloat = 340
    /// The text column: the banner less its side padding (2 × 14), the avatar (36) and the gap after it (10).
    static let barWidth: CGFloat = width - 74
    public static let radius: CGFloat = 20

    public init(n: GzymsNotification, icon: NSImage?, remaining: Double?, total: Double?, running: Bool = false, hints: ChordHints? = nil, topInset: CGFloat = 0, queue: [GzymsNotification] = [],
                textHidden: Bool = false, outline: Outline = .own, onHintHover: @escaping (ChordAction?, Bool) -> Void = { _, _ in }) {
        self.n = n; self.icon = icon; self.remaining = remaining; self.total = total; self.running = running; self.hints = hints; self.topInset = topInset
        self.queue = queue; self.textHidden = textHidden; self.outline = outline; self.onHintHover = onHintHover
    }

    public static let edgeHeight: CGFloat = 5, edgeGap: CGFloat = 2
    public static func edges(_ waiting: Int) -> Int { min(waiting, NotificationStore.maxWaiting) }

    public static let compactWidth: CGFloat = 64

    public var body: some View {
        if outline == .only {
            if outlined { OpenTopOutline(radius: Self.radius).stroke(accent, lineWidth: 2) }
        } else if n.compact { compactBody } else {
            VStack(spacing: Self.edgeGap) {
                fullBody
                // A stack seen from the front: each card behind a little narrower, a gap between them so each one counts.
                // Solid in the waiting one's level colour, so it reads on a light screen too and says what waits (Greg).
                ForEach(Array(queue.prefix(Self.edges(waiting)).enumerated()), id: \.offset) { i, w in
                    UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4)
                        .fill(levelColor(w))
                        .frame(width: Self.width - CGFloat(i + 1) * 28, height: Self.edgeHeight)
                }
            }
        }
    }

    /// Only the app's icon, pulsing, while the text is on its way (prototype).
    private var compactBody: some View {
        Group {
            if let icon { PulsingIcon(image: icon) } else { avatar }
        }
        .frame(width: 36, height: 36)
        .padding(.horizontal, 14)
        .padding(.top, topInset + 12)
        .padding(.bottom, 14)
        .frame(width: Self.compactWidth)
        .background(topInset > 0 ? theme[\.island] : theme[\.base])
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Self.radius, bottomTrailingRadius: Self.radius))
        // Too narrow for the hint text: a gold outline says Ctrl is held (⌃O open, ⌃X dismiss work here too).
        .overlay { if hints != nil { OpenTopOutline(radius: Self.radius).stroke(theme[\.gold], lineWidth: 2) } }
        .pointerStyle(.link)
    }

    private var fullBody: some View {
        HStack(alignment: .center, spacing: 10) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                if n.meetingStart != nil {
                    Label("meeting", systemImage: "video.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                } else if n.reminder {
                    Label("reminder", systemImage: "clock.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme[\.gold])
                }
                Text(n.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let s = n.subtitle {
                    let loud = late || startingNow
                    Text(s).font(.system(size: startingNow ? 14 : 12, weight: loud ? .bold : .regular))
                        .foregroundStyle(loud ? accent : theme[\.overlay]).lineLimit(1)
                }
                if let b = n.body { Text(b).font(.system(size: 12)).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                if let hints { hintRows(hints) }
                // An underline of the text, not the island's bottom edge: it reads better (Greg, 2026-11-05).
                countdown.clipShape(Capsule()).padding(.top, 6)
            }
            // The island under a notch is black in every theme: a light theme's dark text would vanish there.
            .foregroundStyle(topInset > 0 && !theme.isDark ? theme[\.base] : theme[\.text])
            // shortcut: fixed times, not scaled by animation_speed; pass the pace in if Slow or Fast look off.
            .opacity(textHidden ? 0 : 1).animation(textHidden ? nil : .easeIn(duration: 0.25).delay(0.2), value: textHidden)  // hides at once, shows slowly
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, topInset + 12)
        .padding(.bottom, 14)
        .frame(width: Self.width, alignment: .leading)
        // Black only where it grows out of the black notch; elsewhere it is part of the bar (Greg).
        .background(topInset > 0 ? theme[\.island] : theme[\.base])
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Self.radius, bottomTrailingRadius: Self.radius))
        // Anything above info, and reminders, get a U of their colour: sides and bottom, the top hides under the bar or notch.
        .overlay { if outlined, outline == .own { OpenTopOutline(radius: Self.radius).stroke(accent, lineWidth: 2) } }
        .pointerStyle(.link)
    }

    /// Each item with an action lights up under the pointer, and the island's panel runs the lit one on a click.
    private func hintRows(_ hints: ChordHints) -> some View {
        let rows = hints.rows(alt: n.hasAlt ? n.altLabel ?? "alt" : nil, waiting: waiting, codes: BannerCode.codes(n), links: BannerLink.links(n))
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                HStack(spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { i, item in
                        if i > 0 { Text(" · ") }
                        HintChip(item: item, onHover: onHintHover)
                    }
                }
            }
        }
        .font(.system(size: 11, weight: .medium).monospaced())
        .foregroundStyle(theme[\.gold]).padding(.top, 4)
    }

    /// Shrinks to nothing as the time runs out; a full line when the banner stays until acted on.
    @ViewBuilder private var countdown: some View {
        let now = Date().timeIntervalSince1970
        if let start = n.meetingStart, let end = n.meetingEnd, now >= start, end > now {
            // Once it has started: red fills in how much of the meeting is gone, over a faint track of the whole of it.
            CountdownBar(fraction: (now - start) / (end - start), seconds: end - now, color: NSColor(theme[\.red]), fill: true)
                .frame(width: Self.barWidth, height: 3)
                .background(theme[\.red].opacity(0.25))
        } else {
            let fraction = total.flatMap { t in remaining.map { min(1, max(0, $0 / t)) } } ?? 1
            CountdownBar(fraction: fraction, seconds: running ? remaining : nil, color: NSColor(theme[\.mauve]))
                .frame(width: Self.barWidth, height: 3)
        }
    }

    private var outlined: Bool { n.level != .info || n.reminder || n.meetingStart != nil }

    /// The first minute after the start, while the subtitle says "starting now": peach, bigger.
    private var startingNow: Bool { n.meetingStart.map { (0..<60).contains(Date().timeIntervalSince1970 - $0) } ?? false }

    /// From "1 min late" on: the subtitle and the outline turn red.
    private var late: Bool { n.meetingStart.map { Date().timeIntervalSince1970 >= $0 + 60 } ?? false }

    /// The app's icon, or a circle in the level colour with the title's first letter (prototype).
    @ViewBuilder private var avatar: some View {
        if let icon {
            Image(nsImage: icon).resizable().frame(width: 36, height: 36)
        } else {
            Text(n.title.prefix(1).uppercased())
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(theme[\.base])
                .frame(width: 36, height: 36)
                .background(Circle().fill(accent))
        }
    }

    private var accent: Color {
        if n.meetingStart != nil { return late ? theme[\.red] : startingNow ? theme[\.peach] : theme[\.sky] }
        return levelColor(n)
    }

    private func levelColor(_ n: GzymsNotification) -> Color {
        if n.meetingStart != nil { return theme[\.sky] }
        if n.reminder { return theme[\.gold] }
        return switch n.level {
        case .info: theme[\.sky]
        case .warning: theme[\.peach]
        case .error, .critical: theme[\.red]
        case .armageddon: theme[\.mauve]
        }
    }
}

/// A Core Animation pulse, like the countdown: the window server draws it, Gzyms spends nothing.
private struct PulsingIcon: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> PulseView { PulseView() }

    func updateNSView(_ v: PulseView, context: Context) {
        v.icon.contents = image.layerContents(forContentsScale: v.window?.backingScaleFactor ?? 2)
        guard v.icon.animation(forKey: "pulse") == nil else { return }
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.fromValue = 1
        a.toValue = 0.88
        a.duration = 0.7
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        v.icon.add(a, forKey: "pulse")
    }
}

/// An SF Symbol turning round, like PulsingIcon: the window server draws it. Still with animations off.
struct SpinningSymbol: NSViewRepresentable {
    let name: String, color: NSColor, size: CGFloat

    func makeNSView(context: Context) -> PulseView { PulseView() }

    func updateNSView(_ v: PulseView, context: Context) {
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular).applying(.init(paletteColors: [color]))
        v.icon.contents = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)?
            .layerContents(forContentsScale: v.window?.backingScaleFactor ?? 2)
        guard context.environment.animate else { v.icon.removeAnimation(forKey: "spin"); return }
        guard v.icon.animation(forKey: "spin") == nil else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = 0
        a.toValue = -2 * Double.pi  // clockwise
        a.duration = 1.6
        a.repeatCount = .infinity
        v.icon.add(a, forKey: "spin")
    }
}

/// The agents pill's border while an agent works. Core Animation draws every style, so the bar never redraws for it.
struct AgentBorderView: NSViewRepresentable {
    let style: AgentBorder
    let color: NSColor
    let radius: CGFloat

    func makeNSView(context: Context) -> BorderLayerView { BorderLayerView() }

    func updateNSView(_ v: BorderLayerView, context: Context) {
        // Animations off or Reduce motion: every style stands still, lit.
        let s = context.environment.animate ? style : .still
        guard v.style != s || v.color != color || v.radius != radius else { return }
        v.style = s; v.color = color; v.radius = radius
        v.needsLayout = true
    }
}

final class BorderLayerView: NSView {
    let line = CAShapeLayer()
    var style = AgentBorder.still, radius: CGFloat = 10
    var color: NSColor?
    private var drawn: (CGSize, AgentBorder)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        line.fillColor = nil
        line.lineWidth = 1.5
        line.lineCap = .round
        layer?.addSublayer(line)
    }

    required init?(coder: NSCoder) { nil }

    /// Clicks go to the pill under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard bounds.width > 0, drawn.map({ $0.0 != bounds.size || $0.1 != style }) ?? true else { return }
        drawn = (bounds.size, style)
        let r = bounds.insetBy(dx: 0.75, dy: 0.75)
        line.frame = bounds
        line.path = CGPath(roundedRect: r, cornerWidth: radius - 0.75, cornerHeight: radius - 0.75, transform: nil)
        line.strokeColor = color?.cgColor
        line.removeAllAnimations()
        line.lineDashPattern = nil
        line.opacity = 1
        line.shadowOpacity = 0
        switch style {
        case .comet:
            // One dash a quarter of the way round, its phase walking the whole perimeter.
            let perimeter = 2 * (r.width + r.height) - (8 - 2 * .pi) * (radius - 0.75)
            line.lineDashPattern = [NSNumber(value: perimeter * 0.25), NSNumber(value: perimeter * 0.75)]
            add("lineDashPhase", from: 0, to: -perimeter, duration: 2, reverses: false)
        case .pulse:
            add("opacity", from: 0.15, to: 0.9, duration: 0.8, reverses: true)
        case .glow:
            line.opacity = 0.35
            line.shadowColor = color?.cgColor
            line.shadowOffset = .zero
            line.shadowRadius = 4
            add("shadowOpacity", from: 0, to: 0.9, duration: 0.9, reverses: true)
        case .still:
            line.opacity = 0.8
        case .off:
            line.opacity = 0
        }
    }

    private func add(_ key: String, from: Double, to: Double, duration: Double, reverses: Bool) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.autoreverses = reverses
        a.repeatCount = .infinity
        if reverses { a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut) }
        line.add(a, forKey: key)
    }
}

final class PulseView: NSView {
    let icon = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        icon.contentsGravity = .resizeAspect
        layer?.addSublayer(icon)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        icon.frame = bounds  // a sublayer scales around its centre
    }
}

/// Sides and rounded bottom; no top edge (prototype).
private struct OpenTopOutline: Shape {
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 1, dy: 1)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: radius - 1)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: radius - 1)
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

/// The banner's letters, shown while the keyboard mode is on (plain letters) or a modifier leader is held (⌃O).
public struct ChordHints: Equatable, Sendable {
    /// Set once z was pressed: the snooze settles after a short pause or when the leader goes up.
    public var snoozeMinutes: Int?
    /// Set once y was pressed: which code it would copy. Settles like the snooze.
    public var copyIndex: Int?
    /// Set once ⇧O was pressed: which link it would open. Settles like the snooze.
    public var linkIndex: Int?
    public var verbs: Verbs
    /// The held modifier leader's symbol ("⌃"); nil = the mode is on, the letters go alone.
    public var hold: String?
    /// Says something for a moment in place of the letters ("No second action").
    public var note: String?
    public init(snoozeMinutes: Int?, copyIndex: Int? = nil, linkIndex: Int? = nil, verbs: Verbs = Verbs(), hold: String? = nil, note: String? = nil) {
        self.snoozeMinutes = snoozeMinutes; self.copyIndex = copyIndex; self.linkIndex = linkIndex; self.verbs = verbs; self.hold = hold; self.note = note
    }

    /// The hint lines, each a list of items. `alt` is the second action's name; nil = the banner has none.
    /// `codes`: what y can copy (`BannerCode`); none = no copy hint. `links`: what ⇧O can open (`BannerLink`); none = no link hint.
    public func rows(alt: String?, waiting: Int = 0, codes: [String] = [], links: [URL] = []) -> [[HintItem]] {
        if let note { return [[HintItem(note)]] }
        let v = verbs, h = hold ?? ""
        let k = { (l: String) in h.isEmpty ? l : h + l.uppercased() }
        if let m = snoozeMinutes { return [[HintItem("snooze \(m) min · \(k(v.snooze)) for longer")]] }
        if let i = copyIndex, codes.indices.contains(i) {
            let next = codes.count > 1 ? " · \(k(v.copy)) for next" : ""
            return [[HintItem("copy \(i + 1)/\(codes.count): \(Self.short(codes[i]))\(next)")]]
        }
        // A capital is shift (O); held, the chord names it (⌃⇧O). ⇧ alone reads badly in the monospaced row.
        let lk = h.isEmpty ? v.open.uppercased() : h + "⇧" + v.open.uppercased()
        if let i = linkIndex, links.indices.contains(i) {
            let next = links.count > 1 ? " · \(lk) for next" : ""
            return [[HintItem("open \(i + 1)/\(links.count): \(Self.site(links[i]))\(next)")]]
        }
        var rows = [[HintItem("\(k(v.open)) open", .open), HintItem("\(k(v.dismiss)) dismiss", .dismiss),
                     HintItem("\(k(v.snooze)) snooze", .snooze(minutes: KeyNav.snoozeMinutes[0]))]]
        if let first = codes.first {
            rows.append([HintItem("\(k(v.copy)) copy \(Self.short(first))", .copy(0))]
                        + (codes.count > 1 ? [HintItem("\(k(v.copy) + k(v.copy)) next code")] : []))
        }
        if let first = links.first {
            rows.append([HintItem("\(lk) open \(Self.site(first))", .link(0))] + (links.count > 1 ? [HintItem("\(lk + lk) next link")] : []))
        }
        if let alt { rows.append([HintItem("\(k(v.alt)) \(alt)", .alt)]) }
        if waiting > 0 { rows.append([HintItem("\(k(v.next)) next", .next), HintItem("\(k(v.prev)) prev", .previous), HintItem("\(waiting) more")]) }
        return rows
    }

    /// A code as the hint row has room for it.
    static func short(_ code: String) -> String { code.count > 16 ? code.prefix(15) + "…" : code }
    /// A link as the hint row names it: its host without www (never the path, which can carry a token).
    static func site(_ url: URL) -> String { short(url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "link") }
}

/// A hint with an action: gold behind it while the pointer is on it, so it reads as a button.
private struct HintChip: View {
    let item: HintItem
    let onHover: (ChordAction?, Bool) -> Void
    @State private var lit = false
    @Environment(\.theme) private var theme

    var body: some View {
        Text(item.text).lineLimit(1)
            .padding(.horizontal, 2)
            .foregroundStyle(lit ? theme[\.base] : theme[\.gold])
            .background(lit ? theme[\.gold] : .clear, in: RoundedRectangle(cornerRadius: 3))
            .padding(.horizontal, -2)
            .onHover { on in
                guard item.action != nil else { return }
                lit = on
                onHover(item.action, on)
            }
    }
}

/// One hint on the banner and what a click on it does; nil = just text.
public struct HintItem: Equatable, Sendable {
    public var text: String
    public var action: ChordAction?
    public init(_ text: String, _ action: ChordAction? = nil) { self.text = text; self.action = action }
}

/// The countdown runs as a Core Animation animation, so the window server draws it and Gzyms spends nothing.
/// A SwiftUI timeline redrew it in-process and cost ~4% CPU for as long as a banner was up.
private struct CountdownBar: NSViewRepresentable {
    let fraction: Double
    let seconds: Double?
    let color: NSColor
    /// true = grows to full in `seconds` (meeting progress) instead of shrinking to nothing.
    var fill = false

    func makeNSView(context: Context) -> BarLayerView { BarLayerView() }

    func updateNSView(_ v: BarLayerView, context: Context) {
        v.fraction = fraction; v.color = color
        v.needsDisplay = true
        v.bar.removeAllAnimations()
        v.bar.isHidden = seconds == nil
        guard let seconds, seconds > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        v.bar.backgroundColor = color.cgColor
        v.bar.frame = CGRect(x: 0, y: 0, width: BannerView.barWidth * fraction, height: 3)
        v.bar.bounds.size.width = fill ? BannerView.barWidth : 0
        CATransaction.commit()
        let a = CABasicAnimation(keyPath: "bounds.size.width")
        a.fromValue = BannerView.barWidth * fraction
        a.toValue = fill ? BannerView.barWidth : 0
        a.duration = seconds
        v.bar.add(a, forKey: "countdown")
    }
}

final class BarLayerView: NSView {
    let bar = CALayer()
    var fraction = 1.0
    var color: NSColor?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        bar.anchorPoint = .zero
        layer?.addSublayer(bar)
    }

    required init?(coder: NSCoder) { nil }

    /// The still bar (paused, until acted on, previews); the moving one is the sublayer.
    override func draw(_ dirtyRect: NSRect) {
        guard bar.isHidden, let color else { return }
        color.setFill()
        NSRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height).fill()
    }
}
