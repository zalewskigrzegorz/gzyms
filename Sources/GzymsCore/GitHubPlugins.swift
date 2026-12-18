import Foundation

// The GitHub plugins of the catalog. Both are bash 3.2 + gh + /usr/bin/jq: one `gh api graphql` call per poll,
// one jq program that turns {state, response} into the new state and the protocol lines. Nothing goes to disk.

/// The part both share, after a script set PILL, ICON, ARGS (the gh call), PROG (jq), JQARGS and on_click.
/// A clock asks GitHub in the background; its answers, the clicks and its pid come down one pipe to the loop.
private let ghRun = #"""
GH="${GH_BIN:-$(command -v gh || { [ -x /opt/homebrew/bin/gh ] && echo /opt/homebrew/bin/gh; } || echo /usr/local/bin/gh)}"
every="${GZYMS_OPT_EVERY:-60}"; case "$every" in ''|*[!0-9]*|0) every=60;; esac
export GZYMS_OPT_EVERY=$every  # the jq program promises it as the pill's expect
problem() {  # pill text, sentence: a greyed pill that says what is missing, then wait for Gzyms to go
  echo "{\"item\":{\"id\":\"$PILL\",\"text\":\"$1\",\"icon\":\"$ICON\",\"error\":\"$2\"}}"
  exec cat >/dev/null
}
[ -x "$GH" ] || problem "install gh" "Install the GitHub CLI (brew install gh), then turn this plugin off and on."

state="${STATE0:-}"; [ -n "$state" ] || state='{}'  # a script may start from what it kept on disk
asked=-99 clockpid=""
step() {  # mode [err], stdin = GitHub's answer or null. Prints the new state's lines, keeps the state.
  local out l
  out=$("$JQ" -c --arg mode "$1" --arg err "${2:-}" --argjson st "$state" "${JQARGS[@]}" "$PROG") || return
  # The pill goes out on every poll, changed or not: Gzyms hears that the plugin is alive, and greys the pill out when it stops.
  { IFS= read -r state
    while IFS= read -r l; do
      case "$l" in ?*) echo "$l";; esac
    done; } <<< "$out"
  # CACHE: a file that keeps the state's .base between runs, so a change made while Gzyms was off still counts.
  if [ "$1" = poll ] && [ -n "${CACHE:-}" ]; then "$JQ" -c '.base // {}' <<< "$state" > "$CACHE.tmp" && mv "$CACHE.tmp" "$CACHE"; fi
}

clock() {  # R <answer> after a good call, X auth|rate|net after a bad one. USR1 = ask now. Errors double the wait, up to 15 min.
  local pause=$every res ok sp=""
  trap 'kill $sp 2>/dev/null' USR1
  trap 'kill $sp 2>/dev/null; exit 0' TERM
  while :; do
    res=$("$GH" api graphql "${ARGS[@]}" 2>/dev/null)
    # A partial answer (one repo of the list gone) still has data: use it.
    ok=$(printf '%s' "$res" | "$JQ" -c 'select(.data | type == "object")' 2>/dev/null)
    if [ -n "$ok" ]; then
      printf 'R %s\n' "$ok"; pause=$every
    else
      case "$res" in
        *[Rr]ate\ limit*|*RATE_LIMITED*) echo "X rate";;
        *"Bad credentials"*) echo "X auth";;
        *) if "$GH" auth token >/dev/null 2>&1; then echo "X net"; else echo "X auth"; fi;;
      esac
      pause=$((pause * 2 > 900 ? 900 : pause * 2))
    fi
    sleep "$pause" & sp=$!
    wait $sp
  done
}

on_event() {
  local ev id
  IFS=$'\x1f' read -r ev id <<< "$(printf '%s' "$1" | "$JQ" -r '[.event // "", .id // ""] | join("\u001f")')"
  if [ "$ev" = open ]; then  # the list opened: what was new is seen now, and a fresh look unless one ran 15 s ago
    step seen <<< null
    [ -n "$clockpid" ] && [ $((SECONDS - asked)) -ge 15 ] && kill -USR1 "$clockpid" 2>/dev/null && asked=$SECONDS
    return
  fi
  on_click "$ev" "$id"
}

open_url() { case "$1" in https://*) open "$1";; esac; }

# One stream of three: P = the clock's pid, R/X = GitHub, E = an event from Gzyms. Stdin ends: the clock goes too.
{
  echo S
  clock & c=$!
  echo "P $c"
  while IFS= read -r e; do printf 'E %s\n' "$e"; done
  kill $c 2>/dev/null
} | while IFS= read -r msg; do
  case "$msg" in
    S) step render <<< null;;
    "P "*) clockpid=${msg#P };;
    "R "*) step poll <<< "${msg#R }";;
    "X auth") step error "gh is logged out. Run gh auth login in a terminal. This pill updates by itself after that." <<< null;;
    "X rate") step error "GitHub's rate limit is reached. Asking less often for a while." <<< null;;
    "X net") step error "GitHub did not answer. Check the network. Trying again." <<< null;;
    "E "*) on_event "${msg#E }";;
  esac
done

