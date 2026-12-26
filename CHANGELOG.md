# Changelog

[Русский](CHANGELOG.ru.md)

## 2.2

- Added iOS 2.0+ (`armv6`) support, including classic dyld binding, compatibility layers, and iOS 2.1.1 UI rendering fixes.
- Optimized performance, caching, and memory usage for low-end devices.
- Sped up README loading with caching, parallel image loading, and faster parsing.
- Added link actions, a branch picker, retry alerts, and gist/file sharing.
- Redrew the skeuomorphic share icon and polished both minimalist and skeuomorphic styles on iOS 2 (dark/light cells, switches, search bar, Cancel button, rounded cards, and Issues UI).
- Fixed iOS 2.1.1 HTML table scrolling, sponsor image loading/proxying, Trending mirrors/gzip/parsing, Twemoji reactions, and WebThread/weak-reference crashes.

## 2.1

- Added support for iOS 3, a sidebar on iPad, and a choice of minimalist and skeuomorphic styles.
- Added a GitHub notifications inbox, GitHub Actions runs, and the ability to comment on, close, and reopen issues and pull requests.
- Profiles now show contribution graphs, profile READMEs and gists. Starred repositories can be searched, and weekly Trending is available offline.
- Added release comparisons, download history, and in-app update checks.
- Improved signed-out browsing through caching and fixed GitHub link redirection from Safari on iOS 8.
- Fixed the width of commits, pull requests, and repository README previews in the iPad detail pane.

## 1.1

First tagged release. GitHub Legacy is a native GitHub client for iOS 5–10, built for devices the official app no longer supports.

### iOS 5 support
- Runs natively on iOS 5.0 (iPhone 4S and other older devices), not just iOS 6+.
- Compatibility shims for iOS 6+-only APIs used by the interface: pull-to-refresh, attributed strings, modern table view cell registration.
- A custom pull-to-refresh control for iOS 5, since `UIRefreshControl` doesn't exist there.
- Fixes for iOS 5 `UIWebView` quirks: horizontal code scrolling in diffs, and a native sticky file header where `position: sticky` isn't supported.

### Opening github.com links from outside the app
- A companion Safari tweak redirects github.com links straight into GitHub Legacy, with an on/off switch in Settings.
- Works across iOS 5–10, including iOS 9 and later, without crashing Safari.
- On iOS 8, pressing Go or selecting a GitHub address in Safari opens it in GitHub Legacy when redirection is enabled.
- A `githublegacy://` URL scheme lets other apps deep-link straight into a user, repo, issue, pull request, commit, or release.

### Functionality
- Server-side search across Issues and pull requests, not just the current page.
- Clear messaging when a GitHub token is missing the scope needed to star or follow.
- Fixed "latest release" and specific release-tag links opening the release list instead of the release itself.

### Commit diffs
- Fixed the sticky file header becoming unresponsive, jumping, flickering, or losing its arrow animation when collapsing a file.
- Fixed a large unresponsive area on the left side of the screen after collapsing a file with an active sticky header.

### Stability
- Fixed a launch crash on iOS 7.1.2.
- Signal- and exception-safe crash logging used during development, later removed once the app was stable.

### Settings & UI
- Fixed inconsistent text weight in Settings on iOS 5/6.
- Fixed the sign-in prompt not fitting on one screen and not re-centering after rotating the device.
- Fixed the commit header staying dark after switching to light theme.
- Fixed the "Explore" back button label not updating right away after changing the app language.
