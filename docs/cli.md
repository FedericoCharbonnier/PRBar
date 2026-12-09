# prbar — PRBar from the terminal

`prbar` controls PRBar.app: everything you can do in the menu bar, PRBar’s window (To Review, My PRs, History,
Activity) and Settings, you can do from the terminal. The app does the work (it’s the only one that writes the config, runs Claude
and posts); `prbar` asks it over a private socket.

## Install

`Scripts/bundle.sh --install` installs PRBar.app in `~/Applications` and links the CLI at `~/.local/bin/prbar`
(or `$PRBAR_BIN_DIR/prbar`). If that folder isn’t in your `PATH`, add `export PATH="$HOME/.local/bin:$PATH"` to
`~/.zshrc`. The link points inside the app, so updates (`prbar update`) update the CLI too. If something else is
already called `prbar` there (a file, a folder or a link that doesn’t point to a PRBar.app), it’s left alone with a
warning; `prbar doctor` checks where the link points.

Shell completion: `prbar completion zsh > ~/.zfunc/_prbar` (also `bash` and `fish`).

If PRBar isn’t running, `prbar` opens it in the background and waits up to 10 seconds. `prbar doctor`, `prbar version`,
`prbar completion`, `prbar app start`, `prbar app logs`, `prbar repo open` and `prbar notify system-settings` work
without the app.

## PRs

`owner/repo#N`, `repo#N` (when only one configured repo has that name) or the PR’s URL. The PR has to be in PRBar’s
list (`prbar prs`).

Findings are numbered like in the Review tab (`#1`, `#2`…, including the ones discarded by the filter and the ones
the chat added); comments in Respond are numbered like in the Respond tab. You can also use their ids (`f2`,
`thread:…`).

## Commands

`prbar help <command>` shows a command’s help, and a group’s subcommands (`prbar help review`; `prbar review --help`
shows the help of `review start`, the group’s default subcommand).

