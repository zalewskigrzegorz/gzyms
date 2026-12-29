import AppKit
import CoreAudio
import GzymsCore
import SwiftUI
import Testing
@testable import GzymsUI

let fixedNow = Date(timeIntervalSince1970: 1_793_400_000)  // 2026-10-30, a fixed clock

/// Every preview is checked against its pattern in Snapshots/ (Greg, 2026-10-31: a look test before each deploy).
/// A changed look fails the test and leaves the new picture in $TMPDIR/gzyms-snapshots. Meant it? Then
/// `GZYMS_RECORD=1 swift test` writes the new patterns. `GZYMS_PREVIEW_DIR=<dir>` also copies every PNG there.
@MainActor func preview(_ view: some View, _ name: String, width: CGFloat? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
    let env = ProcessInfo.processInfo.environment
    // Nothing from this Mac: every file icon is the same drawn square.
    let v = NSHostingView(rootView: view.environment(\.fileIcon) { _ in fakeIcon }.environment(\.fixedNow, fixedNow))
    v.frame = NSRect(origin: .zero, size: width.map { NSSize(width: $0, height: 36) } ?? v.fittingSize)
    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds), let png = { v.cacheDisplay(in: v.bounds, to: rep)
        return rep.representation(using: .png, properties: [:]) }() else { Issue.record("\(name): could not render", sourceLocation: sourceLocation); return }
    if let dir = env["GZYMS_PREVIEW_DIR"] { try? png.write(to: URL(filePath: dir).appending(path: "\(name).png")) }

    let pattern = snapshotDir.appending(path: "\(name).png")
    guard env["GZYMS_RECORD"] != "1", let old = NSBitmapImageRep(data: (try? Data(contentsOf: pattern)) ?? Data()) else {
        try? FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
        try? png.write(to: pattern)
        if env["GZYMS_RECORD"] != "1" { Issue.record("\(name): no pattern yet, wrote \(pattern.path). Look at it, then run again.", sourceLocation: sourceLocation) }
        return
    }
    let changed = pixelsChanged(old, rep)
    guard changed > 0.002 else { return }  // anti-aliasing noise stays under 0.2 % of the pixels
    let out = FileManager.default.temporaryDirectory.appending(path: "gzyms-snapshots")
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try? png.write(to: out.appending(path: "\(name).png"))
    Issue.record("\(name): looks different (\(String(format: "%.1f", changed * 100)) % of pixels). New picture: \(out.path)/\(name).png",
                 sourceLocation: sourceLocation)
}

/// An app or file icon that is the same on every Mac: a rounded square in two colours.
let fakeIcon = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
    NSColor(deviceRed: 0.55, green: 0.3, blue: 1, alpha: 1).setFill()
    NSBezierPath(roundedRect: r.insetBy(dx: 4, dy: 4), xRadius: 14, yRadius: 14).fill()
    NSColor(deviceRed: 0.55, green: 0.91, blue: 0.99, alpha: 1).setFill()
    NSBezierPath(ovalIn: r.insetBy(dx: 20, dy: 20)).fill()
    return true
}

private let snapshotDir = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Snapshots")

/// Share of pixels where a channel moved by more than 16 of 255; a different size counts as all of them.
func pixelsChanged(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Double {
    guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return 1 }
    let (pa, pb) = (rgba(a), rgba(b))
    if pa == pb { return 0 }
    var changed = 0
    pa.withUnsafeBufferPointer { x in
        pb.withUnsafeBufferPointer { y in
            var i = 0
            while i < x.count {
                if abs(Int(x[i]) - Int(y[i])) > 16 || abs(Int(x[i + 1]) - Int(y[i + 1])) > 16
                    || abs(Int(x[i + 2]) - Int(y[i + 2])) > 16 || abs(Int(x[i + 3]) - Int(y[i + 3])) > 16 { changed += 1 }
                i += 4
            }
        }
    }
    return Double(changed) / Double(max(1, pa.count / 4))
}

