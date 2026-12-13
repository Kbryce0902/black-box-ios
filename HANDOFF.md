# The Library 0.4.0 · build 7 · development checkpoint

Base is 0.3.0, commit 0608d7a18a39868eda937ca1b23dd5b251d41905 on thelibrary-ios. Keep com.kbryce.thelibrary, bookmarks.json, shelf.json and the existing Real-Debrid Keychain service. Artwork and editable metadata live separately. No production secrets are in the project.

Reviewed Google Books public-data identification, terms, branding and caching, Audnexus ASIN endpoints and rate headers, Open Library search, works, covers and throttling. Keyless Google returned HTTP 429. Use an optional user-supplied Google key in a separate Keychain item. Open Library requires no account. Audnexus needs a book ASIN. Live requests succeeded for The Enemy, Gone and Project Hail Mary. Validation and release pending.

Checkpoint 2 · Normalization, confidence gates, provider requests, rate handling, editable sidecars, asynchronous migration and bounded ImageIO processing implemented. Captured six real ASIN responses and inspected edition covers. SwiftUI integration and simulator validation next.

Checkpoint 3 · Initial device build passed. Live Swift lookups matched all six named titles with known ASINs and returned chapters, narrator and artwork. Repeated author values in Open Library now collapse. Tests added for normalization, conflict rejection, manual precedence and time calculation. iOS migration and appearance run pending.

Checkpoint 4 · Release candidate passed playback and cache isolation. Screenshot timing initially captured the queue before work started. New test waits for lookup completion, terminates the app and checks downloaded covers from disk with automatic lookups disabled. General and ASIN probes plus injected failure checks passed. See Tests/MetadataLive.swift for a repeatable multi-provider probe.
