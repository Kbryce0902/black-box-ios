# The Library

An independent SwiftUI audiobook player for iPhone. This branch contains the entire project. It has no runtime dependencies on other repos, a desktop, GitHub, or a self-hosted server.

## Getting started

1. Sign the unsigned IPA with your own iOS signer and install it. For a source build, open TheLibrary.xcodeproj in Xcode 27, select your team and a unique bundle ID, then run TheLibrary on your iPhone.
2. In Search, choose LibriVox, search for “Sleeper Awakes”, select the recording and press Play. No account is needed for this path.
3. For torrents, tap the account icon, open the Real-Debrid token link in Safari and paste your personal token into the secure field. Tap Verify and save. Keep the token out of chat, GitHub, screenshots and build settings.
4. Search AudioBook Bay by title or author, check the recording details, then press Play. You can also choose Magnet or Import .torrent on the same screen. Only use material you have permission to access.

## How it works

The app talks directly to AudioBook Bay, LibriVox, the Internet Archive and Real-Debrid. It never joins a torrent swarm. Real-Debrid handles the transfer and returns playable links. Leave the app open while it prepares the initial link. Previously submitted transfers can be checked again from My Library. A playable stream requires internet access, including when the screen is locked.

The Keychain holds the personal token on this device. Listening history, chapter positions, LibriVox URLs and Real-Debrid transfer IDs are saved in the app’s local Application Support folder. Expiring stream links are requested again as needed. Swipe left to remove a local entry. This leaves the transfer in the Real-Debrid account. Disconnect removes the saved token. Removing the app can erase the local history.

## Verification

The GitHub Actions workflow builds an unsigned device IPA and runs an iOS 27 simulator playback and relaunch check. The simulator tries live LibriVox first and explicitly reports any fallback to a generated WAV. The short silent M4B test file has three embedded chapter markers. Simulator test hooks are excluded from release builds.

Run the deterministic API and storage tests with Swift 6.

~~~sh
swiftc Core/*.swift Tests/Regression.swift -o /tmp/library-regression
/tmp/library-regression
~~~

Run the external source probe separately because search results, mirrors and network availability change.

~~~sh
swiftc Core/*.swift Tests/Live.swift -o /tmp/library-live
/tmp/library-live /tmp/sample.mp3
ffmpeg -v error -i /tmp/sample.mp3 -t 15 -f null -
~~~

See [HANDOFF.md](HANDOFF.md) for the verified scope. The [Real-Debrid REST reference](https://api.real-debrid.com/) describes the user, torrents and unrestrict endpoints.
