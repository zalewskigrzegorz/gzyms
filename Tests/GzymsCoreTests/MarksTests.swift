import Foundation
import Testing
@testable import GzymsCore

@Test(arguments: [
    (10, "line 1\nline 2\nline 3\n", "line 3\n"),                    // cut inside line 2: its tail is dropped
    (14, "line 1\nline 2\nline 3\n", "line 2\nline 3\n"),           // cut exactly at the start of line 2: kept
    (100, "line 1\nline 2\nline 3\n", "line 1\nline 2\nline 3\n"), // short file: all of it
    (3, "line 1\nline 2\n", ""),                                    // no whole line fits
])
func tailDropsTheLineTheCutBroke(maxBytes: Int, content: String, expected: String) throws {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("marks-tail-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: f) }
    try content.write(to: f, atomically: true, encoding: .utf8)
    #expect(Marks.tail(of: f, maxBytes: maxBytes) == expected)
}

@Test func tailOfAMissingLogIsEmpty() {
    #expect(Marks.tail(of: URL(filePath: "/nonexistent/gzyms.log")) == "")
}

@Test func markKeepsTheLinesAroundIt() {
    let opened = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15T08:00:00Z
    let log = """
        2027-01-15T07:54:59Z too old
        2027-01-15T07:55:00Z banners: first in
        a line without a time
        2027-01-15T08:00:30Z island: typed while open
        2027-01-15T08:02:00Z after save
        """
    let anomalies = #"{"detail":{},"kind":"nc_stuck","ts":"2027-01-15T07:59:00Z"}"#
    let t = Marks.text(note: "baner bez dźwięku", openedAt: opened, now: opened + 60, logs: [("gzyms.log", log), ("anomalies.jsonl", anomalies)])
    #expect(t == """
        note: baner bez dźwięku
        opened: 2027-01-15T08:00:00Z
        saved: 2027-01-15T08:01:00Z

        == gzyms.log (2 lines)
        2027-01-15T07:55:00Z banners: first in
        2027-01-15T08:00:30Z island: typed while open

        == anomalies.jsonl (1 lines)
        {"detail":{},"kind":"nc_stuck","ts":"2027-01-15T07:59:00Z"}

        """)
    #expect(Marks.fileName(opened) == "2027-01-15T08-00-00Z.txt")
    // On for everyone since 0.3.0; the old key still reads, and is not reported as unknown.
    #expect(GzymsConfig.defaults.marks)
    let off = loadConfig(toml: "[debug]\nmarks = false")
    #expect(!off.config.marks && off.problems.isEmpty)
}
