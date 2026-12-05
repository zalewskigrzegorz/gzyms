/// Turns the once-a-second "is the screen watched" reads into "quiet now". macOS says yes also for the 1 s a screenshot
/// takes (ScreenCaptureKit), so a yes counts only after `needed` in a row; a no ends it at once. A real share lasts 10 s or more.
public struct SharingGate {
    public let needed: Int
    private var streak = 0
    public private(set) var on = false

    public init(needed: Int = 3) { self.needed = needed }

    /// One read a second. nil (macOS no longer answers) counts as no.
    @discardableResult
    public mutating func read(_ watched: Bool?) -> Bool {
        if watched == true {
            streak += 1
            if streak >= needed { on = true }
        } else {
            streak = 0
            on = false
        }
        return on
    }
}