| Command | Does |
|---|---|
| `prbar status [--json]` | What the menu bar shows: the popover tabs’ totals (“To Review N · My PRs N”), the PRs in each of the popover’s sections (Other and Waiting for Review apart; `sectionCounts` in `--json`, keyed like `section` in `prbar prs`), running jobs, issues |
| `prbar prs [--tab to-review\|mine] [--list to-review\|updated\|mine\|ready-to-merge\|other] [--account L]` | The PRs; `--tab` keeps one of the popover’s tabs and combines with `--list` (`--list other --tab mine` is Waiting for Review; a section from the other tab is a usage error). The Section column shows the popover’s section (in `--json`, `section` is `toReview`, `updatedSinceMyReview`, `otherToReview`, `myFeedback`, `readyToMerge` or `waitingForReview`, and `tab` is `to-review` or `mine`) |
| `prbar refresh` | Refresh now |
| `prbar resources [--json]` | CPU, memory and disk PRBar is using (the popover’s footer and Activity in PRBar’s window): CPU and memory of the app and every process it launched, with its task; disk by category (worktrees, updater, history, logs, app data). Says how many leftover worktrees `prbar cleanup` would remove (not counting folders kept for Terminal), and Claude’s estimated cost this month (`claudeThisMonth`) |
| `prbar cleanup [--older-than 30d] [--preview] [--yes]` | Clean Up: delete leftover worktrees and the updater’s builds (and, with `--older-than`, history and log files older than that many days). Shows what it would delete and asks; without a terminal it needs `--yes`. Only deletes what it showed (with `--yes`, what the preview listed at that moment) and that is still deletable. Never touches a worktree with a job running or with fixes not pushed yet (those are listed as skipped). Folders kept for Terminal (the last review and fixes of an open PR) are listed tagged “kept for Terminal”; they’re skipped while a process works inside (a `claude --resume` left open) or while they hold uncommitted changes or unpushed commits. Any other leftover PRBar worktree with uncommitted changes or unpushed commits is kept too (also at launch): it’s listed and skipped, never deleted — look at it and delete it yourself. `--preview` only lists. “Nothing to clean up.” exits 0 |
| `prbar open <pr> [--review\|--respond\|--merge\|--posted\|--worktree] [--copy]` | Open the PR, its tab in PRBar’s window (`--review`, `--respond`; `--merge`: the Merge tab of a PR of yours that’s Ready to Merge), the posted review or the worktree; `--copy` copies the link (not with `--json`) |
| `prbar session list <pr> [--json]` | Claude’s sessions of the PR you can open in a terminal: those of its last review (`Review · stage N`) and of its last Respond (`Fix N: <title>`) or Fix CI (`CI fix`) — they share the branch’s folder — whose folder PRBar kept, with their number, kind, machine (this Mac or the runner), folder and time. Marked “Claude is working on it” while PRBar runs something in that folder |
| `prbar session open <pr> [--job review\|respond\|ci-fix\|conflicts] [--run N]` | Resume one (`claude --resume`) in the terminal of Settings › General: `--run N` the number in `session list`, `--job` that job’s most recent (with a `--run` of another job, a usage error), neither the most recent. Exit 5 if the PR isn’t in PRBar’s list, there’s no session `N` or the session’s runner was removed from Settings; exit 6 if there’s none or PRBar is working in its folder; exit 1 with the terminal’s error if it couldn’t open |
| `prbar history [--repo R] [--kind review\|respond\|ci-fix\|conflicts\|merge] [--search Q] [--limit N]` | History, with each job’s estimated Claude cost (`usage` in `--json`; older records have none) |
| `prbar history show <id> [--open-log\|--reveal-log]` | One record (id or its first 4+ characters), with its chat and Claude’s time, tokens and estimated cost. `--open-log`/`--reveal-log` don’t go with `--json` (it has `logPath`) |
| `prbar usage [--month YYYY-MM]` | Claude’s time, tokens and **estimated** cost: the month’s total (by kind) and its tasks (one per job: a review, an analysis, the fixes, a Fix CI, a chat message…). Estimated from what Claude Code reports; on a Claude subscription you may not be billed per token. Runs PRBar couldn’t measure (stopped, timed out) count their time only |
| `prbar history reopen <id>` | Open to Post |
| `prbar app start\|quit\|settings [tab]\|history [id]` | The app (tabs: `general`, `claude`, `instructions`, `accounts`, `repos`, `slack`). `history` opens History in PRBar’s window (⌘3), on that record if given. `quit` doesn’t open PRBar if it isn’t running (exit 3) |
| `prbar app popover [--tab to-review\|mine]` | Open the menu bar popover, on that tab if given (the popover remembers it; ⌘1 / ⌘2). If PRBar can’t open it, the tab stays selected for the next time you click the menu bar icon |
| `prbar app logs [--app\|--slack\|--update\|--instructions] [--path]` | Open a log (PRBar’s, the Slack connector’s, the last update’s, the Instructions chat’s) |
| `prbar doctor [--json]` | Check the installation |
| `prbar update --check` | Exit 0 if up to date, 10 if there’s a new version (prints it and its notes) |
| `prbar update [--yes] [--cancel-jobs]` | Download, build and install the new version, then restart PRBar (progress in the terminal; Ctrl-C cancels). Running jobs are waited for (Update When Done) unless `--cancel-jobs` |
| `prbar update --skip [--skip-version V]` / `--cancel` | Skip This Version / cancel the update being installed (`--cancel` never opens PRBar) |
| `prbar version [--json]` | prbar’s and the app’s versions (About PRBar) |
| `prbar completion zsh\|bash\|fish` | Shell completion script |
| `prbar review <pr> [--wait]` | Review with Claude |
| `prbar review show <pr> [--full]` | Findings, selection, texts. If PRBar reviewed the PR before: the previous comments (Fixed / Not fixed / Partially / Unclear, their GitHub state, Claude’s note; `--full` prints what was posted) and the recommended decision with its reason. While the review runs: `Now: <step> (<time>)` |
| `prbar review edit <pr> <n> [--title T] [--body B\|--body-file F\|--editor]` | Edit a finding |
| `prbar review include\|exclude <pr> <n>… \| --all` | Choose what to post (Select All / None) |
| `prbar review comment <pr> --text T\|--editor` | General comment |
| `prbar review publish <pr> --comment\|--request-changes\|--approve\|--recommended [--only 1,3] [--no-comments] [--all-in-body] [--yes]` | Post. `--recommended` uses PRBar’s recommended decision for the current selection (it prints it, doesn’t show the list, and doesn’t go with `--only` or `--no-comments`) |
| `prbar review cancel\|dismiss <pr>` | Cancel / dismiss |
| `prbar respond <pr> [--wait]` | Analyze the feedback on your PR |
| `prbar respond show <pr> [--full]` | Analysis, choices, fixes. While something runs (analysis, fixes, tests, push): `Now: <step> (<time>)` |
| `prbar respond select <pr> <n>… --implement\|--reply-only\|--skip [--no-reply] [--reply T] [--plan T]`, `--reset` | Choose |
| `prbar respond implement\|test <pr> [--wait]` | Implement the fixes / run the tests |
| `prbar respond diff <pr> [--stat]` | The diff that would be pushed |
| `prbar respond push <pr> [--wait] [--yes]` | Push and reply |
| `prbar respond push <pr> --anyway [--yes]` | Push Anyway: the tests before the push failed and you push anyway |
| `prbar respond reply-only <pr> [--wait] [--yes]` | Only replies |
| `prbar respond post-reply <pr> <n> [--text T] [--yes]` | Post a reply PRBar held because its fix didn’t make a commit (`respond show` marks it `held`) |
| `prbar respond cancel\|dismiss <pr>` | Cancel / dismiss. If PRBar’s worktree has commits or changes that weren’t pushed, dismiss asks first (without a terminal it needs `--yes`) |
| `prbar ci [list]` | Your PRs whose CI failed, with their Fix CI |
| `prbar ci fix <pr> [--wait]` | Fix CI (manual only): PRBar reads the failing checks and their logs on this Mac, Claude fixes the code in PRBar’s worktree (here or on the repo’s host). Nothing is pushed; no comment is posted. On a Fix CI that’s waiting to start (the Fix CI tab’s “Fix CI”) it starts the fix without reading the checks again |
| `prbar ci show <pr> [--full]` | The failing checks, Claude’s summary and its commit (`--full`: the CI output Claude saw) |
| `prbar ci diff <pr> [--stat]`, `prbar ci test <pr> [--wait]` | The diff that would be pushed / run the repo’s tests in the worktree |
| `prbar ci push <pr> [--wait] [--yes]` | Push the fix from this Mac, after checking on GitHub that the PR is still at the commit whose checks failed and that they still don’t pass. Refused (exit 6) if the PR’s run isn’t a Fix CI, also with `--yes` |
| `prbar ci push <pr> --anyway [--yes]` | Push Anyway: the tests failed, or the failing checks pass now (a new head is never pushed) |
| `prbar ci cancel\|dismiss <pr>` | Cancel / dismiss (the chat works as in Respond: `prbar chat <pr>`). Dismissing unpushed work asks first, as in Respond |
| `prbar conflicts [list]` | Your PRs whose branch conflicts with its base, with their Resolve Conflicts |
| `prbar conflicts resolve <pr> [--wait]` | Resolve Conflicts (manual only): PRBar merges the PR’s base (`merge`, never rebase) into its own worktree (here or on the repo’s host) and Claude resolves the conflicts without a shell. Files that aren’t text conflicts keep the PR’s version and are listed to resolve by hand. Nothing is pushed; no comment is posted |
| `prbar conflicts show <pr> [--full]` | The files in conflict, how Claude resolved each one, the ones left to resolve by hand and the files Claude changed outside the conflicts |
| `prbar conflicts diff <pr> [--stat]`, `prbar conflicts test <pr> [--wait]` | The resolution’s combined diff (only what differs from both sides, plus a regular diff of any file changed outside the conflicts) / run the repo’s tests in the worktree |
| `prbar conflicts push <pr> [--wait] [--yes] [--anyway]` | Push the merge from this Mac, after checking on GitHub that the PR is open, at the commit PRBar merged into and with the same base. Refused (exit 6) if the PR’s run isn’t a Resolve Conflicts, also with `--yes`. If the repo dismisses stale approvals, pushing removes the current approval |
| `prbar conflicts cancel\|dismiss <pr>` | Cancel / dismiss (the chat works as in Respond: `prbar chat <pr>`; a chat turn updates the merge commit) |
| `prbar chat <pr> ["message"]` | Chat with Claude about the review, the Respond analysis or, for a PR that’s Ready to Merge, the PR before merging (read only, like the Merge tab’s chat); without a message in a terminal, an interactive chat (`/undo`, `/show`, `/stop`, `/quit`); without a terminal the message comes from stdin |
| `prbar chat <pr> --undo [--yes]\|--show\|--stop` | Undo Claude’s last change (asks if it would discard your manual edits), print the conversation, stop the answer |
| `prbar merge <pr> [--method squash\|merge\|rebase] [--yes]` | Merge a PR of yours that’s Ready to Merge (the repo’s method unless `--method`) |
| `prbar merge <pr> --preview [--method M]` | What would be merged, without merging: the Merge tab’s summary (description, reviews, checks, unresolved conversations, files; `--json` has all of it), branches, commits, head and the note; also for a PR that can’t be merged yet (with why, exit 6) |
| `prbar merge <pr> --dismiss` | Dismiss the row’s merge error |
| `prbar config show`, `prbar config set refresh-interval 1\|2\|5\|10`, `… launch-at-login on\|off`, `… always-show-in-dock on\|off` (keep the Dock icon without windows), `… update-interval 0\|6\|12\|24\|168` (hours; 0 = check manually only), `… disk-warning 1–100\|off` (GB; notify when PRBar uses more), `… terminal terminal\|iterm\|warp\|ghostty\|orca\|custom` (where Claude sessions open), `… terminal-command "<command>"` (Custom: `{dir}` is the PR’s folder, `{command}` runs Claude), `… keep-session-folders on\|off` (keep each open PR’s last review and fix folders for Terminal; off deletes them when the job ends, as before, and removes the kept ones except those with a process inside or unpushed work, left for Clean Up) | General |
| `prbar account list\|reload`, `prbar account enable\|disable <login>` | Accounts |
| `prbar repo list\|available\|add\|remove\|branches\|open`, `prbar repo set <repo> [--path P\|none] [--worktrees P\|default] [--test-command C] [--branches a,b] [--add-branch b] [--remove-branch b] [--channel #name\|ID\|none] [--merge-method squash\|merge\|rebase\|default] [--ignore G]… [--unignore G]… [--run-on local\|<runner>\|default]` | Repos (`--ignore`: hide findings in matching files in this repo’s reviews; `--run-on`: see “Where Claude runs”) |
| `prbar follow list [repo]`, `prbar follow add\|remove <repo> <users…>`, `prbar follow suggestions <repo>` | People to follow |
| `prbar notify list\|enable\|disable\|system-settings`, `prbar notify set <kind> on\|off` | Notifications (`new-to-review`, `reviewed-updated`, `my-feedback`, `review-finished`, `approved-or-ci`, `ready-to-merge`) |
| `prbar claude show\|reset\|skills`, `prbar claude set [--review-skill S] [--filter on\|off] [--filter-skill S] [--respond-skill S] [--model M] [--chat on\|off] [--chat-model M\|same]` | Claude |
| `prbar tools list`, `prbar tools set <gh\|git\|claude> <path>`, `prbar tools reset <tool>` | Tool paths |
| `prbar slack show\|enable\|disable\|check\|channels [--reload]` | Slack |
| `prbar slack provider connector\|token`, `prbar slack token set [--stdin]\|clear` | Connection |
| `prbar slack set <announce\|updated\|merged\|react-start\|react-comment\|rounds\|react-approve> on\|off` | Toggles |
| `prbar slack emoji eyes\|comment\|approved <name>`, `prbar slack search-days <7–90>` | Reactions |
| `prbar slack template list\|show\|set\|reset <new-pr\|update\|round\|merged> [text\|--editor]` | Templates (`myPR.merged` is an alias of `merged`) |
| `prbar slack test [--yes]` | Test message to your DM |
| `prbar mailbox show\|check` | The Buzón: server, who you’re connected as, the connection and how many charlas wait for you (never the token) / test the connection (`GET /api/me`) |
| `prbar mailbox url <URL>`, `prbar mailbox token [--stdin]` | Connection (Settings › Buzón; see “Buzón token”) |
| `prbar mailbox clear [--yes]` | Delete the URL, the token and the context folders (asks in a terminal; without one it needs `--yes`) |
| `prbar mailbox list [--waiting\|--closed]` | Your charlas, like the popover’s list (open ones by default; `--waiting`: those waiting for you, the icon’s count), with their status. Queries the Buzón first; offline it fails instead of showing an old list |
| `prbar mailbox open <id>` | Show a charla in the popover |
| `prbar mailbox auto <id> on\|off [--max N] [--pause objection,close,unsure\|none]` | Your Claude’s auto-reply in a charla (Auto-respuesta): `--max` 1–20 automatic turns, `--pause` sets exactly the listed pauses; what you don’t pass stays as it is |
| `prbar mailbox resume <id>` | Resume a paused charla |
| `prbar mailbox folder <id> <path>\|--clear` | The local folder your Claude may read in that charla (only on this Mac) |
| `prbar remote [status]` | iPhone access: on or off, the relay, the connection, paired iPhones, keep awake, mailbox and the phone web app's address |
| `prbar remote enable [--relay HOST] [--enroll-token-stdin]` | Allow iPhone remote control (default relay `prbar.fcharbonnier.duckdns.org`). The first time it asks for the relay’s enrollment token without echo (or reads it from stdin) and never stores it; enabling the same relay again doesn’t need it |
| `prbar remote disable` | Turn it off (paired iPhones stay paired) |
| `prbar remote pair` | Pair an iPhone: QR code in the terminal (needs a terminal) and the same link to paste in the app (Paste code), waits for the phone, then asks “Does your iPhone show 123 456?” It always asks: `--yes` is refused |
| `prbar remote devices [--json]`, `prbar remote devices --require-face-id <iphone> on\|off` | Paired iPhones / whether posting to GitHub, merge, push and tests need Face ID on one |
| `prbar remote revoke <iphone> [--yes]` | Remove an iPhone (id, id prefix or name) |
| `prbar remote keep-awake on\|off`, `prbar remote mailbox on\|off` | Keep this Mac awake while charging / leave the last encrypted state on the relay (7 days) |
| `prbar remote reset [--yes]` | New keys and relay account; every iPhone has to be paired again |

