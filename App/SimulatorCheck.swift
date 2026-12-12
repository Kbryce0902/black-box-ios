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
            if args.contains("--resume") {
                guard let entry = entries.first, abs(entry.seconds - 15.125) < 0.15 else {
                    throw Problem("Position did not survive app termination \(entries.first?.seconds ?? -1)")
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
                    let books = try await Catalog.libre("Sleeper Awakes")
                    guard let book = books.first(where:{ $0.id == "lv-1124" }) else { throw Problem("Recording missing") }
                    candidate = try await Catalog.resolve(book)
                }
                start(candidate)
                try await waitForPlayback()
                pause()
                if args.contains("--chapters") {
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
