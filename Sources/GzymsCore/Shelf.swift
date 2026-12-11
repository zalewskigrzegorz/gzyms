import Foundation

/// Files parked on the bar: where they lie, oldest first. Nothing is copied in. Dragging one out lets the place it
/// lands on copy or move the original, like Finder does.
public struct Shelf: Equatable, Sendable {
    public var paths: [String]
    public init(paths: [String] = []) { self.paths = paths }

    /// New files go to the end; one already on the shelf moves there instead of showing twice.
    public mutating func add(_ new: [String]) {
        var seen = Set<String>()
        let fresh = new.filter { seen.insert($0).inserted }
        paths.removeAll(where: seen.contains)
        paths += fresh
    }

    public mutating func remove(_ gone: [String]) { paths.removeAll(where: Set(gone).contains) }

    /// What leaves the shelf after a drag out: all of it for a copy, only what left its place for a move. A move that
    /// Finder stopped or failed leaves the file where it was, so it stays.
    public static func takenOff(_ paths: [String], move: Bool, exists: (String) -> Bool) -> [String] {
        move ? paths.filter { !exists($0) } : paths
    }

    /// Drops what is no longer where it was: moved or deleted outside the shelf.
    public mutating func prune(exists: (String) -> Bool) { paths = paths.filter(exists) }
}

/// `gzyms shelf …`, read. Paths come out absolute, from the folder the command ran in.
public enum ShelfRequest: Equatable, Sendable {
    case add([String]), list, clear
    /// The line for stderr.
    case problem(String)

    public init(_ args: [String], cwd: String, exists: (String) -> Bool) {
        switch (args.first, args.count) {
        case ("list", 1): self = .list
        case ("clear", 1): self = .clear
        case ("add", 2...):
            let base = URL(fileURLWithPath: cwd, isDirectory: true)
            let paths = args.dropFirst().map { URL(fileURLWithPath: $0, relativeTo: base).standardizedFileURL.path }
            // One missing file adds none: a half-done hand-over reads as done.
            if let missing = paths.first(where: { !exists($0) }) { self = .problem("no file at \(missing)") } else { self = .add(paths) }
        default: self = .problem("usage: gzyms shelf add <path…> | list | clear")
        }
    }
}