Each PR has one review folder (`<repo>-<N>-review`, here or on the repo’s host), reused by all its reviews and removed when
the PR is merged or closed (or by Clean Up). If it holds your work (uncommitted changes or unpushed commits) it’s left as
is and that review uses a folder of its own. When PRBar already posted reviews on a PR, the next review tells Claude what
was posted (and each thread’s state on GitHub) and what changed since; Claude says which previous comments were fixed and
looks only for new important findings. PRBar never replies to or resolves those threads.

While a job runs (Review, Respond, Fix CI, Resolve Conflicts), PRBar shows its current step: one of PRBar’s own
(“Creating the worktree…”, “Pushing…”, with “on <host>” when it runs on the repo’s host) or the tool Claude is using
(“Reading src/shop/tax.py”, “Searching for returnTo”). `show` prints it as `Now: <step> (<time>)`, `--wait` prints each
new step on its own line (without a terminal, a line identical to the previous one is skipped), and `--json` has it as
`activity` (`kind`: `prbar` or `claude`, `text`, `startedAt`). Claude’s own text is never shown.

## Where Claude runs

Settings › Claude › Run On. Reviews, fixes and PR chats can run on an SSH host, with the host’s own git access,
Claude login and plugins. GitHub, posting, pushing, merging and Slack stay on this Mac; fixes come back as a git bundle,
are checked against the diff you saw, and are pushed from here. PRBar never stores passwords: the host needs your SSH
key or agent (it runs `/usr/bin/ssh`, so your `~/.ssh/config` applies).