/// The picture as plain RGBA bytes, whatever layout the rep keeps them in.
private func rgba(_ rep: NSBitmapImageRep) -> [UInt8] {
    let w = rep.pixelsWide, h = rep.pixelsHigh
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    bytes.withUnsafeMutableBytes { buf in
        guard let cg = rep.cgImage, let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return bytes
}

@Test func pixelsChangedSeesARealChangeOnly() throws {
    // Device RGB colours: the rep stores only what it can map straight.
    func grey(_ v: Double) -> NSColor { NSColor(deviceRed: v, green: v, blue: v, alpha: 1) }
    func rep(_ v: Double, dot: Bool = false) -> NSBitmapImageRep {
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 10, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for x in 0..<10 { for y in 0..<10 { r.setColor(grey(v), atX: x, y: y) } }
        if dot { r.setColor(grey(1), atX: 3, y: 3) }
        return r
    }
    #expect(pixelsChanged(rep(0), rep(0)) == 0)
    #expect(pixelsChanged(rep(0), rep(0, dot: true)) == 0.01)
    #expect(pixelsChanged(rep(0), rep(0.03)) == 0)  // under the noise floor
}

@MainActor @Test func redrawComparesOnlyItsKey() {
    let a = Redraw(1, "x") { Text("a") }, b = Redraw(1, "x") { Text("other content, same key") }
    #expect(a == b)  // the content (and its closures) never decides
    #expect(Redraw(1, "x") { EmptyView() } != Redraw(2, "x") { EmptyView() })
}

@MainActor @Test func previews() {
    let ws = [BarWorkspace(number: 1, color: "green", isActive: true, appBundleIDs: []),
              BarWorkspace(number: 2, color: "peach", isActive: false, appBundleIDs: [])]
    let series = (0..<30).map { Double($0 * 3 % 70) + 5 }
    let mem = MemorySample(used: 31 << 30, total: 36 << 30, swap: 1_288_490_189)
    // The two own themes and four terminal palettes, dark and light: enough to see the mapping hold.
    for theme in Theme.builtIn + ["dracula", "nord", "catppuccin_latte", "gruvbox_light"].compactMap(Theme.named) {
        preview(BarView(workspaces: ws, small: false, notch: nil, stale: false, now: fixedNow, cpu: 12, cpuSeries: series,
                        memory: mem, icon: { _ in nil }).environment(\.theme, theme), "bar-\(theme.name)", width: 900)
    }
    // A laptop-like notch with a long track: the title gives way, nothing slides under the notch.
    let song = NowPlaying(title: "Pray for Silence (Extended Version)", artist: "Some Band", playing: true, at: fixedNow.timeIntervalSince1970)
    preview(BarView(workspaces: ws, small: false, notch: NotchGap(minX: 660, maxX: 852), stale: false, now: fixedNow, cpu: 12,
                    cpuSeries: series, memory: mem, icon: { _ in nil }, media: mediaItems(song, tabs: [], now: fixedNow.timeIntervalSince1970)),
            "bar-notch-music", width: 1512)
    preview(TopProcessesView(top: [ProcessCPU(pid: 1, name: "Vimma", percent: 14.2)]), "cpu-popup")
    preview(MemoryDetailsView(memory: mem), "memory-popup")
    let net = NetSample(down: 1_234_000, up: 30_400, kind: .wifi, ip: "192.168.1.23", tailscale: "100.90.5.9", proxy: "127.0.0.1:9090")
    let down = (0..<60).map { $0 % 9 == 0 ? 3e6 : 2e5 }, up = (0..<60).map { $0 % 7 == 0 ? 6e5 : 3e4 }
    preview(NetworkView(net: net, small: false), "net-pill-proxy")
    preview(NetworkDetailsView(net: net, down: down, up: up), "net-popup")
    let weak = BatterySample(percent: 78, plugged: true, charging: false, adapterW: 30, systemW: 44, batteryW: -14)
    preview(BatteryView(battery: weak, warning: .chargerTooWeak, small: false), "battery-pill-weak")
    preview(BatteryDetailsView(battery: weak), "battery-popup")
    func banner(_ level: NotifyLevel, body: String?, reminder: Bool = false) -> GzymsNotification {
        GzymsNotification(id: "p", app: nil, level: level, title: "Build finished", subtitle: "gzyms · main", body: body,
                          link: nil, altLink: nil, sound: nil, at: fixedNow, reminder: reminder)
    }
    preview(BannerView(n: banner(.info, body: "All 112 tests green."), icon: nil, remaining: 4, total: 6, topInset: 30), "banner-info")
    let long = "The release build failed on GzymsUI because a view picked a colour of its own instead of a theme token, "
        + "and the check script stops at the first red test so nothing after it ran."
    preview(BannerView(n: banner(.error, body: long), icon: nil, remaining: 3, total: 12, topInset: 32), "banner-error-long-body")
    preview(BannerView(n: banner(.critical, body: "Disk almost full."), icon: nil, remaining: nil, total: nil), "banner-critical")
    preview(BannerView(n: banner(.info, body: "Standup in 3 min.", reminder: true), icon: nil, remaining: nil, total: nil),
            "banner-reminder")
    preview(BannerView(n: banner(.info, body: "All 112 tests green."), icon: nil, remaining: 4, total: 6, hints: ChordHints(snoozeMinutes: nil)),
            "banner-hints")
    preview(BannerView(n: banner(.info, body: "All 112 tests green."), icon: nil, remaining: 4, total: 6, hints: ChordHints(snoozeMinutes: 10)),
            "banner-hints-snooze")
    preview(BannerView(n: banner(.info, body: "Code 482913, see https://example.com/pull/1 or https://www.github.com/a"), icon: nil, remaining: 4, total: 6,
                       hints: ChordHints(snoozeMinutes: nil)), "banner-hints-link")
    var named = banner(.info, body: "Agent 3 waits for you.")
    named.altLink = "https://example.com"
    named.altLabel = "Open in agent"
    preview(BannerView(n: named, icon: nil, remaining: 4, total: 6, hints: ChordHints(snoozeMinutes: nil, hold: "⌃")), "banner-hints-named-alt")
    preview(BannerView(n: banner(.warning, body: "Three more wait under it."), icon: nil, remaining: 4, total: 8,
                       hints: ChordHints(snoozeMinutes: nil), topInset: 30, queue: [banner(.error, body: nil), banner(.info, body: nil), banner(.info, body: nil, reminder: true)]), "banner-stack")
    var reminder = banner(.info, body: "Standup in 3 min.", reminder: true)
    reminder.id = "r"
    reminder.at = fixedNow.addingTimeInterval(-120)
    let older = GzymsNotification(id: "o", app: nil, level: .info, title: "Deploy done", subtitle: nil, body: nil, link: nil, altLink: nil,
                                  sound: nil, at: fixedNow.addingTimeInterval(-3600))
    preview(BannerView(n: .pending(app: "com.app", at: fixedNow), icon: nil, remaining: nil, total: nil), "banner-pending")
    preview(InboxList(notes: [reminder, older]), "inbox-list")
    preview(BellView(notes: [older], small: false), "bell")
    preview(BellView(notes: [reminder, older], small: false, missed: true), "missed")
    preview(InboxList(notes: [older], title: missedTitle(1)), "missed-list")
    // Whose count: the app's own Dock badge, Gzyms's list, both.
    for theme in Theme.builtIn + ["catppuccin_latte"].compactMap(Theme.named) {
        let apps = BarWorkspace(number: 1, color: "green", isActive: true, appBundleIDs: ["app", "gzyms", "both", "many"])
        preview(WorkspaceItem(ws: apps, small: false, icon: { _ in fakeIcon }, inboxes: ["gzyms": [older, reminder], "both": [older], "many": [older, reminder]])
            .padding(10).background(theme[\.base]).environment(\.theme, theme)
            .environment(\.dockBadges, ["app": "3", "both": "12", "many": "998"]),
        "app-counts-\(theme.name)")
    }
    var np = NowPlaying(title: "Midnight City", artist: "M83", app: "com.spotify.client", appName: "Spotify", playing: true,
                        elapsed: 75, duration: 243, at: Date().timeIntervalSince1970)
    let music = mediaItems(np, tabs: [], now: np.at)
    let icon: (String) -> NSImage? = { _ in fakeIcon }
    preview(MusicView(items: music, small: false, icon: icon) { _ in }, "music-pill")
    preview(MusicView(items: music, small: false, icon: icon) { _ in }.frame(width: 120), "music-pill-short")
    preview(MusicView(items: music, small: false, icon: icon) { _ in }.frame(width: 60), "music-pill-icon")
    // Music, a film in a tab and an app that can only be gone to: the tail icons, then the icons alone.
    np.others = [MediaSource(app: "com.apple.podcasts", appName: "Podcasts", title: "A talk", playing: false)]
    let film = BrowserTab(id: "t", url: "https://www.youtube.com/watch?v=1", media: [.init(i: 0, title: "Art being a rizz master", playing: true)])
    let many = mediaItems(np, tabs: [film], now: np.at)
    preview(MusicView(items: many, small: false, icon: icon) { _ in }, "music-pill-sources")
    preview(MusicView(items: many, small: false, icon: icon) { _ in }.frame(width: 70), "music-pill-sources-icons")
    preview(MusicDetailsView(items: many, icon: icon) { _ in }, "music-popup")
    let awake = CaffeineState(until: fixedNow.addingTimeInterval(105 * 60))
    preview(HStack { CaffeineView(state: nil, now: fixedNow, small: false) { _ in }; CaffeineView(state: awake, now: fixedNow, small: false) { _ in } },
            "caffeine-pills")
    preview(CaffeinePopup(state: awake, now: fixedNow) { _ in }, "caffeine-popup")
    let quiet = fixedNow.addingTimeInterval(45 * 60)
    preview(HStack { DNDView(until: nil, now: fixedNow, small: false) { _ in }; DNDView(until: quiet, now: fixedNow, small: false) { _ in } },
            "dnd-pills")
    preview(DNDPopup(until: quiet, now: fixedNow) { _ in }, "dnd-popup")
    let load: [Double] = [5, 10, 20, 40, 95, 60, 30, 15, 8, 12, 85, 20]
    preview(HStack { CPUView(percent: 20, series: load, chart: .line, small: false); CPUView(percent: 20, series: load, chart: .bars, small: false) },
            "cpu-charts")
    preview(BarChart(values: load, threshold: 50, floor: 10, unit: "%").frame(width: 360).padding(8), "hud-chart")
    let parked = ["/fake/Report.pdf", "/fake/screenshot with a long name.png", "/fake/notes.md"].map { URL(fileURLWithPath: $0) }
    preview(HStack { ShelfView(files: [], small: false, dropping: true) { _ in }; ShelfView(files: parked, small: false, dropping: false) { _ in } },
            "shelf-pills")
    preview(ShelfPopup(files: parked) { _ in }, "shelf-popup")
    preview(HStack { ShelfDropZoneView(topInset: 32) { _ in }.frame(width: 340, height: 128)
        ShelfDropZoneView(topInset: 0, over: true) { _ in }.frame(width: 340, height: 96) }, "shelf-drop-zone")
    preview(PluginMenuView(rows: [
        PluginRow(id: "pr:1", text: "#1187  fix(login): show a clear error when the sign-in service is down", tag: "resolve", color: "sky", detail: ":bubble.left: comments"),
        PluginRow(id: "pr:2", text: "dotfiles#42  Move the shell prompt to a theme of its own", tag: "blocked", color: "lavender"),
    ]) { _, _ in }, "plugin-menu")
    // The GitHub pills as the plugins print them: one glyph per state with the number of PRs (runs) in it, the same glyph and word in the list.
    func pill(_ plugin: String, _ text: String, _ icon: String, _ color: String) -> some View {
        let item = PluginItem(id: plugin, text: text, icon: icon, color: color)
        return VStack(alignment: .leading, spacing: 8) {
            PluginPillView(pill: PluginPill(plugin: plugin, item: item), small: true) { _, _ in }
            PluginPillView(pill: PluginPill(plugin: plugin, item: item), small: false) { _, _ in }
        }.padding(8)
    }
    preview(pill("gh-prs", ":xmark.circle@red: 2 :checkmark.circle@green: 1 :bubble.left@sky: 3 :square.and.pencil@mauve: 1", "arrow.triangle.branch", "red"), "gh-prs-pill")
    // Every row says its state and what its CI did, a draft too. Green passed, red failed, gold waiting.
    preview(PluginMenuView(rows: [
        PluginRow(headline: RowHeadline(value: "9", unit: "open pull requests")),
        PluginRow(stats: [RowStat(label: "fix", value: "3", color: "red"), RowStat(label: "merge", value: "1", color: "green"),
                          RowStat(label: "comments", value: "2", color: "sky"), RowStat(label: "draft", value: "1", color: "mauve")]),
        PluginRow(separator: true),
        PluginRow(id: "pr:o/r#31", text: "r#31  fix(cart): keep the coupon when the basket is split", tag: ":xmark.circle: fix", color: "red",
                  detail: ":xmark.circle@red: failed  :bubble.left@sky: comments"),
        PluginRow(id: "pr:o/r#30", text: "r#30  fix(login): show a clear error when sign-in is down", tag: ":xmark.circle: fix", color: "red",
                  detail: ":checkmark.circle@green: passed  :exclamationmark.triangle@red: conflict"),
        PluginRow(id: "pr:o/r#29", text: "r#29  feat(api): paginate the list", tag: ":xmark.circle: fix", color: "red",
                  detail: ":arrow.triangle.2.circlepath@gold: running  :exclamationmark.circle@peach: changes requested"),
        PluginRow(id: "pr:o/r#28", text: "r#28  chore(deps): bump the router", tag: ":checkmark.circle: merge", color: "green", detail: ":checkmark.circle@green: passed"),
        PluginRow(id: "pr:o/r#27", text: "r#27  feat(search): rank by recency", tag: ":hourglass: review?", color: "gold", detail: ":checkmark.circle@green: passed"),
        PluginRow(id: "pr:o/r#26", text: "r#26  perf(db): add an index", tag: ":arrow.triangle.2.circlepath: CI runs", color: "gold", detail: ":arrow.triangle.2.circlepath@gold: running"),
        PluginRow(id: "pr:o/r#24", text: "r#24  fix(auth): refresh the token", tag: ":checkmark.bubble: resolve", color: "peach", detail: ":checkmark.circle@green: passed"),
        PluginRow(id: "pr:o/r#23", text: "r#23  docs: the new setup", tag: ":lock.circle: blocked", color: "peach", detail: ":circle.dashed: no CI"),
        PluginRow(id: "pr:o/r#25", text: "r#25  wip: move the prompt to a theme", tag: ":square.and.pencil: draft", color: "mauve",
                  detail: ":checkmark.circle@green: passed  :bubble.left@sky: comments"),
    ]) { _, _ in }, "gh-prs-popup")
    // A PR row with the agents on its branch (a dot per agent, needs-you first), and an agent row with its branch and PR.
    func withAgents(_ r: PluginRow, _ a: [RowAgent]) -> PluginRow { var r = r; r.agents = a; r.alt = a.first.map { .agent($0.key) }; return r }
    func withGit(_ r: PluginRow, _ g: String, pr: Bool) -> PluginRow { var r = r; r.gitLine = g; r.alt = pr ? .row(plugin: "gh-prs", id: "pr:1") : nil; return r }
    let agentItem = PluginItem(id: "prs", text: ":xmark.circle@red: 1 :checkmark.circle@green: 2", icon: "arrow.triangle.branch", color: "red",
                               menu: [withAgents(PluginRow(id: "pr:1", text: "r"), [RowAgent(key: "k", name: "n", state: .waits)])])
    preview(VStack(alignment: .leading, spacing: 8) {
        PluginPillView(pill: PluginPill(plugin: "gh-prs", item: agentItem), small: true) { _, _ in }
        PluginPillView(pill: PluginPill(plugin: "gh-prs", item: agentItem), small: false) { _, _ in }
    }.padding(8), "gh-prs-pill-agent")
    preview(PluginMenuView(rows: [
        PluginRow(headline: RowHeadline(value: "4", unit: "open pull requests")),
        PluginRow(separator: true),
        withAgents(PluginRow(id: "pr:o/r#31", text: "r#31  fix(cart): keep the coupon when the basket is split", tag: ":xmark.circle: fix", color: "red",
                             detail: ":checkmark.circle@green: passed  :exclamationmark.circle@peach: changes requested"),
                   [RowAgent(key: "a", name: "coupon-split", state: .working)]),
        PluginRow(id: "pr:o/r#28", text: "r#28  chore(deps): bump the router", tag: ":checkmark.circle: merge", color: "green", detail: ":checkmark.circle@green: passed"),
        withAgents(PluginRow(id: "pr:o/r#27", text: "r#27  feat(search): rank by recency", tag: ":hourglass: review?", color: "gold", detail: ":circle.dashed: no CI"),
                   [RowAgent(key: "b", name: "search: ranking", state: .waits), RowAgent(key: "c", name: "review ranking", state: .done)]),
        PluginRow(id: "pr:o/r#25", text: "r#25  wip: move the prompt to a theme", tag: ":square.and.pencil: draft", color: "mauve", detail: ":xmark.circle@red: failed"),
    ]) { _, _ in }, "gh-prs-popup-agents")
    preview(PluginMenuView(rows: [
        withGit(PluginRow(id: "tuios:1", text: "search: ranking · approve AskUserQuestion", tag: "waits", color: "peach", detail: "gzyms"),
                "feat/rank  :checkmark.circle@green: passed", pr: true),
        withGit(PluginRow(id: "tuios:2", text: "coupon-split", tag: "working", color: "sky", detail: "Wintermute"),
                "fix/coupon  :checkmark.circle@green: passed  :exclamationmark.circle@peach: changes requested", pr: true),
        withGit(PluginRow(id: "tuios:3", text: "Lepsze widgety", tag: "working", color: "sky", detail: "gzyms"), "feat/plugin-blocks", pr: false),
        withGit(PluginRow(id: "tuios:6", text: "Review: organization name in the picker", tag: "done", color: "green",
                          detail: "redocly-claude-zumigo-custom-branding-db3721"), "claude/zumigo-custom-branding-db3721", pr: false),
        PluginRow(id: "tuios:4", text: "dotfiles cleanup", tag: "done", color: "green", detail: "dotfiles"),
        PluginRow(id: "tuios:5", text: "Bon Empik", tag: "idle", color: "overlay", detail: "bazgroly", dim: true),
    ]) { _, _ in }, "agents-popup-branches")
    preview(pill("gh-builds", ":xmark.circle@red: 1 :arrow.triangle.2.circlepath@gold: 2 :checkmark.circle@green: 5", "hammer", "red"), "gh-builds-pill")
    preview(PluginMenuView(rows: [
        PluginRow(id: "t:o/r#31", text: "r#31  fix(cart): keep the coupon when the basket is split", tag: ":xmark.circle: failed", color: "red", detail: "unit, lint"),
        PluginRow(id: "t:o/r#28", text: "r#28  chore(deps): bump the router", tag: ":arrow.triangle.2.circlepath: running", color: "gold"),
        PluginRow(id: "t:o/r@main", text: "r@main", tag: ":arrow.triangle.2.circlepath: running", color: "gold"),
        PluginRow(id: "t:o/r#27", text: "r#27  feat(search): rank by recency", tag: ":checkmark.circle: passed", color: "green"),
        PluginRow(id: "t:o/r#22", text: "r#22  ci: a check waits for an action", tag: ":minus.circle: done", color: "overlay"),
        PluginRow(id: "t:o/r#21", text: "r#21  docs: the new setup", tag: ":circle.dashed: no CI", color: "overlay"),
    ]) { _, _ in }, "gh-builds-popup")
    // A pill that cannot get its data greys out with a small warning. Its popup says what broke and since when, the old rows sit under it dimmed (#62).
    let utc = TimeZone(identifier: "UTC")!
    let broke = PluginFailure(message: "gh is logged out. Run gh auth login in a terminal. This pill updates by itself after that.", since: fixedNow.addingTimeInterval(-1800))
    let oldPill = PluginItem(id: "prs", text: ":xmark.circle@red: 2 :checkmark.circle@green: 1", icon: "arrow.triangle.branch", color: "red")
    preview(VStack(alignment: .leading, spacing: 8) {
        PluginPillView(pill: PluginPill(plugin: "gh-prs", item: oldPill), small: false) { _, _ in }
        PluginPillView(pill: PluginPill(plugin: "gh-prs", item: oldPill, failure: broke), small: true) { _, _ in }
        PluginPillView(pill: PluginPill(plugin: "gh-prs", item: oldPill, failure: broke), small: false) { _, _ in }
    }.padding(8).environment(\.timeZone, utc), "plugin-pill-failed")
    preview(PluginMenuView(rows: [
        PluginRow(id: "pr:o/r#31", text: "r#31  fix(cart): keep the coupon when the basket is split", tag: ":xmark.circle: fix", color: "red", detail: ":xmark.circle@red: failed"),
        PluginRow(id: "pr:o/r#28", text: "r#28  chore(deps): bump the router", tag: ":checkmark.circle: merge", color: "green", detail: ":checkmark.circle@green: passed"),
    ], failure: broke) { _, _ in }.environment(\.timeZone, utc), "plugin-popup-failed")
    preview(PluginMenuView(rows: [], failure: PluginFailure(message: "The plugin stopped (exit 1). Starting it again in 4 s.", since: fixedNow.addingTimeInterval(-90))) { _, _ in }
        .environment(\.timeZone, utc), "plugin-popup-failed-alone")
    // The star watcher: a gold star with the total, a row per repo.
    preview(pill("star-watcher", "15", "star.fill", "gold"), "star-watcher-pill")
    let perDay: [Double] = [0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 1, 0, 0, 3, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 1]
    preview(PluginMenuView(rows: [
        PluginRow(color: "gold", headline: RowHeadline(value: "15", unit: "2 repos",
                                                       deltas: [RowChip(label: "7 d", text: "+2", color: "green"), RowChip(label: "30 d", text: "+10", color: "green")])),
        PluginRow(chart: RowChart(values: perDay, labels: (0..<30).map { "\($0 + 1) Oct" }, kind: .bars, color: "gold")),
        PluginRow(separator: true),
        PluginRow(id: "zalewskigrzegorz/gzyms", text: "zalewskigrzegorz/gzyms", detail: ":star.fill@gold: 12"),
        PluginRow(id: "zalewskigrzegorz/tuios", text: "zalewskigrzegorz/tuios", detail: ":star.fill@gold: 3"),
        PluginRow(text: "Not found: zalewskigrzegorz/gone"),
    ]) { _, _ in }, "star-watcher-popup")
    // Popup blocks: a headline with changes, a chart with a threshold and stat tiles (pln-usd), meters per level (pollen).
    let usd: [Double] = [3.9022, 3.9211, 3.9177, 3.9042, 3.8952, 3.8827, 3.8974, 3.8959, 3.8889, 3.8886, 3.9247, 3.9293, 3.9542, 3.9624, 3.9473, 3.9251, 3.9389, 3.9526, 3.9097, 3.9101, 3.9321, 3.9199, 3.9099, 3.9676, 3.9852, 4.0007, 4.0022, 4.017, 4.0176, 4.0613]
    let days = ["9 Oct", "12 Oct", "13 Oct", "14 Oct", "15 Oct", "16 Oct", "19 Oct", "20 Oct", "21 Oct", "22 Oct", "23 Oct", "26 Oct", "27 Oct", "28 Oct", "29 Oct", "30 Oct", "2 Nov", "3 Nov", "4 Nov", "5 Nov", "6 Nov", "9 Nov", "10 Nov", "12 Nov", "13 Nov", "16 Nov", "17 Nov", "18 Nov", "19 Nov", "20 Nov"]
    preview(PluginMenuView(rows: [
        PluginRow(color: "green", headline: RowHeadline(value: "4.0613", unit: "PLN per USD · NBP, 20 Nov",
                                                        deltas: [RowChip(label: "1 d", text: "+0.0437", color: "green"), RowChip(label: "7 d", text: "+0.0761", color: "green"),
                                                                 RowChip(label: "30 d", text: "+0.1591", color: "green")])),
        PluginRow(chart: RowChart(values: usd, labels: days, line: RowRule(value: 4.0, label: "threshold"), color: "sky")),
        PluginRow(stats: [RowStat(label: "min", value: "3.8827"), RowStat(label: "max", value: "4.0613"), RowStat(label: "avg", value: "3.9387")]),
    ]) { _, _ in }, "plugin-blocks-usd")
    func level(_ n: String, _ v: Int, _ c: String, _ w: String) -> PluginRow { PluginRow(text: n, color: c, detail: w, meter: RowMeter(value: v, max: 5)) }
    preview(PluginMenuView(rows: [
        PluginRow(color: "peach", headline: RowHeadline(value: "wysokie", unit: "najwyżej: trawy · Homey, Pylenie")),
        PluginRow(text: "Pyłki"),
        level("trawy", 4, "peach", "wysokie"), level("pokrzywa", 4, "peach", "wysokie"), level("babka", 2, "green", "niskie"),
        level("szczaw", 3, "gold", "średnie"), level("sosna", 1, "green", "bardzo niskie"),
        PluginRow(separator: true),
        PluginRow(text: "Pleśnie"),
        level("alternaria", 5, "red", "bardzo wysokie"), level("cladosporium", 5, "red", "bardzo wysokie"),
    ]) { _, _ in }, "plugin-blocks-pollen")
    // An agent's notification sits on the agents pill and tops its list, not in the bell (#50).
    var waits = older
    waits.id = "plugin:agents:agent-1"
    waits.title = "Orchestrator waits for you"
    waits.body = "approve AskUserQuestion"
    let agents = PluginPill(plugin: "agents", item: PluginItem(id: "agents", text: "1", icon: "sparkles", color: "peach"))
    preview(PluginPillView(pill: agents, small: false, notes: [waits]) { _, _ in }.padding(6), "plugin-pill-count")
    preview(PluginMenuView(rows: [PluginRow(id: "w1", text: "Orchestrator", tag: "waits", color: "peach", detail: "gzyms")],
                           notes: [waits]) { _, _ in }, "plugin-menu-notes")
}

/// The kindaVim pill: a letter per mode, the warning in its place when the mode cannot be read or the plugin stopped.
private let modePills: [(text: String, color: String, failure: PluginFailure?)] = [
    (":i.square.fill:", "overlay", nil), (":n.square.fill:", "mauve", nil), (":v.square.fill:", "pink", nil), (":c.square.fill:", "red", nil),
    (":w.square.fill:", "sky", nil), (":n.square.fill:", "mauve", PluginFailure(message: "Cannot read the kindaVim mode. Restart kindaVim.", since: fixedNow)),
]

private func modePill(_ m: (text: String, color: String, failure: PluginFailure?)) -> PluginPill {
    PluginPill(plugin: "kindavim", item: PluginItem(id: "mode", text: m.text, color: m.color), failure: m.failure)
}

/// Greg: the bar must not jump. One size in every state, so nothing next to it moves.
@MainActor @Test(arguments: [true, false]) func aPillThatIsOneSymbolKeepsItsSize(small: Bool) {
    let sizes = modePills.map { width(PluginPillView(pill: modePill($0), small: small) { _, _ in }) }
    #expect(Set(sizes.map { "\($0)" }).count == 1, "\(sizes)")
}

/// A mode change draws the pill again, not the workspaces next to it.
@MainActor @Test func aModeChangeLeavesTheWorkspacesAlone() async throws {
    @MainActor final class Count { var n = 0 }
    let icons = Count()
    func bar(_ m: Int) -> some View {
        BarView(workspaces: singleDesktop(styles: GzymsConfig.defaults.workspaces, apps: ["com.apple.finder"]), small: false, notch: nil, stale: false, now: fixedNow,
                cpu: nil, memory: nil, net: nil, battery: nil, audio: nil, icon: { _ in icons.n += 1; return nil }, pluginPills: [modePill(modePills[m])])
            .themed(.mochaNeon).environment(\.barLayout, barLayout(left: [], right: [], plugins: ["kindavim"]))
    }
    let host = NSHostingView(rootView: bar(0))
    host.frame = NSRect(x: 0, y: 0, width: 1600, height: 36)
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(200))
    let first = icons.n
    #expect(first > 0)
    for m in 1..<modePills.count {
        host.rootView = bar(m)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(icons.n == first)
}

@MainActor @Test func kindaVimPillLooks() {
    for theme in [Theme.mochaNeon, Theme.named("catppuccin_latte")!] {
        preview(VStack(alignment: .leading, spacing: 6) {
            ForEach([false, true], id: \.self) { small in
                HStack(spacing: 6) {
                    ForEach(modePills.indices, id: \.self) { i in PluginPillView(pill: modePill(modePills[i]), small: small) { _, _ in } }
                }
            }
        }.padding(8).environment(\.theme, theme), "kindavim-pills-\(theme.name)")
    }
}

@MainActor @Test func bellWidthIsFixedForOneAndNineteen() {
    func width(_ n: Int) -> CGFloat {
        let notes = (0..<n).map { GzymsNotification(id: "\($0)", app: nil, level: .info, title: "t", subtitle: nil, body: nil,
                                                    link: nil, altLink: nil, sound: nil, at: fixedNow) }
        return NSHostingView(rootView: BellView(notes: notes, small: false)).fittingSize.width
    }
    #expect(width(1) == width(19))
}

/// 35 notifications ran off the screen and took Clear all with them (Greg, 2026-11-02): a popup stops at its cap and scrolls.
@MainActor @Test func popupStopsAtItsMaxHeight() {
    func size(_ n: Int) -> NSSize {
        let notes = (0..<n).map { GzymsNotification(id: "\($0)", app: nil, level: .info, title: "t", subtitle: nil, body: nil,
                                                    link: nil, altLink: nil, sound: nil, at: fixedNow) }
        return NSHostingView(rootView: InboxList(notes: notes).environment(\.popupMaxHeight, 300)).fittingSize
    }
    #expect(size(50).height > 300 && size(50).height <= 300 + 60)  // the list's cap plus the header and padding
    #expect(size(50).width == 320)
    #expect(size(2).height < size(3).height)  // a short list keeps its own height
    #expect(size(3).height < 300)
}

@MainActor @Test func batteryWidthIsFixedWithoutWarning() {
    let a = BatterySample(percent: 5, plugged: false, charging: false, adapterW: nil, systemW: nil, batteryW: -5)
    let b = BatterySample(percent: 100, plugged: true, charging: true, adapterW: 96, systemW: 20, batteryW: 30)
    #expect(width(BatteryView(battery: a, warning: nil, small: false)) == width(BatteryView(battery: b, warning: nil, small: false)))
}

@MainActor @Test func networkWidthIsFixed() {
    let quiet = NetSample(down: 0, up: 0, kind: .wifi, ip: nil, tailscale: nil, proxy: nil)
    let busy = NetSample(down: 98_700_000, up: 1_234_000, kind: .ethernet, ip: nil, tailscale: nil, proxy: "127.0.0.1:9090")
    for small in [false, true] {
        #expect(width(NetworkView(net: quiet, small: small)) == width(NetworkView(net: busy, small: small)))
        #expect(width(NetworkView(net: quiet, small: small)) == width(NetworkView(net: nil, small: small)))
    }
}

@Test func viewsHaveNoColourOfTheirOwn() throws {
    // Colours live in Theme (GzymsCore), so a new theme recolours everything.
    let ui = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/GzymsUI").standardized
    for file in try FileManager.default.contentsOfDirectory(at: ui, includingPropertiesForKeys: nil) {
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.firstMatch(of: /"#[0-9A-Fa-f]{6}"|Color\.(gray|red|green|blue|white|black)\b|NSColor\./) == nil, "\(file.lastPathComponent)")
    }
}

