# Contributing to LinkFlow

LinkFlow has a narrow job. A link from another app should reach the intended Chrome window once. Start with the [project guide](PROJECT.md) and [security boundaries](SECURITY.md).

## Reproduce a problem

Use disposable profiles and synthetic links. Describe which window you used, what the menu showed, whether Automation was enabled and what happened. Leave out personal browsing data. Use the private channel in [SECURITY.md](SECURITY.md) for possible security issues.

## Propose a change

1. Fork the repository and create a branch from `main`.
2. Keep the change focused. Include a regression test for routing or event changes.
3. Use `make format` with a toolchain that includes swift-format. Run `make check` on macOS and describe any checks you could not run.
4. Update the guide and user instructions for changes to permissions, supported browsers, routing or setup. Open a pull request with the observed result.

The automated suite must run without a browser, permission prompts, a default-browser change or a real URL delivery. Keep interactive checks in an isolated test account. Use explicit consent for any new permission or integration.

Contributions are covered by the repository’s [MIT license](LICENSE).