"""#

/// What every pill item of both plugins carries: how long until the plugin speaks again, and its error if it has one.
/// jq text for the PROG heredocs, where `$st` is the state.
private let ghStat = "def stat($st): ([$ENV.GZYMS_OPT_EVERY // \"\" | tonumber?][0]) as $e | (if $e then {expect: $e} else {} end) + (if $st.err then {error: $st.err} else {} end);"

/// The checks of one commit, as both queries ask for them. The newest ones: a re-run adds contexts at the end, and a big repo
/// has 100+ (the old first 30 never saw a required gate at #88). shortcut: more than 100 drops the oldest, page if that bites.
private let checksQuery = "contexts(last:100){nodes{__typename ... on CheckRun{name status conclusion detailsUrl} ... on StatusContext{context state targetUrl}}}"

/// jq: drops a pending status that waits for a person, not a machine (Redocly's "Visual review" stays PENDING until someone looks).
/// shortcut: told apart by its name, review or approval; a real CI status with that name would stop counting as running.
private let ciChecks = #"def ci: map(select(.state == "PENDING" and (.context // "" | test("review|approv"; "i")) | not));"#

/// `sounds` option: kind → file in that folder, for the kinds that have one. Bash, sets `snd` (JSON).
private let soundFiles = #"""
snd='{}'
dir="${GZYMS_OPT_SOUNDS:-}"; dir="${dir/#\~/$HOME}"
if [ -n "$dir" ]; then
  for k in $KINDS; do
    for x in mp3 m4a wav aiff; do
      [ -f "$dir/pr-$k.$x" ] && snd=$("$JQ" -c --arg k "$k" --arg f "$dir/pr-$k.$x" '. + {($k): $f}' <<< "$snd") && break
    done
  done
fi