@MainActor func width(_ view: some View) -> NSSize { NSHostingView(rootView: view).fittingSize }

@MainActor @Test func cpuWidthIsFixed() {
    #expect(width(CPUView(percent: 3, series: [], small: false)) == width(CPUView(percent: 100, series: [], small: false)))
    #expect(width(CPUView(percent: 3, series: [], small: false)) == width(CPUView(percent: nil, series: [], small: false)))
    #expect(width(CPUView(percent: 3, series: [], small: true)) == width(CPUView(percent: 100, series: [], small: true)))
}

@MainActor @Test func memoryWidthIsFixed() {
    let low = MemorySample(used: 1 << 30, total: 36 << 30, swap: 0), full = MemorySample(used: 36 << 30, total: 36 << 30, swap: 0)
    for small in [false, true] {
        #expect(width(MemoryView(memory: low, small: small)) == width(MemoryView(memory: full, small: small)))
        #expect(width(MemoryView(memory: low, small: small)) == width(MemoryView(memory: nil, small: small)))
    }
}

@MainActor @Test func clockWidthIsFixed() {
    let cal = Calendar.current
    let morning = cal.date(bySettingHour: 9, minute: 5, second: 0, of: fixedNow)!
    let night = cal.date(bySettingHour: 23, minute: 59, second: 0, of: fixedNow)!
    #expect(width(ClockView(now: morning, small: false)) == width(ClockView(now: night, small: false)))
}