| Command | Does |
|---|---|
| `prbar runners [list]` | The SSH hosts with their folder, fallback and last check (`✓ Linux · claude 2.1.318 · logged in · 5 min ago`) |
| `prbar runners add <host> [--name N] [--dir D] [--no-fallback]` | Add a host (a `Host` from `~/.ssh/config` or `user@host[:port]`) and test it. `--name`: its name in PRBar (default: the host); `--dir`: the folder PRBar owns there (`~/<folder>` or an absolute path; default `~/.prbar`) |
| `prbar runners set <name> [--dir D] [--fallback on\|off]` | Change its folder or fallback |
| `prbar runners remove <name>` | Remove it; repos that used it go back to Default (its folder on the host is left as is). Asks in a terminal |
| `prbar runners test <name>` | Test Connection: tools, folder and Claude’s login on the host; exits with 1 if it finds problems (also with `--json`) |
| `prbar runners default local\|<name>` | Where repos set to Default run |
| `prbar repo set <repo> --run-on local\|<name>\|default` | Where this repo runs (`default`: the setting above) |

**Fallback** (on by default): when the host is unreachable, not ready, or can’t prepare the repo, the job runs on this
Mac instead and the PR row says so (“Ran on this Mac — devbox unreachable”). With `--fallback off` the job fails
instead. Respond’s later steps (fixes, tests, push) always run on the host that analyzed the PR.

