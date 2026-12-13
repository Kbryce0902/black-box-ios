# The Library · v0.2.1 (5)

Update over the installed app with the same signing identity and bundle ID. Open the collection from Search → Listening History. When individual links are missing, choose the file you want. Use Chapters → Tracks to switch files.

Build 4 rejected a mismatch between selected files and links. Build 5 preserves the original playlist and requests a separate transfer for each file as it is played. It matches by path and available size, persists individual transfer IDs and refreshes playback URLs. No original transfer is deleted. Keep the parent collection on Real-Debrid.

## Verification

[GitHub Actions](https://github.com/Kbryce0902/black-box-ios/actions/runs/49042942691) passed. Unsigned arm64 IPA SHA-256 is `ce63e86caebe1732fbfb343fd2a2ba150ee7239d508d12b6e10465066bd7ae2b`.

- Swift tests simulated nine files sharing one link, changed IDs, exact selection, link refresh, deleted transfer recovery, archive and split-file rejection.
- On the iPhone 18 Pro Max simulator running iOS 27.2, the app presented a two-file choice, requested volume two and played a local M4B fixture. Reopening reused the saved transfer. Real-Debrid responses were simulated. The test drove player logic directly.
- Live LibriVox playback, bookmarks, M4B chapters and position restoration passed.

## Remaining checks

The actual collection, live Real-Debrid account and physical upgrade were not tested here. If the source only contains an archive, the service reuses the grouped selection, or a single file still comes back as archive parts, try another recording. No archive extraction is implemented. See README.md for test commands.