@MainActor @Test func contentStaysOutOfTheNotch() {
    // The left stack starts after the bar's horizontal padding, so its width must leave that out too.
    #expect(BarLayout.leftWidth(total: 900, notch: NotchGap(minX: 330, maxX: 570)) == 330 - BarLayout.notchMargin - BarLayout.horizontalPadding)
    #expect(BarLayout.leftWidth(total: 900, notch: nil) == nil)
    #expect(BarLayout.rightWidth(total: 900, notch: NotchGap(minX: 330, maxX: 570)) == 330 - BarLayout.notchMargin - BarLayout.horizontalPadding)
    #expect(BarLayout.rightWidth(total: 900, notch: nil) == nil)
}

@MainActor @Test func notchGapFromAuxiliaryAreaWidths() {
    // Widths only, so it holds wherever the screen sits in global coordinates.
    #expect(NotchGap(screenWidth: 1512, leftAreaWidth: 650, rightAreaWidth: 650) == NotchGap(minX: 650, maxX: 862))
}

@MainActor @Test func settingsPreviews() {
    var config = GzymsConfig.defaults
    config.appRules["com.tinyspeck.slackmacgap"] = AppRule(sound: false, level: .critical)
    let apps = [SeenApp(id: "com.tinyspeck.slackmacgap", name: "Slack", icon: nil, mac: NCAppSettings(center: false, sound: true, shortcutOff: true)),
                SeenApp(id: "com.readdle.SparkDesktop", name: "Spark", icon: nil),
                SeenApp(id: "com.apple.MobileSMS", name: "Messages", icon: nil, mac: NCAppSettings())]
    let actions = SettingsActions { _, _, _ in }
    let focus = [FocusMode(id: FocusFollow.dndMode, name: "Do Not Disturb"), FocusMode(id: "com.apple.focus.work", name: "Work")]
    for tab in SettingsTab.allCases {
        preview(SettingsView(tab: .constant(tab), config: config, problems: [], broken: false, apps: apps,
                             devices: ["MacBook Pro Speakers", "Shure MV7"], workspaceNames: [1: "chat", 2: "term"], workspacesFound: true, focusModes: focus, actions: actions).frame(width: 1000, height: 900),
                "settings-\(tab.rawValue)")
    }
    var dupes = actions
    dupes.duplicates = {
        DuplicatesState(groups: [DuplicateGroup(apps: ["com.apple.iCal", "com.readdle.SparkDesktop"], count: 7, last: fixedNow - 300),
                                 DuplicateGroup(apps: ["com.apple.MobileSMS", "com.readdle.SparkDesktop", "com.tinyspeck.slackmacgap"], count: 1, last: fixedNow - 86_400)])
    }
    preview(SettingsView(tab: .constant(.debug), config: config, problems: [], broken: false, apps: apps, devices: [],
                         actions: dupes).frame(width: 1000, height: 900), "settings-debug-duplicates")
    var dev = actions
    dev.loginItem = { nil }
    preview(SettingsView(tab: .constant(.general), config: config, problems: [], broken: false, apps: [], devices: [],
                         actions: dev).frame(width: 1000, height: 300), "settings-general-dev")
    var denied = actions
    denied.loginItem = { .requiresApproval }
    preview(SettingsView(tab: .constant(.general), config: config, problems: [], broken: false, apps: [], devices: [],
                         actions: denied).frame(width: 1000, height: 300), "settings-general-denied")
    var updating = actions
    updating.canCheckForUpdates = true
    preview(SettingsView(tab: .constant(.about), config: config, problems: [], broken: false, apps: apps,
                         devices: [], live: false, actions: updating).frame(width: 1000, height: 900), "settings-about-updates")
    // Homebrew: Sparkle off with the note, then turned on by the user with the warning.
    updating.homebrew = true
    preview(SettingsView(tab: .constant(.about), config: config, problems: [], broken: false, apps: apps,
                         devices: [], live: false, actions: updating).frame(width: 1000, height: 900), "settings-about-homebrew")
    var chosen = config
    chosen.updatesAutomatic = true
    preview(SettingsView(tab: .constant(.about), config: chosen, problems: [], broken: false, apps: apps,
                         devices: [], live: false, actions: updating).frame(width: 1000, height: 900), "settings-about-homebrew-on")
    // Homebrew found a newer version: how to get it, with Copy and the release.
    updating.newVersion = { "0.0.3" }
    preview(SettingsView(tab: .constant(.about), config: config, problems: [], broken: false, apps: apps,
                         devices: [], live: false, actions: updating).frame(width: 1000, height: 900), "settings-about-new-version")
    preview(SettingsView(tab: .constant(.notifications), config: config, problems: [], broken: false, apps: apps,
                         devices: [], focusModes: focus, actions: actions).frame(width: 1800, height: 700), "settings-notifications-wide")
    // Pushover with one key in the Keychain: its state and Change, Remove, never the value.
    var pushover = config
    pushover.phone.format = .pushover
    pushover.phone.pushoverUser = "u-secret"
    pushover.phone.saved = [.pushover_user]
    preview(SettingsView(tab: .constant(.notifications), config: pushover, problems: [], broken: false, apps: apps,
                         devices: [], focusModes: focus, actions: actions).frame(width: 1000, height: 900), "settings-notifications-pushover")
    preview(SettingsView(tab: .constant(.apps), config: config, problems: [], broken: false, apps: apps,
                         devices: [], actions: actions).frame(width: 1800, height: 700), "settings-apps-wide")
    // The app open on the side: preset, More folded, its macOS page with what to change ringed.
    preview(SettingsView(tab: .constant(.apps), config: config, problems: [], broken: false, apps: apps, devices: [], live: false,
                         openApp: "com.tinyspeck.slackmacgap", actions: actions).frame(width: 1200, height: 900), "settings-apps-drawer")
    preview(SettingsView(tab: .constant(.general), config: config, problems: ["config.toml could not be read: line 3"], broken: true,
                         apps: [], devices: [], actions: actions).frame(width: 1000, height: 400), "settings-broken")
    let pr = PluginStatus(folder: "pr-watch", name: "PR watch", description: "Your PRs on the bar", enabled: true, running: true, options: [
        PluginOption(key: "repos", title: "Repos", kind: .list, defaultValue: .strings(["acme/web"])),
        PluginOption(key: "sound", title: "Sound on events", kind: .toggle, defaultValue: .bool(true)),
        PluginOption(key: "who", title: "Whose PRs", kind: .choice, defaultValue: .string("mine"), choices: ["mine", "team"]),
    ])
    // The Plugins list: a running one, an edited catalog one, one that fails, one off. Nothing else on it.
    let changed = PluginStatus(folder: "gh-prs", name: "GitHub PRs", description: "Your pull requests through the gh CLI. One glyph per state with the number of PRs in it.",
                               enabled: true, running: true, options: [PluginOption(key: "repos", title: "Repos", kind: .list)], catalogNewer: true, icon: "arrow.triangle.branch")
    let broken = PluginStatus(folder: "log-watcher", name: "Log watcher", description: "Watches log files. A line that matches a rule becomes a notification.",
                              enabled: true, running: false, problem: "plugin.sh keeps exiting: gh: command not found", icon: "doc.text.magnifyingglass")
    let off = PluginStatus(folder: "agents", name: "Agents", description: "The coding agents tuios sees.", enabled: false, running: false)
    let all = [off, changed, broken, pr]
    preview(SettingsView(tab: .constant(.plugins), config: config, problems: [], broken: false, apps: [], devices: [],
                         plugins: all, actions: actions).frame(width: 1400, height: 500), "settings-plugins-list")
    preview(SettingsView(tab: .constant(.plugins), config: config, problems: [], broken: false, apps: [], devices: [],
                         plugins: all, openPlugin: "pr-watch", actions: actions).frame(width: 1400, height: 500), "settings-plugin-options")
    preview(SettingsView(tab: .constant(.plugins), config: config, problems: [], broken: false, apps: [], devices: [],
                         plugins: all, openPlugin: "log-watcher", actions: actions).frame(width: 1400, height: 500), "settings-plugins-error")
    preview(SettingsView(tab: .constant(.plugins), config: config, problems: [], broken: false, apps: [], devices: [],
                         plugins: all, openPlugin: "gh-prs", actions: actions).frame(width: 1400, height: 500), "settings-plugins-changed")
    preview(SettingsView(tab: .constant(.modules), config: config, problems: [], broken: false, apps: [], devices: [],
                         plugins: [pr], actions: actions).frame(width: 1400, height: 900), "settings-built-in")
    // Agents: one row per source with its live state, the open one's options on the side.
    let featuresOff = "Agent features are off. Set agents.enabled = true in the config to use this command."
    let fine: [AgentSource: AgentSourceStatus] = [.tuios: AgentSourceStatus(line: "3 agents"),
                                                  .claude: AgentSourceStatus(line: "Not installed", notInstalled: true, plugin: ClaudePluginLook(state: .missing))]
    preview(SettingsView(tab: .constant(.agents), config: config, problems: [], broken: false, apps: [], devices: [],
                         agents: fine, openPlugin: "tuios", actions: actions).frame(width: 1400, height: 400), "settings-agents-on")
    preview(SettingsView(tab: .constant(.agents), config: config, problems: [], broken: false, apps: [], devices: [],
                         agents: fine, openPlugin: "claude", actions: actions).frame(width: 1400, height: 400), "settings-agents-claude")
    // The plugin just installed: Remove, and what open sessions need. Then an install that failed, in Claude's words.
    let installed = ClaudePluginLook(state: .installed("0.1.1"), note: claudePluginReloadNote)
    preview(SettingsView(tab: .constant(.agents), config: config, problems: [], broken: false, apps: [], devices: [],
                         agents: [.tuios: AgentSourceStatus(line: "3 agents"), .claude: AgentSourceStatus(line: "1 agent", plugin: installed)],
                         openPlugin: "claude", actions: actions).frame(width: 1400, height: 400), "settings-agents-claude-installed")
    let failedRun = ClaudePluginLook(state: .missing, problem: "✘ Failed to add marketplace: git clone failed")
    preview(SettingsView(tab: .constant(.agents), config: config, problems: [], broken: false, apps: [], devices: [],
                         agents: [.tuios: AgentSourceStatus(line: "3 agents"),
                                  .claude: AgentSourceStatus(line: "Not installed", notInstalled: true, plugin: failedRun)],
                         openPlugin: "claude", actions: actions).frame(width: 1400, height: 400), "settings-agents-claude-failed")
    preview(SettingsView(tab: .constant(.agents), config: config, problems: [], broken: false, apps: [], devices: [],
                         agents: [.tuios: AgentSourceStatus(line: "Agent features are off", problem: featuresOff), .claude: AgentSourceStatus(line: "1 agent")],
                         openPlugin: "tuios", actions: actions).frame(width: 1400, height: 400), "settings-agents-error")
    var allOff = config
    allOff.agentsTuios = false
    allOff.agentsClaude = false
    preview(SettingsView(tab: .constant(.agents), config: allOff, problems: [], broken: false, apps: [], devices: [],
                         agents: [.tuios: AgentSourceStatus(line: "Off"), .claude: AgentSourceStatus(line: "Off")], actions: actions)
        .frame(width: 1400, height: 300), "settings-agents-off")
}

