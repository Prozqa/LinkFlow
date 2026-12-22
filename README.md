<p align="center">
  <img src="docs/icon.png" width="100" height="100" alt="">
</p>
<h1 align="center">LinkFlow for macOS</h1>
<p align="center"><strong>Open links in the Chrome window you last used.</strong></p>
<p align="center">
  <a href="https://github.com/Prozqa/LinkFlow/actions/workflows/ci.yml"><img src="https://github.com/Prozqa/LinkFlow/actions/workflows/ci.yml/badge.svg" alt="macOS build and tests"></a>
  &nbsp; macOS 14.4+ · Swift · <a href="LICENSE">MIT</a>
</p>

You have a work profile and a personal profile open in Chrome. You switch to chat, click a project brief, and land in the wrong account. LinkFlow remembers the last regular Chrome window you used and opens the link there. Switch windows and the next link follows you.

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/still.png">
    <img src="docs/demo.gif" width="860" alt="Illustration of a chat link opening in Work, then a second link opening in Personal after you switch Chrome windows.">
  </picture>
</p>

LinkFlow lives in the menu bar and acts as your default browser for HTTP and HTTPS links. It works with apps that use the macOS default browser. In-app browsers and apps that open Chrome directly can bypass it.

## Get started

**Source build only.** You'll need macOS 14.4 or later, a recent Xcode Command Line Tools installation with Swift 6, and stable Google Chrome in `/Applications` or `~/Applications`. The build targets your Mac’s architecture. It uses Apple frameworks with no third-party packages.

```sh
git clone https://github.com/Prozqa/LinkFlow.git
cd LinkFlow
make check
open -R .build/LinkFlow.app
```

The last command reveals the locally built app in Finder. This is a development build with an ad hoc signature. There is no notarized download yet.

1. Drag **LinkFlow** into Applications and open it. Confirm the default browser change when prompted. You can also choose **Set as Default Browser…** from the link icon in the menu bar.
2. With a normal Chrome window open, choose **Check Chrome Access…** and allow Automation for Google Chrome. This lets LinkFlow distinguish windows, including windows in different profiles.
3. Select a Chrome window. Check that the link menu shows **Chrome · Window #…**. Switch to another app and open a harmless web link. Repeat with a different Chrome window.
4. Choose **Start at Login** if you want LinkFlow to remember your window as soon as you sign in.

## Where will a link go?

| What you see | What happens |
| --- | --- |
| **Chrome · Window #…** | LinkFlow asks Chrome to create a new tab in that regular window. |
| **Chrome · Automatic** | Chrome chooses the window. This also happens if access is missing, the window closed, or you switched too quickly to identify it. |
| **OpenClaw** | You opted in and selected the configured browser. An agent may see the link. |
| No remembered browser | LinkFlow uses ordinary Chrome and can launch it if needed. |

LinkFlow skips Incognito windows for exact targeting. A previous regular window can remain selected. When Chrome chooses the window, LinkFlow cannot guarantee a particular profile or privacy mode. Check the destination before opening sensitive links.

## Optional OpenClaw support

**Off by default.** Choose **Follow Visible OpenClaw**, review the warning and enter the name of one trusted local browser profile. Focus its visible Chrome window and check the menu before opening a link. Choose the same menu item again to turn this off.

> [!WARNING]
> An agent with access to that browser may see anything opened there, including sign-in and password-reset links. Software can bring a window to the front too. Leave this option off if you need to keep links away from agents.

LinkFlow recognizes the standard OpenClaw profile directory. It never starts OpenClaw or connects to a debugging port.

## Privacy and troubleshooting

- The window selection lives in memory and resets when LinkFlow quits. LinkFlow saves setup preferences, including the optional OpenClaw profile name. It does not record links, read tab titles or browsing history, or send analytics.
- **Wrong profile?** Check **System Settings → Privacy & Security → Automation → LinkFlow → Google Chrome**. Revisit the desired window and look for its number. Without Automation, Chrome picks the window.
- **No link arrived?** Check the system default web browser and open a regular window of stable Google Chrome. Other browsers, Chrome variants and arbitrary custom data directories are unsupported.
- **Want to switch back?** Set your previous browser in **System Settings → Desktop & Dock → Default web browser**. Turn off **Start at Login**, quit LinkFlow, then remove the app. You can revoke its Automation permission in System Settings.

## Contribute

Read the [project guide](PROJECT.md) for the routing logic and test coverage. See [Contributing](CONTRIBUTING.md) to propose a change, [open an issue](https://github.com/Prozqa/LinkFlow/issues/new/choose) for a bug, or [report a security problem privately](SECURITY.md).

Released under the [MIT license](LICENSE).
