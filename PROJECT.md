# LinkFlow project guide

LinkFlow is a native macOS menu bar app. It receives ordinary HTTP and HTTPS links, follows the last eligible foreground Chrome window across profiles, and keeps delivery independent of focus changes after the click. The public defaults are personal Chrome only and no login item. Managed routing and login startup require separate user choices. The public project excludes development machine identifiers, local backups and history.

## Development boundaries

Keep tests isolated. Never open a browser, sign in, trigger permission prompts, inspect a personal session or change the default browser during an automated build. Treat incoming URLs as data, hold them only in memory and never write them to diagnostics. Require a verified process before delivery. Routing must remain automatic even without access to individual windows. A send that may have succeeded must never be repeated.

See [README.md](README.md) for user setup.

## Architecture

| Responsibility | Entry point | Constraints |
| --- | --- | --- |
| App, URL intake and menu | [Opener.swift](Sources/Opener.swift) | Take a snapshot when macOS delivers URLs. Drain requests serially. Only offer the default handler, login item and Automation through user actions. |
| Foreground tracking | [FocusTracker.swift](Sources/FocusTracker.swift) | Use workspace notifications and periodic reconciliation. Check access without prompting. Sample window IDs only while the approved process is active. Ignore late replies from previous activations. |
| Browser identity | [RegularChrome.swift](Sources/RegularChrome.swift) | Match a process marker, normal app location and Google’s signing identity. Recheck the process before delivery. Only personal Chrome may be started, with no link in the launch request. |
| Selection policy | [Route.swift](Sources/Route.swift) | Separate process identity from exact window selection. Keep the PID, process start time and source together. Reject unsupported schemes, embedded credentials and invalid profile names. |
| Apple events | [ChromeEvents.swift](Sources/ChromeEvents.swift) | Address the chosen process directly. Recheck regular mode before creating a tab. Use data descriptors for URLs. Never interpolate a link into executable text. |
| Bundle and build | [Info.plist](Resources/Info.plist), [entitlements](Resources/Entitlements.plist), [build script](scripts/build.sh) | Keep the minimum OS aligned with both build scripts. Preserve the menu bar app flag, URL declarations, Automation explanation and hardened runtime. |

### Routing and privacy

1. A foreground activation selects an eligible process. With Automation, a successful sample pins a regular window ID to that process. The tracker keeps the last regular ID through a private window observation. It ignores window order after Chrome goes into the background.
2. With no eligible selection, use personal Chrome. A configured OpenClaw profile is eligible only after activation. Its process must still match at delivery. If that selection is already invalid when resolving the route, return to personal Chrome. Stop if the target changes during delivery.
3. When a regular window is confirmed, create a tab in that window. Otherwise use a standard URL event addressed to the verified process. Chrome chooses the window in that case. If the result of a send is uncertain, report it without retrying.

Chrome’s process marker is the target of the `SingletonLock` symlink under `~/Library/Application Support/Google/Chrome/`. The optional managed marker is under `~/.openclaw/browser/<profile>/user-data/`. These are browser implementation details. Recheck both the marker layout and Chrome’s scripting dictionary when compatibility changes. Do not enumerate profiles or use a debugging port.

The `completedSetup` and optional `managedProfile` preferences persist. The login item is managed by `SMAppService`. URL queues, active sessions and window numbers are ephemeral. Changes to targeting, prompts or storage also require a review of [security guidance](SECURITY.md) and [setup instructions](README.md).

## Verification

Run [`make check`](Makefile) on macOS. The [test script](scripts/test.sh) builds the two suites for the host architecture.

- [Routing and event tests](Tests/Run.swift) cover stale replies, reused IDs, managed opt-in, invalid URLs, missing access and ambiguous delivery. They compare Apple event structures against a fixed script addressed to the test process.
- [URL delivery](Tests/URLDelivery.swift) sends one synthetic URL to the test process and checks the exact string and count.
- The [build](scripts/build.sh) renders the [app icon](scripts/Icon.swift), compiles Swift and signs the local app ad hoc. The final checks verify the signature and run `--check`, which exits before initializing the app UI.
- [GitHub Actions](.github/workflows/ci.yml) runs the same checks on Apple silicon and Intel. [Run results](https://github.com/Prozqa/LinkFlow/actions/workflows/ci.yml) identify the exact revisions tested.

For interactive testing use a separate test account with disposable profiles. Verify a fresh launch, both default URL schemes, Automation denied and allowed, two regular profiles, a closed window, and a restart. Confirm managed routing stays off by default, then test explicit opt-in and opt-out with a trusted disposable browser. Check login registration separately and restore the prior default browser. Never automate this against a personal desktop.

## Delivery record

**0.1.0, build 1** is the initial source distribution. It includes the menu bar app, optional per-profile OpenClaw support, isolated tests, build scripts and an illustrated routing example with fictional windows.

- [Published source](https://github.com/Prozqa/LinkFlow/commit/b972d4303b99c8330239c232d1e88c0ae3a41367) under MIT. All 31 GitHub files and modes matched the reviewed local tree. A fresh export passed 405 assertions, one self-addressed URL delivery, property list checks, an arm64 build, signature verification and the metadata check.
- [GitHub Actions](https://github.com/Prozqa/LinkFlow/actions/runs/50944612023) passed the same checks on arm64 and x86_64 with Swift 6.3.3. [Both builds also passed](https://github.com/Prozqa/LinkFlow/actions/runs/50944734613) with the pinned checkout action updated to 7.0.1. This update changes only the GitHub workflow.

A source checkout and an ad hoc local build are separate from a distributed app. Interactive validation of this build, Developer ID signing and notarization remain outstanding. There is no packaged release or deployed website for this revision.
