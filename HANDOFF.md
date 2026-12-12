# The Library · build notes
Independent SwiftUI app. Source check in progress using The Sleeper Awakes by H. G. Wells. Use swiftc Core/*.swift Tests/Live.swift -o /tmp/live then /tmp/live /tmp/sample.mp3 to repeat. AudioBook Bay sometimes returns an HTTP 500 database error. No live Real-Debrid credentials are included.

Live Swift search succeeded after retries for The Sleeper Awakes / H G Wells, same result, valid BTIH and 10 trackers. LibriVox 1124 has 26 tracks. Received HTTP 206 and decoded 15 seconds with FFmpeg. Swift Core now includes transfer polling, link mapping and disk progress.

GitHub branch thelibrary-ios. Initial routine succeeded on macOS with Xcode 26.6. The full target is moving to the Xcode 27 image. Verify the simulator and IPA separately before release.
