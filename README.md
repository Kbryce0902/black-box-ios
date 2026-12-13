# The Library

An independent SwiftUI audiobook player for iPhone. This branch contains the entire project. It has no runtime dependencies on other repos, a desktop, GitHub, or a self-hosted server.

## Getting started

1. Sign the unsigned IPA with your own iOS signer and install it. For a source build, open TheLibrary.xcodeproj in Xcode 27, select the same team and bundle ID used for the installed app, then run TheLibrary on your iPhone.
2. In Search, choose LibriVox, search for “Sleeper Awakes”, select the recording and press Play. No account is needed for this path.
3. For torrents, tap the account icon, open the Real-Debrid token link in Safari and paste your personal token into the secure field. Tap Verify and save. Keep the token out of chat, GitHub, screenshots and build settings.
4. Search AudioBook Bay or Knaben by title, author or keyword, check the recording details, then press Play. You can also choose Magnet or Import .torrent on the same screen. Only use material you have permission to access.

## Search providers

Tap the gear on Search to open Settings → Search Providers. All three are enabled by default. All sends the submitted text directly to each enabled service. Select a single provider before submitting if you prefer. You can still paste a magnet or import a torrent with every provider off. Test runs a sample query and reports the latest response, independently of your Real-Debrid account.

[Knaben v2](https://knaben.org/api/v2/) searches indexed release text in the audiobook category. Seed counts and edition details come from listings and can be incomplete. They cannot establish licensing or guarantee that Real-Debrid will return an audio file. Choose recordings you have permission to use. Searching or opening a result does not submit it to Real-Debrid.

## Bookmark metadata and covers

Open My Library and use the toolbar to switch between Grid and List. Select a book for details. Long-press it or use the pencil on the details page for Fix Match. Choose a result to set the displayed edition, or select Use cover only. Artwork changes save immediately. Save applies edited text. Restore Automatic Metadata removes the custom photo, selected match and edits for that bookmark and starts a fresh lookup.

Open the gear on Search for Metadata & Artwork. Automatic lookup and cover downloads start enabled. Existing bookmarks are handled in the background while the app runs. The queue resumes on reopening. Refresh Missing Metadata retries incomplete records and restores cleared cover downloads. Photos are stored separately. To use a different audiobook edition, enter the book ASIN in Fix Match.

The app sends title, author or identifiers directly to the selected services. Search results, magnets and Real-Debrid credentials are never forwarded as metadata payloads. Open Library and Audnexus need no account. Google Books is the preferred general source when a personal Books API key is saved in the iOS Keychain. This is optional. Restrict your key to the Books API and your installed iOS bundle. Google content is used online. Provider credits and links appear on details. You can report a metadata issue through Settings.

Use the live metadata probe from the repository root. It queries public metadata only. It does not request recordings or use a Google key.

~~~sh
swiftc Core/*.swift Tests/MetadataLive.swift -o /tmp/library-metadata
/tmp/library-metadata
~~~

## Appearance and navigation

Use the half-filled circle on Search or My Library to pick System, Light or Dark. The choice is saved on the phone. Back on a recording returns to your search results. Home clears the search and opens the start screen. The Player tab keeps playback accessible, even while a transfer is preparing. Tap the mini player to return, or use its X to stop playback and close it.

My Library contains only recordings you bookmark. Use the bookmark on a recording, in the player, or under Search → Listening History. You can save a recording before pressing Play. Bookmarked magnets and torrent metadata are kept locally so you can start them later. Removing a bookmark leaves playback and progress alone.

When updating from an earlier build, install over the app using the same signing identity and bundle ID to keep the app’s data. Earlier listening positions remain under Search → Listening History. Existing bookmarks stay in My Library.

## Collections and grouped links

Open a collection again from Search → Listening History after updating. If the selected files outnumber the links, choose the file you want from the player. The app requests only that file in a separate Real-Debrid transfer and saves its ID for later. Each additional file you play may add one transfer to your Real-Debrid account. The app leaves the original collection intact. Keep that transfer available for the playlist. Switch files through Chapters → Tracks.

When a service returns a usable link per selected file, playback follows the normal path. A torrent containing only archives, or an isolated file still returned as an archive or split into parts, requires another recording. No archive extraction runs on the phone.

## How it works

The app talks directly to AudioBook Bay, Knaben, LibriVox, the Internet Archive and Real-Debrid. It never joins a torrent swarm. Real-Debrid handles the transfer and returns playable links. Leave the app open while it prepares the initial link. Check a submitted transfer from Listening History or from My Library if bookmarked. A playable stream requires internet access, including when the screen is locked.

The Keychain holds the personal token on this device. Listening history, chapter positions, LibriVox URLs and Real-Debrid transfer IDs are saved in the app’s local Application Support folder. Expiring stream links are requested again as needed. Swipe left in the My Library list to remove a bookmark. The Real-Debrid transfer remains on your account. Disconnect removes the saved token. Removing the app can erase the local history.

## Verification

The GitHub Actions workflow builds an unsigned device IPA and runs an iOS 27 simulator playback and relaunch check. Simulator checks cover grouped file selection with simulated Real-Debrid responses and a local M4B, bookmarking, returning home during playback, chapter navigation, progress across launches and both appearance overrides. The streaming check tries live LibriVox and explicitly reports any fallback to a generated WAV. The short silent M4B test file has three embedded chapter markers. Simulator test hooks are excluded from release builds.

Run the deterministic API and storage tests with Swift 6.

~~~sh
swiftc Core/*.swift Tests/Regression.swift -o /tmp/library-regression
/tmp/library-regression
~~~

Run the external source probe separately because search results, mirrors and network availability change.

~~~sh
swiftc Core/*.swift Tests/ProvidersLive.swift -o /tmp/providers-live
/tmp/providers-live
swiftc Core/*.swift Tests/Live.swift -o /tmp/library-live
/tmp/library-live /tmp/sample.mp3
ffmpeg -v error -i /tmp/sample.mp3 -t 15 -f null -
~~~

See [HANDOFF.md](HANDOFF.md) for the verified scope. The [Real-Debrid REST reference](https://api.real-debrid.com/) describes the user, torrents and unrestrict endpoints.
