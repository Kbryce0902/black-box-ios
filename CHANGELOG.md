# The Library release notes

## 0.4.1 · build 8

- Explicit background continuation for the audiobook AVPlayer, including recordings with cover-art video tracks. Retain audio session and rate across scene changes.
- Protect listening-progress writes so they remain available after first unlock, and reduce periodic disk traffic while backgrounded.
- Added simulator checks for the audio session, background policy, lifecycle callbacks, chapter transitions and pause/resume. Actual locked-screen behavior inside Monolith remains a device test.

## 0.4.0 · build 7

- My Library now opens in a two-column cover grid. Use the toolbar to switch to a list. Your preference stays on this iPhone.
- Bookmarks trigger background lookups. Existing bookmarks are checked automatically. No new account is needed. Open Library works by title and author, Audnexus by audiobook ASIN, and Google Books with an optional API key.
- Open a bookmark to see its description, credits, series, rating source, duration and chapters where available. Play, resume or restart without changing the original source.
- Use Fix Match from the details page or a long press to search editions, choose artwork, import a photo or edit the displayed title, author and summary.
- Search → Settings → Metadata & Artwork controls providers, automatic downloads and refresh. Clearing downloaded covers preserves your photos and edits.
- Listening progress uses known track durations. When some lengths are missing, the library shows track-based progress and omits an unavailable remaining time.

Sign this update with the existing team and installed bundle ID. Install over the existing app to retain local data.

## 0.3.0 · build 6

- Added Knaben v2 audiobook search with adult and unsafe results excluded by default. The app also checks categories, reported safety flags and magnet identities on the device.
- Search now starts on All. Results appear as each enabled provider responds. Pick ABB, Knaben or LibriVox to narrow a search. Load more pages or retry an individual failed provider without losing other results.
- Added the gear on Search. Under Settings → Search Providers, enable or disable each catalog, check its latest status or run a sample query. Switches persist on this iPhone.
- Added recording details and ranking based on title and author matches, language, completeness, chapter and format hints, bitrate and reported availability. The recording preview shows the indexed source when known.
- Combined repeated torrent hashes and catalog IDs while retaining distinct editions. Where AudioBook Bay hides the hash, the app checks likely matches before merging.
- Kept the existing account, playback, collection picker, import options, bookmarks, listening history and appearance settings. No new account or home server is required.

Install over 0.2.1 using the same signing team and installed bundle ID. Keep the existing app installed during the update.

## 0.2.1 · build 5

Added per-file selection and transfer reuse for grouped Real-Debrid collections. Previously saved progress remains in Listening History.