/// The agents popup: what waits on top with its question, idle dimmed, a failing source's rows under its message.
@MainActor @Test func agentsPopupPreview() {
    func a(_ s: AgentSource, _ name: String, _ state: AgentState, _ place: String, _ message: String = "") -> Agent {
        Agent(source: s, id: name, name: name, place: place, state: state, message: message)
    }
    let item = agentsItem([
        .claude: AgentSourceLook(agents: [a(.claude, "gzyms-site", .waits, "gzyms-site", "Claude needs your permission"), a(.claude, "notes", .idle, "notes")]),
        .tuios: AgentSourceLook(agents: [a(.tuios, "Fix login", .done, "web"), a(.tuios, "Orchestrator", .working, "gzyms")],
                                problem: "Agent features are off. Set agents.enabled = true in the config to use this command.", since: fixedNow),
    ]).item
    preview(PluginMenuView(rows: item.menu ?? []) { _, _ in }, "agents-popup")
}

@Test func everyDeviceKindHasASymbol() {
    for kind in AudioDevice.Kind.allCases {
        for input in [true, false] {
            for muted in [true, false] {
                let name = deviceSymbol(kind, input: input, muted: muted)
                #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(kind) \(name)")
            }
        }
    }
}

@Test func everyDeviceKindIsInOneIconGroup() {
    let grouped = AudioDevice.Kind.groups.flatMap(\.1)
    #expect(grouped.count == Set(grouped).count)
    #expect(Set(grouped) == Set(AudioDevice.Kind.allCases))
}

