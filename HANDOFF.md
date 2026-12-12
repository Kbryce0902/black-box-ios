# The Library · v0.2.0 (4)

Branch thelibrary-ios. Keep the original bundle identifier com.kbryce.thelibrary and update over the installed app. Search and My Library have an appearance picker (System, Light, Dark). Player is a tab. Home returns to a clean search while audio continues. The X stops playback and keeps the position.

Legacy shelf.json remains listening history. Only explicit bookmarks write to bookmarks.json. Older recordings can be bookmarked from Search → Listening History. Bookmarking an import stores its magnet or torrent data locally so it can be submitted later.

## Verification

[Build 4 and simulator logs](https://github.com/Kbryce0902/black-box-ios/actions/runs/49030596319) passed. Verified the unsigned arm64 IPA, original bundle ID and background audio. IPA SHA-256 is `90517c7aaaf748bc2c5d3d5dace7c956c6609dfd331f1f024c4bf8042b2ec2ca`.

- Swift regression tests checked existing progress without bookmarks, saved magnet and torrent replay data, and removal without losing the position.
- iPhone 18 Pro Max simulator on iOS 27.2 verified that playback opens Player, Home preserves playback, playback alone leaves the book unbookmarked, an explicit bookmark survives relaunch and removal preserves the position. Both the M4B fixture and live LibriVox recording 1124 resumed from 15.125 seconds.
- Reviewed simulator screenshots of light Search and dark My Library. Tests drive app state directly. No automated UI taps, physical upgrade or live Real-Debrid transfer were tested for this build.

AudioBook Bay can return intermittent HTTP 500 errors. Manual imports remain accessible. See README.md for install and test instructions.
