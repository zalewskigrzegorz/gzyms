import Foundation
import Testing
@testable import GzymsCore

@Test(arguments: [
    ("Run `npm test` now", ["npm test"]),
    ("Your code is \"482913\"", ["482913"]),
    ("Kod: „AB-12” i “xyz”", ["AB-12", "xyz"]),
    ("Use ‘main’ branch", ["main"]),
    ("Type 'yes' to go", ["yes"]),
    ("don't and won't", []),
    ("it's 'ok' now", ["ok"]),
    ("Your verification code is 482913", ["482913"]),
    ("Code: 482 913", ["482913"]),
    ("Code: 482-913", ["482-913"]),
    ("PR #31204 merged", ["#31204"]),
    ("Total 1 500,00 zł, then $39.99.", ["1500,00", "39.99"]),
    ("Paid 1,234.56 USD", ["1,234.56"]),
    ("sha 3f404ca on main", ["3f404ca"]),
    ("id 123e4567-e89b-12d3-a456-426614174000", ["123e4567-e89b-12d3-a456-426614174000"]),
    ("Meeting at 14:30 on 2026-12-05 and 5.12.2026", []),
    ("3 checks, 2 failed", []),
    ("Line one \"abc\ndef\" two", []),
    ("`` empty", []),
    ("", []),
    ("\"" + String(repeating: "a", count: 65) + "\"", []),
    ("`482913` and 482913 again", ["482913"]),
    ("`run 1234` then 5678", ["run 1234", "5678"]),
    ("PR #12 sha abc1234 code 998877 and \"x\"", ["x", "#12", "998877", "abc1234"]),
    ("1111 2222x 3333 4444 5555 6666 7777", ["1111", "2222", "3333", "4444", "5555"]),
] as [(String, [String])])
func bannerCodes(_ text: String, _ codes: [String]) {
    #expect(BannerCode.codes(in: text) == codes, "\(text)")
}

/// Digits in a link belong to the link (⇧O), path and query alike; the code next to it still counts.
@Test(arguments: [
    ("Your code is 482913", ["482913"]),
    ("Code 482913, details at https://x.com/login", ["482913"]),
    ("Merged https://x.com/pull/482913", []),
    ("Sign in: https://x.com/verify?code=123456", []),
    ("PR #12 at https://github.com/a/b/pull/12.", ["#12"]),
    ("See \"https://x.com/a1b2c3d4\" or `run 1234`", ["run 1234"]),
    ("https://x.com/1234 then 5678", ["5678"]),
] as [(String, [String])])
func bannerCodesSkipLinks(_ text: String, _ codes: [String]) {
    #expect(BannerCode.codes(in: text) == codes, "\(text)")
}

@Test func bannerCodesReadTitleSubtitleAndBody() {
    let n = GzymsNotification(id: "n", app: nil, level: .info, title: "Sign in", subtitle: "`AB12CD`", body: "Code 482913",
                              link: nil, altLink: nil, sound: nil, at: Date(timeIntervalSince1970: 0))
    #expect(BannerCode.codes(n) == ["AB12CD", "482913"])
}

@Test(arguments: [
    ("see https://example.com", ["https://example.com"]),
    ("see <https://example.com/a?b=1&c=2>", ["https://example.com/a?b=1&c=2"]),
    ("Done: https://example.com/x. Next!", ["https://example.com/x"]),
    ("https://a.com/b, https://b.org/c! and https://a.com/b again", ["https://a.com/b", "https://b.org/c"]),
    ("<https://slack.com/archives/C1|the thread> ok", ["https://slack.com/archives/C1"]),
    ("(see https://en.wikipedia.org/wiki/Foo_(bar))", ["https://en.wikipedia.org/wiki/Foo_(bar)"]),
    ("HTTP://UP.COM/x \"https://q.com/\"", ["HTTP://UP.COM/x", "https://q.com/"]),
    ("example.com, mailto:a@b.c, ftp://x.y, https://", []),
    ("no link here", []),
    ("", []),
] as [(String, [String])])
func bannerLinks(_ text: String, _ links: [String]) {
    #expect(BannerLink.links(in: text).map(\.absoluteString) == links, "\(text)")
}

@Test func bannerLinksReadTitleSubtitleAndBodyUpToTheMax() {
    let n = GzymsNotification(id: "n", app: nil, level: .info, title: "PR https://github.com/a/b/pull/1", subtitle: nil,
                              body: (2...7).map { "https://x.com/\($0)" }.joined(separator: " "), link: nil, altLink: nil, sound: nil,
                              at: Date(timeIntervalSince1970: 0))
    #expect(BannerLink.links(n).map(\.absoluteString) == ["https://github.com/a/b/pull/1"] + (2...5).map { "https://x.com/\($0)" })
}