/// A custom symbol macOS has wins, one it lacks falls back to the kind, muted is always the plain slash.
@Test func customDeviceSymbolOrItsKind() {
    var d = AudioDevice(id: 1, name: "Amp", transport: 0)
    d.customSymbol = "guitars.fill"
    #expect(deviceSymbol(d, input: false, muted: false) == "guitars.fill")
    #expect(deviceSymbol(d, input: false, muted: true) == "speaker.slash.fill")
    d.customSymbol = "no.such.symbol.anywhere"
    #expect(deviceSymbol(d, input: true, muted: false) == deviceSymbol(d.kind, input: true, muted: false))
}

/// Issue #16's case set up the new way: a mic icon and a tag on the built-in mic, its drawer open.
@MainActor @Test func audioDevicesPreview() {
    var config = GzymsConfig.defaults
    config.deviceIcons["MacBook Pro Microphone"] = .mic
    config.deviceTags["MacBook Pro Microphone"] = "MB"
    config.deviceSymbols["Shure MV7"] = "music.mic"
    let builtIn = UInt32(kAudioDeviceTransportTypeBuiltIn)
    let audio = AudioState(outputs: [AudioDevice(id: 1, name: "MacBook Pro Speakers", transport: builtIn)],
                           inputs: [AudioDevice(id: 2, name: "MacBook Pro Microphone", transport: builtIn), AudioDevice(id: 3, name: "Shure MV7", transport: 0)],
                           output: 1, input: 2, volume: 0.5, outputMuted: false, inputMuted: false)
    preview(SettingsView(tab: .constant(.audio), config: config, problems: [], broken: false, apps: [],
                         devices: ["MacBook Pro Speakers", "MacBook Pro Microphone", "Shure MV7"], audio: audio,
                         openDevice: "MacBook Pro Microphone", actions: SettingsActions { _, _, _ in }).frame(width: 1200, height: 1000),
            "settings-audio-device")
}

