import Foundation
import Testing
@testable import GzymsCore

/// The real script on a home folder of its own, started the way Gzyms starts it. A fake `pgrep` on PATH answers with
/// a `sleep` that plays kindaVim, so the test never looks at the real one.
private final class KindaVim {
    let home: URL, dir: URL, file: URL
    private let plugin = Process(), out = Pipe(), inp = Pipe()
    private var app: Process?
    private var seen = ""

    init(content: String?, running: Bool = true, folder: Bool = true) throws {
        home = FileManager.default.temporaryDirectory.appending(path: "gzyms-kv-\(UUID().uuidString)")
        dir = home.appending(path: "Library/Application Support/kindaVim")
        file = dir.appending(path: "environment.json")
        let fm = FileManager.default, bin = home.appending(path: "bin")
        try fm.createDirectory(at: folder ? dir : dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let pgrep = bin.appending(path: "pgrep")
        try "#!/bin/sh\ncat '\(home.path)/pid'\n".write(to: pgrep, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pgrep.path)
        try "".write(to: home.appending(path: "pid"), atomically: true, encoding: .utf8)
        if running { try launchApp() }
        if let content { try write(content) }

        let c = try #require(pluginCatalog.first { $0.name == "kindavim" })
        try installCatalogPlugin(in: home, c)
        plugin.executableURL = URL(filePath: "/bin/sh")
        plugin.arguments = ["-c", try pluginManifest(toml: c.manifest, folder: c.name).get().command]
        plugin.currentDirectoryURL = home.appending(path: c.name)
        plugin.environment = ["HOME": home.path, "PATH": "\(bin.path):/usr/bin:/bin"]
        plugin.standardOutput = out
        plugin.standardInput = inp
        try plugin.run()
        let fd = out.fileHandleForReading.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }

    func launchApp() throws {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sleep")
        p.arguments = ["60"]
        try p.run()
        app = p
        try "\(p.processIdentifier)\n".write(to: home.appending(path: "pid"), atomically: true, encoding: .utf8)
    }

    func quitApp() throws {
        try "".write(to: home.appending(path: "pid"), atomically: true, encoding: .utf8)
        app?.terminate()
        app?.waitUntilExit()
        app = nil
    }

    /// Over the old text in the same file, as kindaVim does it (the file keeps its birth date for months).
    func write(_ s: String) throws { try s.write(to: file, atomically: false, encoding: .utf8) }

    private func read() {
        var b = [UInt8](repeating: 0, count: 65536)
        while case let n = Darwin.read(out.fileHandleForReading.fileDescriptor, &b, b.count), n > 0 { seen += String(decoding: b[..<n], as: UTF8.self) }
    }

    /// Everything the plugin said up to now.
    var messages: [PluginMessage?] {
        read()
        return seen.split(separator: "\n").map { pluginMessage(String($0), plugin: "kindavim", now: Date()) }
    }

    /// The pill once `ok` holds; its last state when that never came.
    @discardableResult func pill(within s: Double = 5, _ ok: (PluginItem) -> Bool) -> PluginItem? {
        let end = Date().addingTimeInterval(s)
        while Date() < end {
            if case .item(let i)?? = messages.last, ok(i) { return i }
            Thread.sleep(forTimeInterval: 0.01)
        }
        if case .item(let i)?? = messages.last { return i } else { return nil }
    }

    func gone(within s: Double = 5) -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end {
            if case .removeItem("mode")?? = messages.last { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return false
    }

    /// Closes stdin, as Gzyms does when it quits. True = the plugin left by itself.
    @discardableResult func stop() -> Bool {
        try? inp.fileHandleForWriting.close()
        let end = Date().addingTimeInterval(5)
        while plugin.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        let left = !plugin.isRunning
        if !left { plugin.terminate() }
        try? quitApp()
        try? FileManager.default.removeItem(at: home)
        return left
    }
}

@Test(arguments: [
    ("insert", ":i.square.fill:", "overlay", "kindaVim: Insert mode"),
    ("normal", ":n.square.fill:", "mauve", "kindaVim: Normal mode"),
    ("visual", ":v.square.fill:", "pink", "kindaVim: Visual mode"),
    ("command", ":c.square.fill:", "red", "kindaVim: Command mode"),
    // A mode a later kindaVim may add shows its first letter.
    ("operatorPending", ":o.square.fill:", "sky", "kindaVim: OperatorPending mode"),
])
func kindaVimShowsItsMode(mode: String, text: String, color: String, tip: String) throws {
    let kv = try KindaVim(content: "{\"mode\":\"\(mode)\"}")
    defer { kv.stop() }
    let p = try #require(kv.pill { $0.text == text })
    #expect(p == PluginItem(id: "mode", text: text, icon: nil, color: color, tooltip: tip, menu: nil, error: nil, expect: nil))
}

@Test(arguments: [nil, "", "{\"mode\":\"nor", "[]", "{\"mode\":7}", "{\"other\":\"x\"}"] as [String?])
func kindaVimSaysWhenTheModeCannotBeRead(content: String?) throws {
    let kv = try KindaVim(content: content)
    defer { kv.stop() }
    #expect(kv.pill { $0.error != nil }?.error == "Cannot read the kindaVim mode. Restart kindaVim.")
    // Readable again: the letter is back and the error is gone.
    try kv.write("{\"mode\":\"normal\"}")
    #expect(kv.pill { $0.error == nil }?.text == ":n.square.fill:")
}

/// Written in place and swapped for a new file, one after the other: both come through at once, each once.
@Test func kindaVimFollowsEveryWayTheFileChanges() throws {
    let kv = try KindaVim(content: "{\"mode\":\"insert\"}")
    defer { kv.stop() }
    kv.pill { $0.text == ":i.square.fill:" }
    for (n, mode) in ["normal", "visual", "normal", "insert"].enumerated() {
        let text = "{\"mode\":\"\(mode)\"}"
        if n % 2 == 0 { try kv.write(text) } else { try text.write(to: kv.file, atomically: true, encoding: .utf8) }
        #expect(kv.pill(within: 1) { $0.text == ":\(mode.prefix(1)).square.fill:" }?.text == ":\(mode.prefix(1)).square.fill:")
    }
    #expect(kv.messages.count == 5)  // no error in between, no line twice
}

@Test func kindaVimPillLeavesWithTheAppAndComesBack() throws {
    let kv = try KindaVim(content: "{\"mode\":\"normal\"}")
    defer { kv.stop() }
    kv.pill { $0.text == ":n.square.fill:" }
    try kv.quitApp()
    #expect(kv.gone())
    try kv.launchApp()
    try kv.write("{\"mode\":\"insert\"}")
    #expect(kv.pill { $0.text == ":i.square.fill:" }?.text == ":i.square.fill:")
}

/// No kindaVim, no pill, and no complaint about its file. Also before it was ever installed.
@Test(arguments: [true, false]) func kindaVimNotRunningIsSilent(folder: Bool) throws {
    let kv = try KindaVim(content: nil, running: false, folder: folder)
    Thread.sleep(forTimeInterval: 1.2)
    #expect(kv.messages.isEmpty)
    if !folder {  // the first start of a fresh install makes the folder
        try kv.launchApp()
        try FileManager.default.createDirectory(at: kv.dir, withIntermediateDirectories: true)
        try kv.write("{\"mode\":\"insert\"}")
        #expect(kv.pill { $0.text == ":i.square.fill:" }?.text == ":i.square.fill:")
    }
    #expect(kv.stop())  // stdin closed: it leaves by itself
}
