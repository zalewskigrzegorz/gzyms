import Foundation
import GzymsCore
import Testing

private func slack(title: String, subtitle: String? = nil, body: String? = nil) -> GzymsNotification {
    GzymsNotification(id: "nc-1", app: "com.tinyspeck.slackmacgap", level: .info, title: title, subtitle: subtitle, body: body,
                      link: nil, altLink: nil, sound: nil, at: Date())
}

@Test(arguments: [
    // pattern, title, subtitle, body, hidden
    ("^bot", "botka: deploy done", nil, nil, true),
    ("^bot", "BOT says hi", nil, nil, true),
    ("^bot", "Ania", nil, "bot is down", true),
    ("^bot", "Ania", nil, "the bot is down", false),
    ("bot", "Ania", nil, "the bot is down", true),
    ("bot", "Ania", "#deploys", "all good", false),
    ("deploys", "Ania", "#deploys", "all good", true),
    ("^jira$", "Jira", nil, nil, true),
    ("^jira$", "Jira bot", nil, nil, false),
    ("[bot", "[bot", nil, nil, false),  // not a regex: never matches
] as [(String, String, String?, String?, Bool)])
func hidePatternMatchesTitleSubtitleOrBody(_ pattern: String, _ title: String, _ subtitle: String?, _ body: String?, _ hidden: Bool) {
    #expect(AppRule(hide: [pattern]).hides(slack(title: title, subtitle: subtitle, body: body)) == hidden)
}

@Test func noPatternsAndTheInstantIconNeverHide() {
    #expect(!AppRule().hides(slack(title: "bot")))
    #expect(!AppRule(hide: [".*"]).hides(.pending(app: "com.tinyspeck.slackmacgap", at: Date())))
}

@Test func storeDropsAHiddenOneAndKeepsTheRest() {
    var s = NotificationStore()
    s.appRules = ["com.tinyspeck.slackmacgap": AppRule(hide: ["^bot"])]
    s.post(slack(title: "bot: build green"), now: 0)
    #expect(s.banner == nil)
    s.post(slack(title: "Ania"), now: 0)
    #expect(s.banner?.title == "Ania")
}

@Test func configReadsHideAndReportsABadPattern() {
    let load = loadConfig(toml: """
    [notifications.apps."com.tinyspeck.slackmacgap"]
    hide = ["^bot", "[oops", "deploy"]
    """)
    #expect(load.config.appRules["com.tinyspeck.slackmacgap"]?.hide == ["^bot", "deploy"])
    #expect(load.problems == [#"notifications.apps."com.tinyspeck.slackmacgap".hide: "[oops" is not a valid pattern, ignored"#])
    let notList = loadConfig(toml: "[notifications.apps.\"a.b\"]\nhide = \"^bot\"")
    #expect(notList.config.appRules["a.b"]?.hide == [])
    #expect(notList.problems.count == 1)
}

@Test func hideKeepsThePresetAndSurvivesAPresetChange() {
    let quiet = AppRule(sound: false, hide: ["^bot"])
    #expect(AppPreset(quiet) == .quiet)
    #expect(AppPreset.off.applied(to: quiet).hide == ["^bot"])
}