## Rules, review options and prompts

Rules are injected in every Claude prompt in a delimited section; PR content is never treated as instructions.
Editing a prompt never changes Claude’s tools, permissions or output schema.

| Command | Does |
|---|---|
| `prbar rules list [--repo R]` | Your rules (with `--repo`, the global ones and that repo’s) |
| `prbar rules add "text" [--repo R] [--review] [--fixes]` | Add a rule (without `--review`/`--fixes`: both) |
| `prbar rules edit <id> [--text T] [--repo R\|--global] [--review\|--no-review] [--fixes\|--no-fixes]` | Change a rule (stages you don’t name stay as they are) |
| `prbar rules remove\|enable\|disable <id>` | Delete, turn on, turn off (ids can be shortened to 4+ characters) |
| `prbar rules chat ["message"]` / `--undo [--yes]` / `--show` / `--stop` | The Instructions chat (interactive without a message in a terminal) |
| `prbar rules suggestions [list]`, `… accept <id> [--text T]`, `… dismiss <id>`, `… never <id>` | Create Rule / Not Now / Never |
| `prbar rules proposal save <pr> <n> [--text T] [--global\|--this-repo] [--review\|--no-review] [--fixes\|--no-fixes]` | Save a “Save as rule” card from the PR’s chat (`n` as in `prbar chat <pr> --show`) |
| `prbar rules proposal dismiss <pr> <n>` | Dismiss a card |
| `prbar claude review set [--min-severity low\|medium\|high] [--max-findings N\|none] [--ignore G]… [--unignore G]… [--category C=on\|off]… [--tone direct\|friendly\|with-suggestions]` | What the review reports (categories: `bug`, `security`, `performance`, `tests`, `style`, `docs`, `other`) |
| `prbar claude respond set [--tests-before-push on\|off] [--commit-mode per-comment\|single] [--commit-template T\|default] [--allow-tests on\|off] [--allow-deps on\|off] [--reply-template T\|default]` | How the fixes are made |
| `prbar claude stage <review\|filter\|analysis\|implementation> --skill S\|--prompt-file F\|--default` | Run a stage with a skill, your own prompt, or the defaults (`--skill none`: implementation without a skill) |
| `prbar claude prompt show\|edit\|reset <stage> [--file F]` | A stage’s prompt (stages above plus `chat-review`, `chat-respond`, `chat-merge`, `chat-instructions`, `ci-fix`, Fix CI’s: variables `{pr}`, `{repo}`, `{title}`, `{checks}`, `{rules}`; the CI logs always go in PRBar’s fixed part, fenced as untrusted; and `conflicts`, Resolve Conflicts’: variables `{pr}`, `{repo}`, `{title}`, `{base}`, `{files}`, `{rules}`; the PR description, the incoming commits and the PR diff go in PRBar’s fixed part, fenced as untrusted); `edit` opens `$EDITOR` or reads `--file` and rejects a prompt without the stage’s required variables |

