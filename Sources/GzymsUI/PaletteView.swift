import GzymsCore
import SwiftUI

/// One row of the command palette: a Settings tab or setting, an action, a plugin's row, a device, a meeting, an agent,
/// a workspace, a theme or a notification still on a list.
public struct PaletteItem: Identifiable {
    public let id: String
    public let title: String
    /// The grey word on the right: Settings, Action, Theme, or a notification's app.
    public let kind: String
    /// Searched along with the title.
    public let words: String
    public let run: () -> Void
    /// ⌘Enter: a notification's second action, as on its banner.
    public let alt: (() -> Void)?
    /// On an equal score the lower one goes first: 0 Settings tabs and actions, 1 the rest of Gzyms, 2 plugin rows and notifications.
    public let tier: Int
    /// A notification's codes and links (`BannerCode`, `BannerLink`): ⌘Y copies the first code, ⌘⇧O opens the first link.
    public let codes: [String]
    public let links: [URL]
    public init(id: String, title: String, kind: String, words: String = "", tier: Int = 1, alt: (() -> Void)? = nil,
                codes: [String] = [], links: [URL] = [], run: @escaping () -> Void) {
        self.id = id; self.title = title; self.kind = kind; self.words = words; self.tier = tier; self.alt = alt; self.run = run
        self.codes = codes; self.links = links
    }

    /// A notification's row: found by its app, title and text. Enter opens it like a click, ⌘Enter takes its second action.
    public init(note n: GzymsNotification, app: String, alt: (() -> Void)?, run: @escaping () -> Void) {
        self.init(id: "note:\(n.id)", title: n.title, kind: app, words: [app, n.subtitle, n.body].compactMap { $0 }.joined(separator: " "),
                  tier: 2, alt: alt, codes: BannerCode.codes(n), links: BannerLink.links(n), run: run)
    }

    /// What the keys do on this row, shown while it is selected.
    public var hints: [String] {
        (alt == nil ? [] : ["⌘↩ second action"]) + codes.prefix(1).map { "⌘Y copy \(ChordHints.short($0))" }
            + links.prefix(1).map { "⌘⇧O open \(ChordHints.site($0))" }
    }
}

extension SettingsTab {
    /// What the tab holds, so "leader" finds Shortcuts and "battery" finds General.
    public var keywords: String {
        switch self {
        case .general: "workspaces caffeine display awake battery config notch tiling omniwm aerospace spaces mission control"
        case .appearance: "look cpu chart device icons"
        case .animations: "motion animations reduce banner entry icon first drop notch unroll pop fade speed slow fast"
        case .themes: "theme colors colours"
        case .notifications: "banners levels armageddon sound dnd disturb phone pushover push"
        case .apps: "app rules banner count skip mute"
        case .modules: "order layout bar pills drag sides modules"
        case .plugins: "plugin add catalog make own"
        case .calendar: "meetings reminders calendars join"
        case .agents: "tuios claude coding agents"
        case .audio: "audio devices speaker microphone icon"
        case .sounds: "sound chime alert"
        case .shortcuts: "keyboard leader keys verbs letters mic mute microphone menu hotkey"
        case .permissions: "grants accessibility full disk access privacy"
        case .hacks: "media keys music browser tabs instant notification center"
        case .debug: "anomaly hud usage log report problem bug"
        case .about: "version update tutorial website logo license changes"
        }
    }
}

/// What the palette shows: the typed query, the rows that fit it and the highlighted one.
@Observable @MainActor
public final class PaletteState {
    /// A new query selects the best match. The rows from `last` ("Flag this moment: …") are never selected by default, only by a
    /// key that moves onto them: with nothing else shown, nothing is selected and Enter does nothing (Greg, 2026-11-24).
    public var query = "" { didSet { selected = shown.count > last(query).count ? 0 : -1 } }
    public var selected = 0
    public var items: [PaletteItem] = []
    /// Rows made from the query itself ("dnd 1h").
    @ObservationIgnored public var extra: (String) -> [PaletteItem] = { _ in [] }
    /// Rows made from the query that go under every match, so Enter never picks them by accident ("Flag this moment: …").
    @ObservationIgnored public var last: (String) -> [PaletteItem] = { _ in [] }
    public static let limit = 8

    public init() {}

    public var shown: [PaletteItem] {
        let end = last(query)
        return Array((extra(query) + paletteRank(query, items, tier: \.tier, words: \.words) { $0.title }).prefix(Self.limit - end.count)) + end
    }
    public var current: PaletteItem? { let s = shown; return s.indices.contains(selected) ? s[selected] : nil }
    public func move(_ by: Int) { selected = min(max(selected + by, 0), max(shown.count - 1, 0)) }

    /// ⌘ and a key on the selected row: Y copies its code, ⇧O opens its link; nil = the row has none, the key does nothing.
    /// shortcut: always the first code or link, the hint names it; cycle like the banner's yy if a second one is ever missed.
    public func keyAction(_ key: String, shift: Bool) -> PaletteKeyAction? {
        guard let c = current else { return nil }
        switch (key.lowercased(), shift) {
        case ("y", false): return c.codes.first.map(PaletteKeyAction.copy)
        case ("o", true): return c.links.first.map(PaletteKeyAction.link)
        default: return nil
        }
    }
}

public enum PaletteKeyAction: Equatable, Sendable { case copy(String), link(URL) }

/// The command palette (leader, then space): a field and the rows that fit. The panel takes the arrows, Enter and Esc.
public struct PaletteView: View {
    @Bindable var state: PaletteState
    let run: (PaletteItem) -> Void
    /// The window follows the content's size as the list grows and shrinks.
    let resize: (CGSize) -> Void
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    public init(state: PaletteState, run: @escaping (PaletteItem) -> Void, resize: @escaping (CGSize) -> Void = { _ in }) {
        self.state = state; self.run = run; self.resize = resize
    }

    public var body: some View {
        let shown = state.shown
        VStack(alignment: .leading, spacing: 0) {
            TextField("Search settings, actions, plugins and more", text: $state.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .padding(.horizontal, 16).padding(.vertical, 13)
                .focused($focused)
            if !shown.isEmpty || !state.query.isEmpty {
                Rectangle().fill(theme[\.surface]).frame(height: 1)
                VStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                        HStack {
                            // One line per row: a long PR or build title ends in "…".
                            Text(item.title).font(.system(size: 13, weight: i == state.selected ? .semibold : .regular))
                                .lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 12)
                            if i == state.selected {
                                ForEach(item.hints, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(theme[\.overlay]).fixedSize() }
                            }
                            Text(item.kind).font(.system(size: 11)).foregroundStyle(theme[\.overlay]).fixedSize()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(i == state.selected ? theme[\.mauve].opacity(0.3) : .clear))
                        .contentShape(Rectangle())
                        .onTapGesture { run(item) }
                    }
                    if shown.isEmpty {
                        Text("Nothing found").font(.system(size: 13)).foregroundStyle(theme[\.overlay])
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 6)
                    }
                }
                .padding(6)
            }
        }
        .frame(width: 560)
        .foregroundStyle(theme[\.text])
        .background(theme[\.base])
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme[\.mauve], lineWidth: 1))
        .onGeometryChange(for: CGSize.self, of: \.size, action: resize)
        .onAppear { focused = true }
    }
}
