# Security and privacy

Please [report a vulnerability privately](https://github.com/Prozqa/LinkFlow/security/advisories/new). Include the revision, macOS and Chrome versions, expected destination, actual destination and steps using synthetic data. Report sensitive routing failures here too.

Keep private links, session details, profile names, local paths and screenshots of real tabs out of all reports. Replace links with examples such as `https://example.invalid/test`.

## What to trust

LinkFlow can receive web links from any app that uses the system default browser. These links may contain secrets. Review the [routing code](Sources/Route.swift) and [delivery code](Sources/ChromeEvents.swift) before using a local build with private accounts.

- Automation permits controlling Chrome. LinkFlow uses it to inspect window IDs, modes and minimized state, restore or raise a window and create a tab. It does not request Accessibility, screen recording or a browser extension.
- The app reads Chrome’s process lock marker and verifies the running app’s identity. It assumes the current macOS account and its local files are trusted. A profile name or a foreground window alone cannot establish user intent.
- Exact targeting depends on a recent observation and an available regular window. If that fails, the selected Chrome process may choose the destination itself. This is a convenience feature. Keep accounts that require strict isolation in separate environments.
- Managed routing is opt-in. An agent may read a full URL or page in its browser. Focus can change without a mouse click. Disable **Follow Visible OpenClaw** before opening private links.
- LinkFlow holds pending URLs in memory. Chrome, the originating app, the operating system and the destination site have their own history and logging behavior.

The current distribution is source only. The local build script creates an ad hoc signature for development, which does not establish a publisher identity.
