# The Library 0.4.1 · build 8 · background-audio candidate

User reports audio stops a few seconds after locking the phone inside Monolith (iOS 27.2.1). The 0.4.0 IPA checksum matches the prior release and contains UIBackgroundModes audio; Monolith main also declares audio when composed. The crash/suspension cause is not confirmed without the device analytics report. Do not claim a missing permission. Preserve com.kbryce.thelibrary, original provider and source resolution code, all book/metadata/Keychain identities and guest container data.

Changes: explicitly use AVPlayer audiovisualBackgroundPlaybackPolicy continuesIfPossible; disable non-audio video tracks; restore the spoken-audio playback session when starting/resuming; persist progress on lock/background without pausing, with a slower background save interval and after-first-unlock file protection for shelf.json. No silent audio or indefinite task workaround. Lifecycle logging emits only state/rate, not URL or credentials. Simulator test exercises the app's callbacks, not an actual physical lock.

Device verification: import the new IPA into Monolith as Update (not separate copy); begin an existing bookmark, lock for at least 60 seconds, play/pause and seek via lock-screen controls, let a chapter change, unlock and confirm progress. If still stopping, collect the matching .ips crash or termination report from iOS Analytics Data for Monolith/LiveContainer/TheLibrary, plus whether Monolith returned to its library or TheLibrary simply paused. Do not clear or reinstall Monolith. If needed compare standalone in-place build with the hosted app.

---

# The Library 0.4.0 · build 7

Install over 0.3.0 with the same Personal Signer team and installed bundle ID. The unsigned bundle remains `com.kbryce.thelibrary`. Removing the existing app can erase its data.

## Architecture

- The player keeps recording IDs, bookmarks.json, shelf.json and the existing Real-Debrid Keychain service. A separate Keychain service holds an optional personal Google key. Metadata never supplies a stream, chapter seek offset or transfer ID. Playback uses the original recording.
- Core/BookMetadata.swift normalizes release text and scores identity, series, language, edition, narrator and date. A low score or conflicting evidence leaves the original listing available for Fix Match. Matching is heuristic. Different print records can share an author and title.
- Core/BookServices.swift implements the MetadataSource protocol. Requests overlap across providers, share in-flight work and respect per-host scheduling and HTTP 429 cooldowns. The app never probes other endpoints to evade a limit. Lookups do not send Real-Debrid secrets or torrent payloads.
- App/MetadataStore.swift reconciles the existing bookmark list asynchronously, one book at a time. Sidecar records in Application Support/book-info-v1.json are keyed by the existing recording ID. Relaunch resumes unfinished work. Transient failures back off. The queue runs while iOS lets the app execute. It does not require a daemon or server.
- BookArtwork contains downsampled downloaded files and separate photo- prefixed user covers. ImageIO sizes artwork for each view and NSCache limits decoded images. Downloaded covers can be pruned. Clear Artwork Cache preserves custom images, details, preferences and listening data. Refresh Missing Metadata restores downloaded artwork after clearing.
- App/Bookshelf.swift and App/BookEditor.swift present the grid, list, details, Fix Match and Settings. Explicit selections and user text outrank automatic updates. The restore action removes local overrides. Progress uses track durations where known, otherwise a track-based estimate. Remote chapter names are informational. Actual playback follows file order and embedded chapter markers.

## Provider behavior