"""#

let ghPRs = CatalogPlugin(
    name: "gh-prs",
    summary: "Your pull requests through the gh CLI: a glyph per state (fix, merge, comments, draft) with the number of PRs in it, and every row with its CI.",
    manifest: """
    name = "GitHub PRs"
    description = "Your pull requests through the gh CLI. One glyph per state with the number of PRs in it: fix, merge, comments, draft. A PR counts in every state it is in, a draft only as a draft. A notification on a new approval or comment, and on CI when you turn CI notifications on."
    command = "./plugin.sh"
    icon = "arrow.triangle.branch"

    [[option]]
    key = "query"
    title = "Search"
    type = "text"
    default = "is:open is:pr author:@me archived:false"
    note = "a GitHub search. Add org:NAME or repo:OWNER/NAME to narrow it. Empty = nothing to show."

    [[option]]
    key = "every"
    title = "Ask every (s)"
    type = "number"
    default = 120
    note = "one GitHub call each time, about 26 points of the 5000 GitHub allows an hour. Opening the list asks at once."

    [[option]]
    key = "hide_idle"
    title = "Hide when idle"
    type = "toggle"
    default = false
    note = "on = no pill while none of your pull requests is in a state the pill shows. Off = an empty pill with the list."

    [[option]]
    key = "row_command"
    title = "Right click on a PR"
    type = "text"
    default = ""
    note = "a shell command with {repo} {branch} {url} {number} filled in, e.g. one that opens the branch in your editor. Empty = nothing."

    [[option]]
    key = "right_click"
    title = "Right click on the pill"
    type = "text"
    default = ""
    note = "a shell command, e.g. one that opens gh dash. Empty = github.com/pulls in the browser."

    [[option]]
    key = "notify"
    title = "CI notifications"
    type = "choice"
    default = "off"
    choices = ["off", "finished", "failed", "all"]
    note = "finished: a run fails or ends green. failed: only failures. all: also when a run starts. gh-builds sends the same ones, so turn them on in one of the two."

    [[option]]
    key = "sounds"
    title = "Sound folder"
    type = "text"
    default = ""
    note = "a folder with pr-approval.mp3 and pr-comment.mp3 (or .m4a .wav .aiff). Empty or a missing file = Gzyms' sounds."

    """,
    script: #"""
    #!/bin/bash
    # Gzyms GitHub PRs. Options arrive as GZYMS_OPT_<KEY>; see plugin.toml. Bash 3.2 (macOS), gh and /usr/bin/jq.
    # Lines go to Gzyms as JSON on stdout; clicks come back on stdin.
    PILL=prs ICON=arrow.triangle.branch KINDS="approval comment"
    JQ="$(command -v jq || echo /usr/bin/jq)"
    query="${GZYMS_OPT_QUERY:-}"
    : "${GZYMS_OPT_EVERY:=120}"
    if [ -z "$query" ]; then
      echo '{"item":{"id":"prs","text":"set a search","icon":"arrow.triangle.branch","color":"overlay","tooltip":"Settings → Plugins → GitHub PRs → Search"}}'
      exec cat >/dev/null
    fi
    ARGS=(-f "q=$query" -f 'query=query($q:String!){viewer{login} search(query:$q,type:ISSUE,first:25){nodes{... on PullRequest{
      number title url isDraft mergeable mergeStateStatus reviewDecision headRefName headRepository{nameWithOwner} repository{nameWithOwner viewerPermission}
      latestReviews(first:10){nodes{state author{login}}}
      reviewThreads(last:100){nodes{isResolved comments(last:1){nodes{author{login __typename}}}}}
      comments(last:10){nodes{createdAt author{login __typename}}}
      commits(last:1){nodes{commit{statusCheckRollup{\#(checksQuery)}}}}}}}}')
    \#(soundFiles)
    JQARGS=(--argjson snd "$snd")

    # Modes: poll (stdin = GitHub's answer), seen (the list opened), error, render. Out: the new state, then lines.
    # The action chain is the one a PR needs from its author: the first that holds wins.
    read -r -d '' PROG <<'JQ'
    def foreign($me): (.author.login // "") as $l | (.author.__typename // "") != "Bot" and $l != $me and $l != "github-actions";
    \#(ciChecks)
    def pr($me):
      (.commits.nodes[0].commit.statusCheckRollup.contexts.nodes // []) as $raw | ($raw | ci) as $c
      # a status that waits for a person, while GitHub blocks the merge: required, so a review is missing and CI is not done
      | (if .mergeStateStatus == "BLOCKED" then ($raw | length) - ($c | length) else 0 end) as $held
      # failed as gh-builds counts it, so a PR and its build never disagree
      | ([$c[] | select((.conclusion // "" | IN("FAILURE", "TIMED_OUT", "STARTUP_FAILURE")) or (.state // "" | IN("FAILURE", "ERROR")))] | length) as $failed
      | ([$c[] | select(((.status // "") != "" and .status != "COMPLETED") or (.state // "" | IN("PENDING", "EXPECTED")))] | length) as $pending
      # a required status that waits while nothing like e2e runs: someone has to start it
      | ([$c[] | select(.state == "EXPECTED")] | length) as $expected
      | ([$c[] | select((.status // "") != "" and .status != "COMPLETED" and (.name // "" | test("e2e"; "i")))] | length) as $e2e
      | (.reviewThreads.nodes // []) as $t
      | ([$t[] | select(.isResolved | not)] | length) as $unresolved
      | ([$t[] | select((.isResolved | not) and (.comments.nodes | last // {} | foreign($me)))] | length) as $threads
      | (.comments.nodes // []) as $conv
      | ([$conv[] | select(.author.login == $me) | .createdAt] | max // "") as $mine
      | ([$conv[] | select(foreign($me)) | .createdAt] | max // "") as $theirs
      | (if $failed > 0 then "fix CI"
         elif .mergeable == "CONFLICTING" then "conflict" elif .reviewDecision == "CHANGES_REQUESTED" then "changes req"
         elif .reviewDecision == "REVIEW_REQUIRED" or $held > 0 then "needs review" elif $expected > 0 and $e2e == 0 then "run e2e"
         # mergeable only says there is no conflict, the merge state is GitHub's verdict on required checks and reviews
         elif $pending > 0 then "CI…" elif .mergeStateStatus // "" | IN("CLEAN", "UNSTABLE", "HAS_HOOKS") then "MERGE"
         # an open conversation alone also reads BLOCKED
         elif .mergeStateStatus == "BLOCKED" and $unresolved > 0 then "resolve" else "blocked" end) as $a
      # GitHub blocks a merge on any open conversation, and on a repo where you cannot write
      | (if $a == "MERGE" and $unresolved > 0 then "resolve"
         elif $a == "MERGE" and (.repository.viewerPermission // "" | IN("ADMIN", "MAINTAIN", "WRITE") | not) then "blocked"
         else $a end) as $base
      # the CI on its own, shown on every row: the checks of the last commit
      | (if $failed > 0 then "failed" elif $pending + $held > 0 then "running" elif ($c | length) == 0 then "none"
         elif ($c | all((.conclusion // "" | IN("SUCCESS", "NEUTRAL", "SKIPPED", "CANCELLED")) or .state == "SUCCESS")) then "passed" else "done" end) as $ci
      | ([$c[] | select((.conclusion // "" | IN("FAILURE", "TIMED_OUT", "STARTUP_FAILURE")) or (.state // "" | IN("FAILURE", "ERROR"))) | .name // .context] | unique) as $fails
      | {key: "\(.repository.nameWithOwner)#\(.number)", repo: .repository.nameWithOwner, number, title, url, branch: .headRefName, fails: $fails,
         # the branch lives in the head repo: a fork's PR is on the fork, not on the upstream branch of that name
         head: (.headRepository.nameWithOwner // .repository.nameWithOwner),
         draft: .isDraft, base: $base, action: (if .isDraft then "draft" else $base end),
         ci: $ci, conflict: (.mergeable == "CONFLICTING"), changes: (.reviewDecision == "CHANGES_REQUESTED"),
         e2e: ($expected > 0 and $e2e == 0 and .reviewDecision != "REVIEW_REQUIRED"),
         outstanding: ($threads + (if $theirs != "" and $theirs > $mine then 1 else 0 end)),
         approvers: ([.latestReviews.nodes[]? | select(.state == "APPROVED") | .author.login // "?"] | unique)};
    # The states of a PR, one glyph and one word each, on the pill and in the list. Not exclusive: a PR that needs a fix
    # can have comments too. A draft is a draft on the pill and nothing else, the list row still shows everything it is.
    # Colours: green passed, red failed, gold or peach waiting.
    def fixing: .ci == "failed" or .conflict or .changes or .e2e;
    def states: [if fixing then "fix" else empty end, if .base == "MERGE" and (.draft | not) then "merge" else empty end,
      if .outstanding > 0 then "comments" else empty end, if .draft then "draft" else empty end];
    def pillStates: if .draft then ["draft"] else states end;
    def glyph: {fix: ":xmark.circle@red:", merge: ":checkmark.circle@green:", comments: ":bubble.left@sky:",
      draft: ":square.and.pencil@mauve:"}[.];
    def ciItem: {failed: ":xmark.circle@red: failed", running: ":arrow.triangle.2.circlepath@gold: running",
      passed: ":checkmark.circle@green: passed", done: ":minus.circle: done", none: ":circle.dashed: no CI"}[.ci];
    # What a row says after its tag: the CI, why it needs a fix, and the comments. Every row, draft or not.
    def detail: [ciItem, if .conflict then ":exclamationmark.triangle@red: conflict" else empty end,
      if .changes then ":exclamationmark.circle@peach: changes requested" else empty end,
      if .e2e then ":play.circle@peach: run e2e" else empty end,
      if .outstanding > 0 then ":bubble.left@sky: comments" else empty end] | join("  ");
    def tag: {"fix CI": [":xmark.circle: fix", "red"], conflict: [":xmark.circle: fix", "red"], "changes req": [":xmark.circle: fix", "red"],
      "run e2e": [":xmark.circle: fix", "red"], resolve: [":checkmark.bubble: resolve", "peach"],
      "CI…": [":arrow.triangle.2.circlepath: CI runs", "gold"], MERGE: [":checkmark.circle: merge", "green"],
      draft: [":square.and.pencil: draft", "mauve"], "needs review": [":hourglass: review?", "gold"],
      blocked: [":lock.circle: blocked", "peach"]}[.action] // [.action, "overlay"];
    def kind: {approval: [":hand.thumbsup: review", "green", "success", "info"], comment: [":bubble.left: new", "sky", "message", "info"],
      ci_fail: [":xmark.circle: CI", "red", "fail", "warning"], ci_success: [":checkmark.circle: CI", "green", "success", "info"],
      ci_start: [":arrow.triangle.2.circlepath: CI", "gold", "message", "info"]}[.kind];
    def what: {approval: "approved by \(.text)", comment: "new comment", ci_fail: "CI failed: \(.text)", ci_success: "CI green",
      ci_start: "CI started"}[.kind];
    # CI notes as gh-builds sends them, only when the notify option asks (off by default: gh-builds may send them already)
    def ciEvent($p; $c):
      if $c.ci == "failed" and $p.ci != "failed" then {kind: "ci_fail", text: ($c.fails | join(", "))}
      elif $c.ci == "passed" and $p.ci == "running" then {kind: "ci_success", text: ""}
      elif $c.ci == "running" and $p.ci != "running" then {kind: "ci_start", text: ""} else empty end;
    def wanted: ($ENV.GZYMS_OPT_NOTIFY // "off") as $n
      | $n != "off" and ($n == "all" or .kind == "ci_fail" or ($n != "failed" and .kind == "ci_success"));
    def short($multi): (if $multi then .repo | split("/") | last else "" end) + "#\(.number)";
    def event($p; $c):
      ($c.approvers - ($p.approvers // [])) as $a
      | if $a != [] then {kind: "approval", text: ($a | join(", "))}
        elif $c.outstanding > ($p.outstanding // 0) then {kind: "comment", text: ""} else empty end;
    def notify: {notify: ({id: "\(.kind)-\(.key)-\(now | floor)", title: "\(short(true)) \(what)", body: .title, link: .url,
      level: kind[3], sound: ($snd[.kind] // kind[2])}
      + (if .kind | startswith("ci_") then {branch: "\(.head)@\(.branch)", row: "pr:\(.key)"} else {} end))};
    \#(ghStat)
    def render($st):
      ($st.prs // null) as $prs | ($st.unseen // []) as $u | ($u + ($st.shown // [])) as $ev
      | if $prs == null then {item: ({id: "prs", text: "…", icon: "arrow.triangle.branch", color: "overlay", tooltip: "Asking GitHub…"}
          + (if $st.err then {} else {menu: [{text: "Asking GitHub…"}]} end) + stat($st))}
        else
          ([$prs[].repo] | unique | length > 1) as $multi
          | [$prs[] | pillStates[]] as $all
          | [("fix", "merge", "comments", "draft") as $s | {s: $s, n: ([$all[] | select(. == $s)] | length)} | select(.n > 0)] as $cnt
          | ($cnt | map({(.s): .n}) | add // {}) as $n
          | [$cnt[] | "\(.s | glyph) \(.n)"] as $parts
          | (if $parts == [] and $u != [] then [":bell:"] else $parts end) as $parts
          | if $parts == [] and $ENV.GZYMS_OPT_HIDE_IDLE == "true" and ($st.err | not) then {item: {id: "prs", remove: true}}
            else {item: ({id: "prs", text: ($parts | join(" ")), icon: "arrow.triangle.branch",
              color: (if $n.fix then "red" elif $n.comments or $u != [] then "sky" elif $n.merge then "green" else "overlay" end),
              tooltip: (if $cnt == [] then "\($prs | length) open pull requests" else ($cnt | map("\(.s) \(.n)") | join(", ")) end),
              menu: ((if $prs == [] then [] else
                   [{value: "\($prs | length)", unit: (if ($prs | length) == 1 then "open pull request" else "open pull requests" end)}]
                   + (if $cnt == [] then [] else [{stats: [$cnt[] | {label: .s, value: "\(.n)",
                        color: {fix: "red", merge: "green", comments: "sky", draft: "mauve"}[.s]}]}] end)
                   + [{separator: true}] end)
                + [$ev | to_entries[] | .key as $i | .value
                   | {id: "ev\($i)", tag: kind[0], color: kind[1], text: "\(short($multi)) \(what)  \(.title)", detail: .at}]
                + (if $ev != [] then [{separator: true}] else [] end)
                + (if $prs == [] then [{text: "No open pull requests."}] else
                   [$prs | sort_by([(if (.draft | not) and (fixing or (.action | IN("MERGE", "resolve"))) then 0 else 1 end), -.number])[]
                    | tag as $t | {id: "pr:\(.key)", tag: $t[0], color: $t[1], text: "\(short($multi))  \(.title)", detail: detail,
                      branch: "\(.head)@\(.branch)"}] end))} + stat($st))}
            end
        end;
    if $mode == "poll" then
      .data.viewer.login as $me
      | [.data.search.nodes[]? | select(.number != null) | pr($me)] as $prs
      # the first answer after a start is the baseline: a restart tells nothing again
      | [if $st.prs == null then empty else $prs[] as $c | ($st.prs[] | select(.key == $c.key)) as $p
         | (event($p; $c), (ciEvent($p; $c) | select(wanted))) + ($c | {key, repo, head, branch, number, title, url}) + {at: (now | strflocaltime("%H:%M"))} end] as $new
      | ($st + {prs: $prs, err: null,
          unseen: ($new + [($st.unseen // [])[] | select(.key as $k | $new | all(.key != $k))])[:10]}) as $s
      | $s, ($new[] | notify), render($s)
    elif $mode == "seen" then ($st + {unseen: [], shown: (($st.unseen // []) + ($st.shown // []))[:10]}) as $s | $s, render($s)
    elif $mode == "error" then ($st + {err: $err}) as $s | $s, render($s)
    else $st, render($st) end
    JQ

    on_click() {  # event id. A row opens its PR; a right click runs your command on it.
      local row url repo branch number cmd
      if [ "$2" = prs ]; then
        [ "$1" = right_click ] || return
        if [ -n "${GZYMS_OPT_RIGHT_CLICK:-}" ]; then (sh -c "$GZYMS_OPT_RIGHT_CLICK" >/dev/null 2>&1 &); else open https://github.com/pulls; fi
        return
      fi
      row=$("$JQ" -r --arg id "$2" '(if ($id | startswith("ev")) then (.unseen + .shown)[$id[2:] | tonumber]
        else .prs[] | select("pr:\(.key)" == $id) end) // empty | [.url, .repo, .branch, (.number | tostring)] | join("\u001f")' <<< "$state")
      IFS=$'\x1f' read -r url repo branch number <<< "$row"
      [ -n "$url" ] || return
      if [ "$1" != right_click ]; then open_url "$url"; return; fi
      cmd="${GZYMS_OPT_ROW_COMMAND:-}"
      [ -n "$cmd" ] || return
      # The values go in as quoted variables, never as text: a branch name may hold ; or $.
      cmd=${cmd//\{repo\}/'"$REPO"'}; cmd=${cmd//\{branch\}/'"$BRANCH"'}; cmd=${cmd//\{url\}/'"$URL"'}; cmd=${cmd//\{number\}/'"$NUMBER"'}
      (REPO=$repo BRANCH=$branch URL=$url NUMBER=$number sh -c "$cmd" >/dev/null 2>&1 &)
    }

    \#(ghRun)
    """#
)

let ghBuilds = CatalogPlugin(
    name: "gh-builds",
    summary: "CI of your pull requests and of chosen branches through the gh CLI: how many failed, run and passed, a note when it ends.",
    manifest: """
    name = "GitHub builds"
    description = "CI through the gh CLI: the checks of your pull requests and of chosen branches. A glyph for failed, running and passed, each with the number of PRs or branches in that state, counted once by the worst one. A notification when a run fails or ends green."
    command = "./plugin.sh"
    icon = "hammer"

    [[option]]
    key = "query"
    title = "PRs to watch"
    type = "text"
    default = "is:open is:pr author:@me archived:false"
    note = "a GitHub search, the CI of these pull requests. Empty = no pull requests, only the branches."

    [[option]]
    key = "branches"
    title = "Branches"
    type = "list"
    default = []
    note = "owner/repo@branch, separated by commas, e.g. a deploy branch. Empty = only the pull requests."

    [[option]]
    key = "every"
    title = "Ask every (s)"
    type = "number"
    default = 60
    note = "one GitHub call each time, a few points of the 5000 GitHub allows an hour. Opening the list asks at once."

    [[option]]
    key = "notify"
    title = "Notify when"
    type = "choice"
    default = "finished"
    choices = ["finished", "failed", "all"]
    note = "finished: a run fails or ends green. failed: only failures. all: also when a run starts."

    [[option]]
    key = "hide_idle"
    title = "Hide when idle"
    type = "toggle"
    default = false
    note = "on = no pill while nothing runs or fails. Off = an empty pill with the list."

    [[option]]
    key = "sounds"
    title = "Sound folder"
    type = "text"
    default = ""
    note = "a folder with pr-ci_fail.mp3, pr-ci_success.mp3 and pr-ci_start.mp3 (or .m4a .wav .aiff). Empty or a missing file = Gzyms' sounds."

    """,
    script: #"""
    #!/bin/bash
    # Gzyms GitHub builds. Options arrive as GZYMS_OPT_<KEY>; see plugin.toml. Bash 3.2 (macOS), gh and /usr/bin/jq.
    # Lines go to Gzyms as JSON on stdout; clicks come back on stdin.
    PILL=builds ICON=hammer KINDS="ci_fail ci_success ci_start"
    JQ="$(command -v jq || echo /usr/bin/jq)"
    query="${GZYMS_OPT_QUERY:-}"
    : "${GZYMS_OPT_EVERY:=60}"
    CHECKS='\#(checksQuery)'
    decl="" sel="" vars=() br='[]' bad='[]' i=0
    if [ -n "$query" ]; then
      decl='$q:String!' vars=(-f "q=$query")
      sel="search(query:\$q,type:ISSUE,first:25){nodes{... on PullRequest{number title url repository{nameWithOwner} commits(last:1){nodes{commit{statusCheckRollup{$CHECKS}}}}}}}"
    fi
    while IFS= read -r b; do
      [ -n "$b" ] || continue
      # Names go in as GraphQL variables, never into the query text.
      if [[ "$b" =~ ^([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)@([^[:space:]]+)$ ]]; then
        decl+=" \$o$i:String! \$n$i:String! \$r$i:String!"
        sel+=" b$i:repository(owner:\$o$i,name:\$n$i){object(expression:\$r$i){... on Commit{url statusCheckRollup{$CHECKS}}}}"
        vars+=(-f "o$i=${BASH_REMATCH[1]}" -f "n$i=${BASH_REMATCH[2]}" -f "r$i=${BASH_REMATCH[3]}")
        br=$("$JQ" -c --argjson i $i --arg repo "${BASH_REMATCH[1]}/${BASH_REMATCH[2]}" --arg ref "${BASH_REMATCH[3]}" '. + [{i: $i, repo: $repo, ref: $ref}]' <<< "$br")
        i=$((i + 1))
      else
        bad=$("$JQ" -c --arg b "$b" '. + [$b]' <<< "$bad")
      fi
    done <<< "${GZYMS_OPT_BRANCHES:-}"
    if [ -z "$sel" ]; then
      echo '{"item":{"id":"builds","text":"set a branch","icon":"hammer","color":"overlay","tooltip":"Settings → Plugins → GitHub builds → PRs to watch or Branches"}}'
      exec cat >/dev/null
    fi
    ARGS=(-f "query=query($decl){$sel}" "${vars[@]}")
    \#(soundFiles)
    JQARGS=(--argjson snd "$snd" --argjson br "$br" --argjson bad "$bad")

    # Modes as in gh-prs. A target is one PR or one branch, with the state of its checks.
    read -r -d '' PROG <<'JQ'
    \#(ciChecks)
    def snap: (.contexts.nodes // [] | ci) as $c
      | [$c[] | select((.conclusion // "" | IN("FAILURE", "TIMED_OUT", "STARTUP_FAILURE")) or (.state // "" | IN("FAILURE", "ERROR")))
         | {name: (.name // .context // "check"), url: (.detailsUrl // .targetUrl // "")}] as $f
      | {failed: ($f | unique_by(.name)),
         pending: ($c | any(((.status // "") != "" and .status != "COMPLETED") or (.state // "" | IN("PENDING", "EXPECTED")))),
         # every check ended clean; none at all is not green
         green: ($c != [] and ($c | all((.conclusion // "" | IN("SUCCESS", "NEUTRAL", "SKIPPED", "CANCELLED")) or .state == "SUCCESS"))),
         checks: ($c | length)};
    # Tag, colour, order and the state's own name. Green passed, red failed, gold running.
    def status: if .failed != [] then [":xmark.circle: failed", "red", 0, "failed"] elif .pending then [":arrow.triangle.2.circlepath: running", "gold", 1, "running"]
      elif .green then [":checkmark.circle: passed", "green", 2, "passed"] elif .checks == 0 then [":circle.dashed: no CI", "overlay", 4, "none"]
      else [":minus.circle: done", "overlay", 3, "done"] end;
    def kind: {ci_fail: [":xmark.circle: CI", "red", "fail", "warning"], ci_success: [":checkmark.circle: CI", "green", "success", "info"],
      ci_start: [":arrow.triangle.2.circlepath: CI", "gold", "message", "info"]}[.kind];
    def what: if .kind == "ci_fail" then "CI failed: \(.text)" elif .kind == "ci_success" then "CI green" else "CI started" end;
    def wanted: ($ENV.GZYMS_OPT_NOTIFY // "finished") as $n
      | $n == "all" or .kind == "ci_fail" or ($n != "failed" and .kind == "ci_success");
    def event($p; $c):
      ([$c.failed[] | select(.name as $n | $p.failed | all(.name != $n))] | first) as $nf
      | if $nf != null then {kind: "ci_fail", text: $nf.name, url: (if $nf.url | startswith("https://") then $nf.url else $c.url end)}
        elif $p.pending and ($c.pending | not) and $c.green then {kind: "ci_success", text: "", url: $c.url}
        elif $c.pending and ($p.pending | not) then {kind: "ci_start", text: "", url: $c.url}
        else empty end;
    def notify: {notify: {id: "\(.kind)-\(.key)-\(now | floor)", title: "\(.label) \(what)", body: .title, link: .url,
      level: kind[3], sound: ($snd[.kind] // kind[2])}};
    \#(ghStat)
    def render($st):
      ($st.targets // null) as $ts | ($st.unseen // []) as $u | ($u + ($st.shown // [])) as $ev
      | if $ts == null then {item: ({id: "builds", text: "…", icon: "hammer", color: "overlay", tooltip: "Asking GitHub…"}
          + (if $st.err then {} else {menu: [{text: "Asking GitHub…"}]} end) + stat($st))}
        else
          # a target counts once, by its worst state: failing while a check still runs is failing
          [$ts[] | status[3]] as $k
          | ([$k[] | select(. == "failed")] | length) as $fail
          | ([$k[] | select(. == "running")] | length) as $run
          | ([$k[] | select(. == "passed")] | length) as $pass
          | [if $fail > 0 then ":xmark.circle@red: \($fail)" else empty end, if $run > 0 then ":arrow.triangle.2.circlepath@gold: \($run)" else empty end,
             if $pass > 0 then ":checkmark.circle@green: \($pass)" else empty end] as $parts
          # idle = nothing fails and nothing runs, passed runs alone do not keep the pill
          | ($fail + $run == 0) as $idle
          | (if $idle and $u != [] then [":bell:"] + $parts else $parts end) as $parts
          | if $idle and $u == [] and $ENV.GZYMS_OPT_HIDE_IDLE == "true" and ($st.err | not) then {item: {id: "builds", remove: true}}
            else {item: ({id: "builds", text: ($parts | join(" ")), icon: "hammer",
              color: (if $fail > 0 then "red" elif $run > 0 then "gold" elif $u != [] then "sky" elif $pass > 0 then "green" else "overlay" end),
              tooltip: "\($fail) failed, \($run) running, \($pass) passed",
              menu: ([$bad[] | {text: "Skipped, not owner/repo@branch: \(.)"}]
                + [$ev | to_entries[] | .key as $i | .value
                   | {id: "ev\($i)", tag: kind[0], color: kind[1], text: "\(.label) \(what)  \(.title)", detail: .at}]
                + (if $ev != [] then [{separator: true}] else [] end)
                + (if $ts == [] then [{text: "No open pull requests."}] else
                   [$ts | sort_by(status[2])[] | status as $s | {id: "t:\(.key)", tag: $s[0], color: $s[1], text: "\(.label)  \(.title)",
                     detail: ([.failed[].name] | join(", ") | .[:40])}] end))} + stat($st))}
            end
        end;
    if $mode == "poll" then
      . as $r
      | [(.data.search.nodes[]? | select(.number != null)
          | {key: "\(.repository.nameWithOwner)#\(.number)", label: "\(.repository.nameWithOwner | split("/") | last)#\(.number)",
             title, url} + (.commits.nodes[0].commit.statusCheckRollup // {} | snap)),
         ($br[] as $b | ($r.data["b\($b.i)"].object // null) as $o
          | {key: "\($b.repo)@\($b.ref)", label: "\($b.repo | split("/") | last)@\($b.ref)",
             title: (if $o == null then "not found" else "" end), url: ($o.url // "https://github.com/\($b.repo)/tree/\($b.ref)")}
            + ($o.statusCheckRollup // {} | snap))] as $ts
      # the first answer after a start is the baseline: a restart tells nothing again
      | [if $st.targets == null then empty else $ts[] as $c | ($st.targets[] | select(.key == $c.key)) as $p
         | event($p; $c) | select(wanted) | . + ($c | {key, label, title}) + {at: (now | strflocaltime("%H:%M"))} end] as $new
      | ($st + {targets: $ts, err: null,
          unseen: ($new + [($st.unseen // [])[] | select(.key as $k | $new | all(.key != $k))])[:10]}) as $s
      | $s, ($new[] | notify), render($s)
    elif $mode == "seen" then ($st + {unseen: [], shown: (($st.unseen // []) + ($st.shown // []))[:10]}) as $s | $s, render($s)
    elif $mode == "error" then ($st + {err: $err}) as $s | $s, render($s)
    else $st, render($st) end
    JQ

    on_click() {  # event id. A row opens its failed check, or the PR or commit; an event row what it was about.
      local url
      url=$("$JQ" -r --arg id "$2" '(if ($id | startswith("ev")) then (.unseen + .shown)[$id[2:] | tonumber].url
        else .targets[] | select("t:\(.key)" == $id) | (.failed[0].url // "" | select(. != "")) // .url end) // empty' <<< "$state")
      open_url "$url"
    }

    \#(ghRun)
    """#
)

let starWatcher = CatalogPlugin(
    name: "star-watcher",
    summary: "GitHub stars of your repos on one pill, a notification with the name of each new stargazer.",
    manifest: """
    name = "Star watcher"
    description = "GitHub stars of your repos on one pill. A notification with the name of each new stargazer, also for stars that came while Gzyms was off."
    command = "./plugin.sh"
    icon = "star"

    [[option]]
    key = "repos"
    title = "Repos"
    type = "list"
    default = []
    note = "owner/name, separated by commas, Return saves. A click on a repo in the list opens its stargazers."

    [[option]]
    key = "every"
    title = "Ask every (s)"
    type = "number"
    default = 300
    note = "one GitHub call each time for all repos, 1 point of the 5000 GitHub allows an hour. Opening the list asks at once."

    """,
    script: #"""
    #!/bin/bash
    # Gzyms star watcher. Options arrive as GZYMS_OPT_<KEY>; see plugin.toml. Bash 3.2 (macOS), gh and /usr/bin/jq.
    # Lines go to Gzyms as JSON on stdout; clicks come back on stdin.
    # The last counts live in a cache file: a star that came while Gzyms was off still pings on the next start.
    PILL=stars ICON=star
    JQ="$(command -v jq || echo /usr/bin/jq)"
    : "${GZYMS_OPT_EVERY:=300}"
    decl="" sel="" vars=() rp='[]' bad='[]' i=0
    while IFS= read -r r; do
      r="${r#"${r%%[![:space:]]*}"}"; r="${r%"${r##*[![:space:]]}"}"
      [ -n "$r" ] || continue
      # Names go in as GraphQL variables, never into the query text. The newest stargazers name a burst of new stars and fill the bars.
      # shortcut: the newest 100 stars, so a repo with more than 100 in a month undercounts; page when one gets there
      if [[ "$r" =~ ^([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)$ ]]; then
        decl+=" \$o${i}:String! \$n${i}:String!"
        sel+=" r${i}:repository(owner:\$o${i},name:\$n${i}){stargazerCount stargazers(first:100,orderBy:{field:STARRED_AT,direction:DESC}){edges{starredAt node{login}}}}"
        vars+=(-f "o$i=${BASH_REMATCH[1]}" -f "n$i=${BASH_REMATCH[2]}")
        rp=$("$JQ" -c --argjson i $i --arg repo "$r" '. + [{i: $i, repo: $repo}]' <<< "$rp")
        i=$((i + 1))
      else
        bad=$("$JQ" -c --arg b "$r" '. + [$b]' <<< "$bad")
      fi
    done <<< "${GZYMS_OPT_REPOS:-}"
    if [ -z "$sel" ]; then
      echo '{"item":{"id":"stars","text":"set a repo","icon":"star","color":"overlay","tooltip":"Settings → Plugins → Star watcher → Repos"}}'
      exec cat >/dev/null
    fi
    ARGS=(-f "query=query($decl){$sel}" "${vars[@]}")
    CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/gzyms/star-watcher.json"
    mkdir -p "$(dirname "$CACHE")"
    STATE0=$("$JQ" -c '{base: (if type == "object" then . else {} end)}' "$CACHE" 2>/dev/null)
    JQARGS=(--argjson repos "$rp" --argjson bad "$bad")

    # Modes: poll (stdin = GitHub's answer), error, render. base = the counts the last answer left, counts = this run's own.
    read -r -d '' PROG <<'JQ'
    def names: if (.who | length) == 0 then "Someone"
      else (.who[:.d] | join(", ")) + (if .d > (.who | length) then " and \(.d - (.who | length)) more" else "" end) end;
    def notify: {notify: {id: "star-\(.repo)-\(now | floor)", title: (if .d > 1 then "\(.d) new stars" else "New star" end), subtitle: .repo,
      body: "\(names) starred it. \(.n) in total.", link: "https://github.com/\(.repo)/stargazers", level: "info", sound: "success"}};
    \#(ghStat)
    def render($st):
      ($st.counts // null) as $c
      | if $c == null then {item: ({id: "stars", text: "…", icon: "star", color: "overlay", tooltip: "Asking GitHub…"}
          + (if $st.err then {} else {menu: [{text: "Asking GitHub…"}]} end) + stat($st))}
        else
          ([$c[]] | add // 0) as $t
          | (now | floor) as $now
          | [($st.at // [])[] | (($now - .) / 86400 | floor) | select(. >= 0 and . < 30)] as $ago
          | def delta($d): ([$ago[] | select(. < $d)] | length) as $k | {label: "\($d) d", text: (if $k > 0 then "+\($k)" else "0" end),
              color: (if $k > 0 then "green" else "overlay" end)};
          {item: ({id: "stars", text: "\($t)", icon: "star.fill", color: "gold", tooltip: "\($t) GitHub stars",
              menu: ([{value: "\($t)", color: "gold", unit: (if ($c | length) == 1 then ($c | keys[0]) else "\($c | length) repos" end),
                       deltas: [delta(7), delta(30)]},
                      {chart: {kind: "bars", color: "gold", values: [range(29; -1; -1) as $d | [$ago[] | select(. == $d)] | length],
                               labels: [range(29; -1; -1) as $d | $now - $d * 86400 | strflocaltime("%e %b") | ltrimstr(" ")]}},
                      {separator: true}]
                + [$repos[] | .repo as $r | if $c[$r] != null then {id: $r, text: $r, detail: ":star.fill@gold: \($c[$r])"} else {text: "Not found: \($r)"} end]
                + [$bad[] | {text: "Skipped, not owner/name: \(.)"}])} + stat($st))}
        end;
    if $mode == "poll" then
      . as $r
      | [$repos[] | .repo as $repo | ($r.data["r\(.i)"] // null) as $o | select($o != null)
         | {repo: $repo, n: $o.stargazerCount, who: [$o.stargazers.edges[]? | .node.login],
            at: [$o.stargazers.edges[]? | .starredAt | fromdateiso8601? ]}] as $got
      | ($st.base // {}) as $b
      | ($got | map({(.repo): .n}) | add // {}) as $counts
      # a repo with no count in the cache is the baseline: a first start tells nothing
      | [$got[] | select($b[.repo] != null and .n > $b[.repo]) | . + {d: (.n - $b[.repo])}] as $new
      | ($st + {base: ($b + $counts), counts: $counts, at: [$got[].at[] | select(now - . < 31 * 86400)], err: null}) as $s
      | $s, ($new[] | notify), render($s)
    elif $mode == "error" then ($st + {err: $err}) as $s | $s, render($s)
    else $st, render($st) end
    JQ

    on_click() {  # event id. A repo row opens its stargazers.
      [ "$1" = click ] && [ "$("$JQ" -r --arg id "$2" '(.counts // {}) | has($id)' <<< "$state")" = true ] && open_url "https://github.com/$2/stargazers"
    }

    \#(ghRun)
    """#
)
