# The Library 0.3.0 · build 6

Use Personal Signer to sign and install over the existing app with the same team and installed bundle identifier. The unsigned target remains `com.kbryce.thelibrary`. Do not uninstall first. A changed signing identity can prevent access to the original container or Keychain.

## Implementation

- Search defaults to All. Under the gear → Search Providers, disable any catalog or run a sample connection test. Each provider receives submitted text directly. Searches run concurrently. Each has a page cursor, retry and status. Clearing or replacing a query cancels old requests and discards stale replies. Magnet and Files remain accessible.
- `Core/Discovery.swift` contains provider registration, parsing, pagination, scoring and identity resolution. `App/ProviderSettings.swift` contains the search model, preferences, status and result sections. To add a provider, register a CatalogID and SearchProvider returning a Page of Candidates. Keep identities stable across updates.
- [Knaben API v2](https://knaben.org/api/v2/) uses GET /v2/search with q, c=1003000, s=30 and f as a result offset. The app omits xxx, unsafe and dead inclusion flags, checks returned categories and safety fields, and discards invalid identities and reported zero-seed results. It uses a 15-second request timeout and host-specific HTTP 429 cooldowns. No credentials are sent to search providers.
- Repeated torrent hashes, Bay paths and LibriVox recording IDs collapse. Bay pages can hide hashes. The app checks up to three likely matches per batch using title overlap and size, merging only on verified identity. Opening another Bay recording also checks its identity. Distinct recordings remain available even if their titles match.
- Knaben releases use the existing magnet workflow. Play sends the selection to Real-Debrid. Downloading describes its remote transfer. The iPhone streams the resulting audio and may buffer it locally. LibriVox streams directly. Player, Keychain, progress, bookmarks and grouped file handling are unchanged from build 5. New metadata is optional.

## Verification

[Build and simulator run](https://github.com/Kbryce0902/black-box-ios/actions/runs/49154764522) · [Release source](https://github.com/Kbryce0902/black-box-ios/tree/79704c01a26e77f1e99d50ecb29d2b28b9009cd1)

- Live Swift checks returned two distinct five-result Knaben pages for “librivox” and 15 matches for “Jane Austen”. “Pride and Prejudice” returned 8 Knaben listings with 7 distinct hashes, 9 Bay listings and 1 LibriVox recording. Counts are snapshots.
- Live Bay title and author searches returned Wells results. The Sleeper Awakes resolved to a valid magnet. LibriVox returned 26 tracks. An HTTP 206 chapter response yielded 262,144 bytes and FFmpeg decoded 15 seconds.
- Regression tests covered malformed and unsafe entries, audiobook filters, pagination, duplicate identities and distinct narrators. Each provider timed out in turn while the other two succeeded. A separate local HTTP fixture verified explicit timeout, 429 Retry-After, cross-host isolation and recovery.
- A Knaben LibriVox listing captured from the live API passed through a simulated Real-Debrid transport, including exact magnet submission, numeric MP3 ordering, URL refresh, bookmarks and resume. Tests also covered file imports, grouped collections, stale transfers and archive rejection.
- A sample shelf and bookmark written by 0.2.1 were read with 0.3.0. The second track, 472.125-second position, embedded position, bookmark magnet and parent and individual transfer IDs survived. See README for repeatable checks.
- Xcode 27.1 packaged an unsigned arm64 iPhone app with background audio and the original bundle ID. The GitHub artifact digest, IPA ZIP integrity and device Info.plist passed inspection. The release binary contains the Knaben endpoint and excludes simulator test arguments.

Unsigned IPA SHA-256 is `92da85cfabdbdec1c58e77390b5d91c0157da1fc3f57c274b2c6efcd6c1cf557`.

## Simulator

- Reviewed light Search, dark My Library, unified results and Settings screenshots. The live Pride and Prejudice search showed 17 recordings. The three sample connection checks all showed Connected.
- The simulator exercises model and player calls programmatically. Screenshot capture showed a light Settings sheet when the test changed the appearance override and opened the sheet at the same time. Check the sheet after a manual theme switch on device.
- On iPhone 18 Pro Max with iOS 27.2, unified search found the live 26-track LibriVox recording of The Sleeper Awakes. AVPlayer played the stream, saved 15.125 seconds, restored that exact value after termination and advanced to 15.780 seconds. No local fallback was used for this stream.
- The Knaben fixture with simulated Real-Debrid and local M4B passed grouped file selection, second-volume playback and transfer reuse. Embedded chapter navigation, bookmark removal without losing history, returning Home during playback, relaunch and provider preferences passed. Both GitHub jobs succeeded.

## Limits and next checks

- Knaben searches indexed text. Dedicated author or narrator fields, language, complete editions, chapter organization and bitrate can be missing or inaccurate. Ranking uses available evidence. Playback checks actual chapter markers. Indexed results and seed counts cannot prove rights, safety or streamability. Use authorized material only.
- Unresolved Bay entries may remain separate when size or title evidence is missing. Different hashes and LibriVox IDs are retained to avoid hiding different performances. A future enhancement could cache confirmed identities across searches.
- No live Real-Debrid account or physical iPhone was used. Verify an in-place Personal Signer update, Keychain access, a permitted Knaben transfer, lock-screen controls and cellular playback on the device. Keep the parent transfer for grouped collections. Archives and split archive parts remain unsupported.
