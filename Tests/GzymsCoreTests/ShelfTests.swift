import GzymsCore
import Testing

@Test func shelfKeepsOneOfEachFileNewestLast() {
    var s = Shelf(paths: ["/a", "/b"])
    s.add(["/c", "/a", "/c"])
    #expect(s.paths == ["/b", "/c", "/a"])
    s.remove(["/b", "/x"])
    #expect(s.paths == ["/c", "/a"])
    s.prune { $0 != "/c" }
    #expect(s.paths == ["/a"])
}

@Test func aMoveThatDidNotHappenKeepsTheFileOnTheShelf() {
    let still: Set = ["/a"]
    #expect(Shelf.takenOff(["/a", "/b"], move: true, exists: still.contains) == ["/b"])
    #expect(Shelf.takenOff(["/a", "/b"], move: false, exists: still.contains) == ["/a", "/b"])
}

@Test func shelfCommandReadsAddListClear() {
    let here: Set = ["/work/a.pdf", "/tmp/b.png", "/work/dir"]
    let read = { ShelfRequest($0, cwd: "/work", exists: here.contains) }
    #expect(read(["add", "a.pdf", "/tmp/b.png", "./dir/"]) == .add(["/work/a.pdf", "/tmp/b.png", "/work/dir"]))
    #expect(read(["add", "../work/a.pdf"]) == .add(["/work/a.pdf"]))
    #expect(read(["add", "a.pdf", "nope.txt"]) == .problem("no file at /work/nope.txt"))
    #expect(read(["list"]) == .list)
    #expect(read(["clear"]) == .clear)
    for bad in [[], ["add"], ["list", "x"], ["clear", "x"], ["put", "a.pdf"]] {
        #expect(read(bad) == .problem("usage: gzyms shelf add <path…> | list | clear"), "\(bad)")
    }
}