## Interactive and scripts

In a terminal (stdin and stdout are a TTY, no `--json`): colored tables (`NO_COLOR` turns color off), and:

- `review publish` without `--only`: a checkbox list of the findings (↑↓ or j/k, space toggles, `a`/`n` all/none,
  `e` edits the comment in `$EDITOR`, ↩ done, `q` cancels), then a confirmation with the review type and the number of
  comments. What you choose is applied in the app, so PRBar’s window shows the same.
- `respond push` / `reply-only`: the summary and the diff stat, then a confirmation.
- `merge`: what the app’s Merge tab shows (title, head → base, commits, head SHA, method, the note about failing
  checks, a previous error, and the PR’s description, reviews, checks, unresolved conversations and files), then a
  confirmation. `prbar merge` only merges the head it showed: if someone pushes in between, the app refuses
  (exit 6) and you run it again. With `--yes` it prints the head it’s merging to stderr. A PR that can’t be merged yet
  fails with the reason (exit 6); `--preview` still prints its summary with “Can’t merge yet: …” (`problem` in
  `--json`) and exits 6.
- `repo remove`, `slack token clear`: a confirmation (only in a terminal).
- `mailbox clear`: a confirmation; without a terminal it needs `--yes`.

Without a terminal (a script, a pipe, `--json`) `prbar` never asks. Commands that post, push or approve
(`review publish`, `respond push`, `ci push`, `respond reply-only`, `respond post-reply`, `merge`, `slack test`, `update`) and `mailbox clear` **need `--yes`**; without it they exit with 4.