@MainActor @Test func permissionsPreviews() {
    let states = [GrantState(grant: .accessibility, granted: true), GrantState(grant: .fullDiskAccess, granted: false)]
    preview(PermissionsWizardView(states: states, open: { _ in }, later: {}), "wizard-missing-fda")
    preview(AppSetupView(app: SeenApp(id: "com.x", name: "Messages", icon: nil, mac: NCAppSettings(desktop: false, sound: true)),
                         step: 2, total: 4, skip: {}, stop: {}), "app-setup")
    preview(BarView(workspaces: [], small: false, notch: nil, stale: false, now: fixedNow, icon: { _ in nil }, grantWarning: true),
            "bar-grant-revoked", width: 900)
}

@MainActor @Test func armageddonFlashesTwiceASecondOrPulsesCalm() {
    // On and off every 0.25 s: two flashes a second, under the three a second photosensitivity limit.
    #expect([0.0, 0.25, 0.5, 0.75, 1.0].map { ArmageddonView.red(at: $0, calm: false) } == [1, 0, 1, 0, 1])
    #expect((0...20).map { ArmageddonView.red(at: Double($0) / 10, calm: true) }.allSatisfy { (0.5...1).contains($0) })
    let n = GzymsNotification(id: "a", app: nil, level: .armageddon, title: "Prod is down", subtitle: "api-eu: 502 for 3 min",
                              body: "error rate 64%", link: nil, altLink: nil, sound: nil, at: fixedNow)
    preview(ArmageddonView(n: n, icon: nil, calm: false, at: Date(timeIntervalSinceReferenceDate: 0)).frame(width: 1200, height: 760)
        .environment(\.theme, Theme.all[0]), "armageddon")
}

@MainActor @Test func gzymsMessageLooksLikeTheTheme() {
    preview(GzymsMessageView(title: "Gzyms was not tested on macOS 28", lines: ["Some parts may not work right.", "If something breaks, a report helps fix it."],
                             actions: [.init("Turn on debug mode") {}, .init("Report a problem") {}], close: {})
        .themed(.mochaNeon), "gzyms-message")
    // Lines are inline markdown: code in backticks and a link.
    preview(GzymsMessageView(title: "What's new in Gzyms 0.0.2", lines: ["`gzyms skill` teaches coding agents.", "Learn the keys at [gzyms.dev/try](https://gzyms.dev/try/)."],
                             actions: [.init("Learn the keys") {}], close: {})
        .themed(.mochaNeon), "gzyms-whats-new")
}

/// "Flag this moment: …" stays under every match, also when the matches fill the list, so Enter takes the match.
@MainActor @Test func paletteLastRowsGoUnderTheMatches() {
    let s = PaletteState()
    s.items = (0..<20).map { PaletteItem(id: "\($0)", title: "Sound \($0)", kind: "Settings") {} }
    s.last = { [PaletteItem(id: "mark", title: "Flag this moment: \($0)", kind: "Action") {}] }
    s.query = "sound"
    #expect(s.shown.count == PaletteState.limit)
    #expect(s.shown.first?.id != "mark" && s.shown.last?.id == "mark")
}

