# The Library · v0.1.0 (3)

Standalone SwiftUI app on the public `thelibrary-ios` branch. No PC, self-hosted server or AetherMedia code required. Sign [the unsigned device build](https://github.com/Kbryce0902/black-box-ios/actions/runs/48905393059/artifacts/16586436314) with your own iOS signer. The ZIP contains one IPA.

## Verified

- Xcode 27.1 compiled the arm64 device app and the simulator target. IPA identifier `com.kbryce.thelibrary`. SHA-256 of the extracted IPA is `c447b300deeee8078caed7f003df1571da2398a2139ced2c9c91b3390ee0788b`.
- Swift live probe matched The Sleeper Awakes by title and H G Wells by author on AudioBook Bay. The detail page supplied LibriVox, MP3, 453.37 MB and a BTIH. libtorrent accepted the reconstructed magnet and 10 trackers. No peer transfer was attempted.
- [Build 3 on the iPhone 18 Pro Max simulator, iOS 27.2](https://github.com/Kbryce0902/black-box-ios/actions/runs/48905393059) searched LibriVox for Sleeper Awakes, selected recording 1124, streamed the first of 26 tracks with AVPlayer, saved 15.125 seconds, terminated, reopened and advanced from 15.125 to 15.818 seconds. The test drives app logic, not UI taps.
- A missing M4B chapter list in build 2 led to a new fallback parser. Build 3 passed the three-marker test, jumped to chapter two at 10 seconds and restored 15.125 seconds on relaunch. The M4B was a local silent fixture. The parser also rejected a truncated copy.
- Mock responses exercised Real-Debrid magnet and file submission, audio filtering, polling, disc/track sorting, refreshed URLs and progress. These tests used no real token.

## Outstanding

- No live Real-Debrid account was used. Verify Keychain storage, transfer availability, link renewal and multi-file background playback on a real phone. Lock-screen controls, cellular handoff and Files picker also need device testing.
- AudioBook Bay sometimes returns HTTP 500. The app retries and keeps manual imports accessible. HTML changes may require a parser update. Search shows the first page. Bundled archives and split links are unsupported. The M4B fallback checks the first and last MiB on servers supporting byte ranges.
- On the phone, connect in Search and play the same LibriVox recording through AudioBook Bay. Lock the phone, skip 15 seconds and reopen from My Library. See README.md for test commands.