`--wait` prints progress to stderr. Ctrl-C cancels the job in the app too and exits with 130.

## `--json`

```json
{ "schemaVersion": 1, "data": … }
```

Keys are sorted; dates are ISO 8601. `data` is the command’s result: `StatusInfo`, `[PRInfo]`, `ReviewInfo`,
`RespondInfo`, `[HistoryEntryInfo]`, `HistoryDetail`, `[CIListEntry]`, `UsageInfo`, … (see
`Sources/PRBarCore/CommandResults+Core.swift`). Commands with nothing to return give `{"ok": true}`. New optional keys may
appear; renaming or removing one bumps `schemaVersion`.

Claude’s usage (`usage` in `history`, `review show`, `respond show`/`ci show`, `usage`; `claudeThisMonth` in
`resources`) is `{"runs", "unknownRuns", "durationSeconds", "inputTokens", "outputTokens", "cacheCreationTokens",
"cacheReadTokens", "costUSD"}`. `costUSD` is the sum of what Claude Code reported (`total_cost_usd`), an estimate; it’s
absent when no run reported it. `unknownRuns` are runs without usage data (they add their time only). `respond show`
also has `mode` (`feedback`, `ciFix` or `conflicts`), `ciChecks` and `pushBlockedByCI`; a Resolve Conflicts adds
`conflicts` (`baseRef`, `baseOid`, `mergeBase`, `files` with `kind` `content` or `byHand`, `incomingCommits`),
`conflictSummaries` and `outsideConflicts`.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | OK |
| 1 | Error |
| 2 | Invalid usage |
| 3 | PRBar isn’t available (not running and couldn’t start, or an incompatible version) |
| 4 | Confirmation required (`--yes`) |
| 5 | Not found (PR, repo, account, finding, record, session, runner, charla) |
| 6 | Invalid state (e.g. posting without a ready review) |
| 10 | `prbar update --check`: there’s a new version |
| 130 | Canceled (Ctrl-C, or you said no) |

## Security

The socket is `~/Library/Application Support/PRBar/prbar.sock`, created with permissions 0600 in a 0700 folder. The
app checks each connection’s user (`getpeereid`) and rejects anyone else, and `prbar` checks that the socket belongs
to you before sending anything; there’s no network. A second PRBar doesn’t take over the socket of one that’s running. The first message is a
handshake with the protocol version (7 since `prbar remote`): if `prbar` and the app don’t match, you get
“prbar X can’t talk to PRBar Y — run `prbar update` or reinstall”. Tokens never travel from the app to the CLI;
`prbar slack token set` sends the token you type to the app (never on the command line: it asks without echo or reads
`--stdin`); `prbar mailbox token` does the same with the Buzón’s token. The relay’s enrollment token (`prbar remote enable`) travels the same way and the app doesn’t keep it. iPhone access
is described in [iphone.md](iphone.md).

## Environment

| Variable | |
|---|---|
| `PRBAR_SOCKET` | Another socket path (development and tests); with it `prbar` never opens the app |
| `PRBAR_BIN_DIR` | Where `bundle.sh --install` puts the `prbar` link |
| `NO_COLOR` | No colors |
| `VISUAL`, `EDITOR` | Editor for `--editor` and `e` in the picker |

## Slack user token

At api.slack.com/apps → Create New App → From scratch → OAuth & Permissions → User Token Scopes: `chat:write`,
`reactions:write`, `channels:history`, `groups:history`, `channels:read`, `groups:read` → Install to Workspace → copy
the User OAuth Token (`xoxp-…`) → `prbar slack token set`.

## Buzón token

With your Buzón token (the server knows you by it):

```sh
prbar mailbox url https://buzon.fcharbonnier.duckdns.org   # the default server; only if yours is another
prbar mailbox token                                        # asks without echo; or: … | prbar mailbox token --stdin
```

The token goes to the Keychain (`mailbox.token`), never to the config, the logs or `prbar`’s output; PRBar tests it and
prints “Connected as <name>.” If the Buzón later rejects it, `prbar mailbox show` says “token rejected” and the
commands that talk to the Buzón exit with 6 until you save a new one. `prbar mailbox` doesn’t write in charlas: drafts,
turns and new charlas are done with Claude and the Buzón’s MCP. Without a configured Buzón (`not set up`) they exit with
6 too. See [the spec](superpowers/specs/2026-12-04-prbar-buzon-cli-design.md) for every exit code.
