import AppKit
import GzymsCore

let shelfName = Notification.Name("dev.gzyms.shelf")

/// `gzyms shelf add <path…> | list | clear`: hand files over on the bar's shelf, by reference like a Finder drop.
/// Listing reads the file the bar writes after every change, so it works with the bar off.
@MainActor
enum ShelfCommand {
    static var file: URL { VitalsWriter.url.deletingLastPathComponent().appendingPathComponent("shelf.json") }

    static func run(_ args: [String]) -> Never {
        let fm = FileManager.default
        switch ShelfRequest(args, cwd: fm.currentDirectoryPath, exists: { fm.fileExists(atPath: $0) }) {
        case .problem(let p): fail(p)
        case .list:
            let paths = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            for p in paths where fm.fileExists(atPath: p) { print(p) }
        case .clear: send("clear")
        case .add(let paths):
            // A hidden shelf would take the files and show nothing.
            if loadConfig(toml: try? String(contentsOf: ThemeCommand.configFile, encoding: .utf8)).config.hiddenWidgets.contains(.shelf) {
                fail("the shelf is off. gzyms unset widgets.shelf turns it on")
            }
            send(String(decoding: (try? JSONEncoder().encode(paths)) ?? Data(), as: UTF8.self))
            paths.forEach { print($0) }
        }
        exit(0)
    }

    private static func send(_ message: String) {
        guard DNDCommand.barRunning() else { fail("Gzyms is not running") }
        DistributedNotificationCenter.default().postNotificationName(shelfName, object: message, userInfo: nil, deliverImmediately: true)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("gzyms shelf: \(message)\n".utf8))
        exit(1)
    }
}
