# The Library · v0.2.0 (4)

Branch thelibrary-ios. Keep the original bundle identifier com.kbryce.thelibrary and update over the installed app. Search and My Library have an appearance picker (System, Light, Dark). Player is a tab. Home returns to a clean search while audio continues. The X stops playback and keeps the position.

Legacy shelf.json remains listening history. Only explicit bookmarks write to bookmarks.json. Older recordings can be bookmarked from Search → Listening History. Bookmarking an import stores its magnet or torrent data locally so it can be submitted later.

Local Swift tests passed for bookmark isolation, old progress, import persistence and removal. Xcode build and simulator verification in progress.
