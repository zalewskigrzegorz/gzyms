import Testing
@testable import GzymsCore

/// Reads once a second: "1" watched, "0" not (or macOS gave no answer).
@Test(arguments: [
    ("0000", false), ("1000", false), ("1100", false), ("1101", false), ("1011", false),
    ("111", true), ("1111", true), ("0001110", false), ("0001111", true), ("11011011", false),
]) func sharingNeedsThreeReadsInARow(reads: String, quietAtEnd: Bool) {
    var gate = SharingGate()
    for c in reads { gate.read(c == "1") }
    #expect(gate.on == quietAtEnd)
}

@Test func sharingEndsAtOnce() {
    var gate = SharingGate()
    for _ in 0..<5 { gate.read(true) }
    #expect(gate.on)
    gate.read(false)
    #expect(!gate.on)
    // A blip after that starts a new count.
    gate.read(true); gate.read(true)
    #expect(!gate.on)
    gate.read(true)
    #expect(gate.on)
}

@Test func sharingNilCountsAsNo() {
    var gate = SharingGate()
    gate.read(true); gate.read(true); gate.read(nil)
    gate.read(true)
    #expect(!gate.on)
}