- [Google Books](https://developers.google.com/books/docs/v1/using) is the preferred general source when a key is supplied in Settings. The public-data API documents project identification and project-specific quotas. The unauthenticated probe returned HTTP 429. No key ships in the app. Google content is online-only with attribution and source links. See the [Books terms](https://developers.google.com/books/terms), [branding](https://developers.google.com/books/branding) and [API terms](https://developers.google.com/terms).
- [Audnexus](https://audnex.us/) exposes book and chapter reads by ASIN. Public reads succeeded without a user account. Live responses included a 300-request rate-limit header and a reset interval. The client uses conservative spacing. Title-only search cannot identify an Audible edition. Enter an audiobook ASIN in Fix Match if it was missing from the source.
- [Open Library](https://openlibrary.org/developers/api) handles work searches, descriptions, available series links, ratings and [covers](https://openlibrary.org/dev/docs/api/covers) by cover ID. Requests share a lane spaced 1.15 seconds apart, below the public rate limit. No user login is needed.

## Live metadata checks

All six title-and-author searches without an ASIN or Google key returned matching Open Library works, summaries and artwork. Both the rectangular and square covers were inspected visually. The separate ASIN run returned the following edition details. Series values combine compatible sources.

| Book | ASIN supplied | Narrator | Series and position | Chapters |
| --- | --- | --- | --- | ---: |
| The Enemy | B0036IN93I | Paul Whitehouse | The Enemy 1 | 70 |
| Gone | B01M9C78A2 | Kyle McCarley | Gone 1 | 49 |
| I Am Number Four | B003WZ02WG | Neil Kaplan | The Lorien Legacies 1 | 37 |
| The Lightning Thief | B002V0JZOO | Jesse Bernstein | Percy Jackson and the Olympians 1 | 23 |
| The Hunger Games | B07HHH7L77 | Tatiana Maslany | The Hunger Games 1 | 33 |
| Project Hail Mary | B08G9PRS1K | Ray Porter | Standalone | 33 |

Open Library supplied order for The Enemy, The Lightning Thief and The Hunger Games without ASINs. The catalog credited Charles Higson for the first work. The app retained Charlie Higson from the recording. Automated checks compared returned data and summary presence. Publisher descriptions were not fact-checked line by line.

## Validation

- The 0.3.0 storage code wrote a fixture that 0.4.0 read unchanged, including a saved magnet, parent and per-file transfers, embedded progress, track two and 472.125 seconds.
- Swift regression checks covered release cleanup, ASIN recognition, narrator and volume conflicts, ambiguous records, merging, manual edits, old bookmark JSON and progress calculation. Prior tests covered search, imports, file selection, refreshed links and persistence.
- A separate injected-transport check combined a Google 429, malformed Audnexus JSON and a successful Open Library response. It verified concurrent deduplication, retry after a cover timeout and isolation of the Google request header. Successful Google parsing used a fixture.
- Live search returned eight Knaben hits with seven distinct hashes, nine AudioBook Bay listings and one LibriVox recording for Pride and Prejudice. Earlier LibriVox catalog attempts returned HTTP 522 while the other sources worked. A later repeat returned all three. Bay detail resolution and a 15-second FFmpeg decode of a public-domain LibriVox chapter passed.
- [GitHub Actions](https://github.com/Kbryce0902/black-box-ios/actions/runs/49170466903) compiled [release source](https://github.com/Kbryce0902/black-box-ios/tree/1c44103b87ed69d0eff06b27fad34dbff1ab1c95) with Xcode 27.1. Verified the artifact checksum, IPA ZIP structure, Info.plist, arm64 Mach-O, audio background mode, absence of signing profile and simulator automation flags, and presence of the new provider endpoints.

Unsigned IPA SHA-256 is `5402693c3af183acb6ed4e23b41d88f3af7ee4fca216d1d4614c48de7969e802`.

## iOS simulator results

Both jobs passed. The iPhone 18 Pro Max simulator on iOS 27.2 ran the following checks.

- Seeded four pre-update bookmark records. All four acquired live covers. Disabled automatic retrieval, terminated the app and verified that a fresh image reader loaded all four downloaded files. The simulator network remained enabled.
- Verified explicit match selection, editable text, a generated photo import, proportional thumbnailing and clearing downloaded artwork. Photo and manual text persisted. The four bookmarks and prior listening position stayed intact.
- Reviewed the populated light grid and details page, dark list and Fix Match, Settings, live search and placeholder state. Providers can return visually identical artwork under different IDs, so similar previews can appear.
- Streamed the 26-track LibriVox edition of The Sleeper Awakes with AVPlayer. The test saved 15.125 seconds, terminated the app and resumed from the same value. No WAV fallback was needed. Local M4B chapters, grouped selection, transfer reuse, bookmark behavior and Home during playback passed using simulated Real-Debrid responses.

## Limits and future checks

- Google Books is optional. No successful live Google request was tested without a personal API key. A keyless request reached a quota limit. The app does not work around it. Google content is excluded from persistent metadata and image caches. Other downloaded artwork remains local until cleared or pruned.
- Edition data depends on the source. A search listing can omit its ASIN, and an ASIN for one edition cannot prove the torrent contains that performance. Missing fields, noisy filenames, series bundles and similarly named titles can require Fix Match. Prioritize extending identifier detection and adding more multilingual matching fixtures.
- A real Personal Signer upgrade, Keychain persistence on the physical phone, the system Photos chooser, cellular and Bluetooth playback, lock-screen controls and an authenticated Real-Debrid session remain device checks. Simulator automation drives the same model and UI with test data. Custom artwork was imported through the image-processing path with generated image bytes.
- For a device smoke test, install in place. Check an existing bookmark and resume it. Open Fix Match, pick a photo and edit the summary. Reopen offline, clear the artwork cache, then check that edits and progress remain. Use Refresh Missing Metadata to refill downloaded covers.


## 0.4.1 delivery verification

The owner confirmed the lock-screen controls appear and disappear, reopening Monolith returns to its library, and no matching crash report was found. Verified the exact unsigned Monolith 1.0.3 package SHA-256 54c599f01bfb909a2dbd6b2b658cee1f2c851d1405d8c10f1f7ab83a1fb1bd77 declares audio and does not set UIApplicationExitsOnSuspend. No host changes were made.

[Device build 49778411232](https://github.com/Kbryce0902/black-box-ios/actions/runs/49778411232) used the standard Intel macOS runner and Xcode 26.6 because the Xcode 27 pool was queued. Catalog, transfers and progress checks passed. IPA compile and upload passed. The iOS 27 simulator playback job was still queued at delivery; actual hosted device behavior remains unverified. Artifact ZIP matched GitHub SHA-256 9376b5b553c7969aed1e27115e9d9f4d417eb1b58b77f0762e51fc12cb9413c7. IPA: 949653 bytes, unsigned arm64 iPhoneOS, Info.plist confirms 0.4.1/build 8, audio, and original bundle ID. SHA-256 263f0f4fda7f9b034a6bd89f65964bfa43f481e9ba53f9f372035d7af6a5bd38. Saved to TheLibrary! in ChatGPT Library.