@MainActor @Test func paletteShowsTheRowsThatFit() {
    let s = PaletteState()
    s.items = SettingsTab.allCases.map { PaletteItem(id: $0.rawValue, title: $0.title, kind: "Settings", words: $0.keywords) {} }
        + [PaletteItem(id: "dnd", title: "Do Not Disturb on", kind: "Action", words: "dnd") {}]
    s.query = "so"
    #expect(s.shown.first?.title == "Sounds")
    s.move(1)
    preview(PaletteView(state: s) { _ in }.themed(.mochaNeon), "palette")
    for q in ["agents", "tuios", "claude"] {
        s.query = q
        #expect(s.shown.first?.title == "Agents", "\(q)")
    }
    s.query = "zzz"
    #expect(s.shown.isEmpty && s.current == nil)
    preview(PaletteView(state: s) { _ in }.themed(.mochaNeon), "palette-empty")
}

/// A notification found in the palette: ⌘Y copies its first code, ⌘⇧O opens its first link; a row without one does nothing.
@MainActor @Test(arguments: [
    ([String](), [String](), "y", false, nil as PaletteKeyAction?),
    (["482913", "#12"], [], "y", false, .copy("482913")),
    (["482913"], [], "Y", true, nil),
    ([], ["https://example.com/a", "https://b.org"], "O", true, .link(URL(string: "https://example.com/a")!)),
    ([], ["https://example.com/a"], "o", false, nil),
    (["482913"], ["https://example.com/a"], "x", false, nil),
    ([], [], "O", true, nil),
] as [([String], [String], String, Bool, PaletteKeyAction?)])
func paletteRowKeys(codes: [String], links: [String], key: String, shift: Bool, action: PaletteKeyAction?) {
    let s = PaletteState()
    s.items = [PaletteItem(id: "note:1", title: "Sign in", kind: "Slack", codes: codes, links: links.compactMap(URL.init(string:))) {}]
    #expect(s.keyAction(key, shift: shift) == action)
    s.query = "zzz"
    #expect(s.keyAction(key, shift: shift) == nil, "no row selected")
}

@MainActor @Test func paletteNoteRowShowsItsKeys() {
    let s = PaletteState()
    let n = GzymsNotification(id: "1", app: "com.tinyspeck.slackmacgap", level: .info, title: "Your sign in code", subtitle: nil,
                              body: "482913 https://www.example.com/login", link: nil, altLink: nil, sound: nil, at: Date())
    s.items = [PaletteItem(note: n, app: "Slack", alt: {}) {}]
    preview(PaletteView(state: s) { _ in }.themed(.mochaNeon), "palette-note")
}

/// The row a notification makes carries its code and link, and names the keys for them (Greg, 2026-12-06: nobody knew).
@Test func paletteRowFromANotificationNamesItsKeys() {
    let n = GzymsNotification(id: "1", app: nil, level: .info, title: "Palette test", subtitle: nil,
                              body: "code 482913 https://example.org/login", link: nil, altLink: nil, sound: nil, at: Date())
    let item = PaletteItem(note: n, app: "Notification", alt: nil) {}
    #expect(item.codes == ["482913"])
    #expect(item.links == [URL(string: "https://example.org/login")!])
    #expect(item.hints == ["⌘Y copy 482913", "⌘⇧O open example.org"])
    #expect(PaletteItem(id: "x", title: "Plain", kind: "Action") {}.hints.isEmpty)
}

@Test func hintRowsCarryTheirActions() {
    let rows = ChordHints(snoozeMinutes: nil, hold: "⌃").rows(alt: "Open in agent", waiting: 2)
    #expect(rows.map { $0.map(\.text) } == [["⌃O open", "⌃X dismiss", "⌃Z snooze"], ["⌃A Open in agent"], ["⌃N next", "⌃P prev", "2 more"]])
    #expect(rows.flatMap { $0.map(\.action) } == [.open, .dismiss, .snooze(minutes: 3), .alt, .next, .previous, nil])
    #expect(ChordHints(snoozeMinutes: nil).rows(alt: nil).count == 1)  // no second action: no alt line
    #expect(ChordHints(snoozeMinutes: nil, note: "No second action").rows(alt: "x") == [[HintItem("No second action")]])
}

/// The copy row: only with a code, one or several, held or not, and while a y waits.
@Test(arguments: [
    (nil as String?, nil as Int?, [String](), [[String]]()),
    (nil, nil, ["482913"], [["y copy 482913"]]),
    (nil, nil, ["482913", "#31204"], [["y copy 482913", "yy next code"]]),
    ("⌃", nil, ["482913"], [["⌃Y copy 482913"]]),
    (nil, nil, ["abcdefghijklmnopqrstuvwxyz"], [["y copy abcdefghijklmno…"]]),
    (nil, 1, ["482913", "#31204", "3f404ca"], [["copy 2/3: #31204 · y for next"]]),
    (nil, 0, ["482913"], [["copy 1/1: 482913"]]),
] as [(String?, Int?, [String], [[String]])])
func hintRowsOfferTheCode(hold: String?, pending: Int?, codes: [String], extra: [[String]]) {
    let rows = ChordHints(snoozeMinutes: nil, copyIndex: pending, hold: hold).rows(alt: nil, codes: codes).map { $0.map(\.text) }
    if pending != nil { #expect(rows == extra) } else { #expect(Array(rows.dropFirst()) == extra) }
}

/// The link row: only with a link, one or several, held or not, and while a ⇧O waits. The host only, never the path.
@Test(arguments: [
    (nil as String?, nil as Int?, [String](), [[String]]()),
    (nil, nil, ["https://www.example.com/a?token=x"], [["O open example.com"]]),
    (nil, nil, ["https://a.com/1", "https://b.org/2"], [["O open a.com", "OO next link"]]),
    ("⌃", nil, ["https://a.com/1"], [["⌃⇧O open a.com"]]),
    (nil, 1, ["https://a.com/1", "https://b.org/2"], [["open 2/2: b.org · O for next"]]),
    (nil, 0, ["https://a.com/1"], [["open 1/1: a.com"]]),
] as [(String?, Int?, [String], [[String]])])
func hintRowsOfferTheLink(hold: String?, pending: Int?, links: [String], extra: [[String]]) {
    let urls = links.compactMap(URL.init(string:))
    let all = ChordHints(snoozeMinutes: nil, linkIndex: pending, hold: hold).rows(alt: nil, links: urls)
    let rows = all.map { $0.map(\.text) }
    if pending != nil { #expect(rows == extra) } else { #expect(Array(rows.dropFirst()) == extra) }
    if pending == nil, !urls.isEmpty { #expect(all.last?.first?.action == .link(0)) }
}

@Test func countSourceSaysWhoseNumberItIs() {
    #expect(CountSource(app: true, gzyms: false) == .app)
    #expect(CountSource(app: false, gzyms: true) == .gzyms)
    #expect(CountSource(app: true, gzyms: true) == .both)
    #expect(CountSource(app: false, gzyms: false) == nil)
    #expect(Set([CountSource.app, .gzyms, .both].map(\.fill)).count == 3)
    #expect(CountSource.text(app: "5", gzyms: 1) == "6")
    #expect(CountSource.text(app: "5", gzyms: 0) == "5")
    #expect(CountSource.text(app: "8", gzyms: 3) == "11")
    #expect(CountSource.text(app: "9223372036854775807", gzyms: 1) == "99+")
    #expect(CountSource.text(app: nil, gzyms: 12) == "12")  // the real number, as the app's
    #expect(CountSource.text(app: "98", gzyms: 5) == "99+")
    #expect(CountSource.text(app: "•", gzyms: 2) == "2")
    #expect(CountSource.text(app: "•", gzyms: 0) == "•")
    #expect(CountSource.text(app: "1K", gzyms: 2) == "1K")
}
