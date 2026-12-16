#if targetEnvironment(simulator) && DEBUG
import Foundation
import AVFoundation

extension Player {
    func simulatorCheck() async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--library-test") else { return }
        let target = URL.documentsDirectory.appendingPathComponent("verification.txt")
        func record(_ message: String) {
            try? message.write(to:target,atomically:true,encoding:.utf8)
        }
        func waitForPlayback() async throws {
            for _ in 0..<330 {
                if let failure { throw Problem(failure) }
                if ready && playing && elapsed > 0.25 { return }
                try await Task.sleep(nanoseconds:200_000_000)
            }
            throw Problem("Timed out · " + status)
        }
        do {
            if args.contains("--background-audio") {
                let url = URL.documentsDirectory.appendingPathComponent("sample.wav")
                let tracks = [Track(id:"1",title:"First chapter",direct:url), Track(id:"2",title:"Second chapter",direct:url)]
                let fixture = Candidate(book:Recording(id:"background-audio-test",title:"Background audio fixture",source:"LibriVox",tracks:tracks))
                start(fixture)
                try await waitForPlayback()
                guard backgroundAudioConfigured else { throw Problem("Background audio policy or session is incorrect") }
                goHome()
                sceneChanged(background:false,active:false)
                sceneChanged(background:true,active:false)
                let before = elapsed
                try await Task.sleep(nanoseconds:7_000_000_000)
                guard playing, ready, elapsed > before+4, failure == nil else { throw Problem("Playback stopped during background lifecycle") }
                // Crossing a chapter boundary should preserve the session and start the next track.
                seek(39)
                for _ in 0..<120 {
                    if current?.trackID == "2" && ready && playing && elapsed > 0.25 { break }
                    try await Task.sleep(nanoseconds:200_000_000)
                }
                guard current?.trackID == "2", ready, playing, backgroundAudioConfigured else { throw Problem("Background chapter transition failed: " + status) }
                sceneChanged(background:false,active:true)
                pause()
                guard !playing else { throw Problem("Pause failed") }
                play()
                try await Task.sleep(nanoseconds:1_500_000_000)
                guard playing, ready else { throw Problem("Resume failed") }
                closePlayer()
                record("PASS · playback policy, audio session, lifecycle callbacks, track transition, pause and resume")
                return
            }
            if args.contains("--collection") {
                let settings = CatalogSearch()
                settings.set(.knaben,enabled:false)
                guard !CatalogSearch().active.contains(.knaben), settings.active.count == 2 else {
                    throw Problem("Disabled provider did not persist")
                }
                settings.set(.knaben,enabled:true)
                guard CatalogSearch().active.count == 3 else { throw Problem("Enabled provider did not persist") }
                var selections = 0
                var requests = 0
                let parent = """
                {"status":"downloaded","hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                "files":[{"id":2,"path":"/Volume 2.m4b","selected":1},{"id":1,"path":"/Volume 1.m4b","selected":1}],
                "links":["group"]}
                """
                var stub = Debrid(token:"simulated",transport:{ request in
                    let url = request.url!
                    var code = 200
                    let json: String
                    switch url.path {
                    case "/rest/1.0/torrents/info/ROOT": json = parent
                    case "/rest/1.0/torrents/addMagnet":
                        requests += 1
                        code = 201
                        json = #"{"id":"SECOND"}"#
                    case "/rest/1.0/torrents/info/SECOND":
                        if selections == 0 {
                            json = #"{"status":"waiting_files_selection","files":[{"id":2,"path":"/Volume 2.m4b","selected":0}]}"#
                        } else {
                            json = #"{"status":"downloaded","files":[{"id":2,"path":"/Volume 2.m4b","selected":1}],"links":["second"]}"#
                        }
                    case "/rest/1.0/torrents/selectFiles/SECOND":
                        guard request.httpBody == Data("files=2".utf8) else { throw Problem("Wrong volume selected") }
                        selections += 1
                        code = 204
                        json = ""
                    case "/rest/1.0/unrestrict/link":
                        guard request.httpBody == Data("link=second".utf8) else { throw Problem("Wrong link opened") }
                        json = #"{"download":"https://example.org/two.m4b","filename":"Volume 2.m4b"}"#
                    default: throw Problem("Unexpected service call")
                    }
                    return (Data(json.utf8),HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:nil)!)
                })
                stub.delay = 0
                simulatedDebrid = stub
                simulatedAudio = URL.documentsDirectory.appendingPathComponent("chapters.m4b")
                let listing = #"{"hits":[{"categoryId":[1003000],"hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","title":"Volume set M4B","seeders":3}]}"#
                guard var fixture = try Knaben.parse(Data(listing.utf8),page:0).items.first else {
                    throw Problem("Missing Knaben sample")
                }
                fixture.book.torrentID = "ROOT"
                start(fixture)
                for _ in 0..<100 {
                    if choosingFile || failure != nil { break }
                    try await Task.sleep(nanoseconds:100_000_000)
                }
                guard choosingFile, current?.book.tracks.map(\.id) == ["1","2"], requests == 0 else {
                    throw Problem(failure ?? "Expected an audio file picker before submission")
                }
                jump(1)
                try await waitForPlayback()
                pause()
                guard current?.individualTransfers?["2"] == "SECOND", current?.book.torrentID == "ROOT" else {
                    throw Problem("Transfer identity lost")
                }
                closePlayer()
                start(fixture)
                try await waitForPlayback()
                guard requests == 1, selections == 1, current?.trackID == "2" else {
                    throw Problem("Duplicate transfer or wrong file after reopening")
                }
                pause()
                record("PASS · provider preferences, Knaben fixture, grouped picker, individual selection, AVPlayer and transfer reuse with simulated RD and local M4B")
                return
            }
            if args.contains("--appearance-test") {
                guard let entry = entries.first else { throw Problem("No history for appearance check") }
                UserDefaults.standard.set("light",forKey:"appearance")
                goHome()
                try await Task.sleep(nanoseconds:2_000_000_000)
                record("light")
                let signal = URL.documentsDirectory.appendingPathComponent("next-screen")
                for _ in 0..<150 {
                    if FileManager.default.fileExists(atPath:signal.path) { break }
                    try await Task.sleep(nanoseconds:200_000_000)
                }
                if !isBookmarked(entry.id) { toggleBookmark(Candidate(book:entry.book)) }
                UserDefaults.standard.set("dark",forKey:"appearance")
                tab = .library
                try await Task.sleep(nanoseconds:2_000_000_000)
                record("dark")
                return
            }
            if args.contains("--resume") {
                guard let entry = entries.first, abs(entry.seconds - 15.125) < 0.15 else {
                    throw Problem("Position did not survive app termination \(entries.first?.seconds ?? -1)")
                }
                if entry.id == "chapter-test" {
                    guard isBookmarked(entry.id) else { throw Problem("Lost bookmark on relaunch") }
                    toggleBookmark(Candidate(book:entry.book))
                    guard !isBookmarked(entry.id), entries.first?.seconds == entry.seconds else {
                        throw Problem("Removing a bookmark changed listening history")
                    }
                }
                start(Candidate(book:entry.book))
                try await waitForPlayback()
                try await Task.sleep(nanoseconds:1_300_000_000)
                pause()
                guard (15.35...22).contains(elapsed) else { throw Problem("AVPlayer resumed at \(elapsed)") }
                record("PASS · restored \(entry.seconds)s and advanced to \(elapsed)s after relaunch")
            } else {
                let candidate: Candidate
                if args.contains("--chapters") {
                    let track = Track(id:"m4b",title:"Fixture",direct:URL.documentsDirectory.appendingPathComponent("chapters.m4b"))
                    candidate = Candidate(book:Recording(id:"chapter-test",title:"Embedded chapters",source:"LibriVox",format:"M4B",tracks:[track]))
                } else if args.contains("--local") {
                    let url = URL.documentsDirectory.appendingPathComponent("sample.wav")
                    let track = Track(id:"1",title:"Test audio",direct:url)
                    candidate = Candidate(book:Recording(id:"test",title:"Local fixture",source:"LibriVox",tracks:[track]))
                } else {
                    let model = CatalogSearch()
                    model.begin("Sleeper Awakes",author:false)
                    for _ in 0..<250 {
                        if !model.busy.contains(.libre) { break }
                        try await Task.sleep(nanoseconds:100_000_000)
                    }
                    guard let book = model.rows.first(where:{ $0.id == "lv-1124" }) else {
                        throw Problem(model.failures[.libre] ?? "Recording missing from unified search")
                    }
                    candidate = book
                    model.clear()
                }
                start(candidate)
                try await waitForPlayback()
                guard tab == .player else { throw Problem("Play did not open the Player tab") }
                goHome()
                guard tab == .search, playing, current?.id == candidate.id else { throw Problem("Home interrupted playback") }
                tab = .player
                pause()
                if args.contains("--chapters") {
                    guard !isBookmarked(candidate.id) else { throw Problem("Playback auto-bookmarked a recording") }
                    toggleBookmark(candidate)
                    guard isBookmarked(candidate.id) else { throw Problem("Bookmark missing") }
                    for _ in 0..<50 {
                        if markers.count == 3 { break }
                        try await Task.sleep(nanoseconds:100_000_000)
                    }
                    guard markers.count == 3 else { throw Problem("Missing M4B chapter markers") }
                    advance(1)
                    try await Task.sleep(nanoseconds:600_000_000)
                    guard markerIndex == 1, abs(elapsed - 10) < 0.15 else { throw Problem("Chapter navigation failed") }
                }
                seek(15.125)
                try await Task.sleep(nanoseconds:2_000_000_000)
                save()
                guard abs(elapsed-15.125) < 0.15 else { throw Problem("Seek missed · \(elapsed)") }
                record("PASS · \(candidate.book.title), \(candidate.book.tracks.count) tracks, AVPlayer advanced and saved \(elapsed)s")
            }
        } catch { record("FAIL · " + error.localizedDescription) }
    }
}
#endif
