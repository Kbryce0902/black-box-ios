import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct Live {
    static func main() async {
        do { try await run() } catch { print(error.localizedDescription); exit(1) }
    }
    static func run() async throws {
        print("Title search"); let results = try await Catalog.searchBay("The Sleeper Awakes")
        print("Author search"); let authors = try await Catalog.searchBay("H G Wells")
        guard let book = results.first(where: { $0.title == "The Sleeper Awakes" && $0.author.contains("Wells") }),
              authors.contains(where: { $0.author.contains("Wells") }) else { throw Problem("No matching Wells title or author") }
        print("Detail"); let selected = try await Catalog.resolve(book)
        guard let magnet = selected.magnet, try Candidate.pasted(magnet).id == selected.id else { throw Problem("Resolution failed") }
        print("Bay title + author matched:", selected.book.title, selected.book.author, selected.book.narrator, selected.book.format, selected.book.size, magnet.components(separatedBy: "&tr=").count - 1, "trackers")
        let libre = try await Catalog.libre("Sleeper Awakes")
        guard let edition = libre.first(where: { $0.id == "lv-1124" }), let url = edition.tracks.first?.direct else { throw Problem("No LibriVox book") }
        print("LibriVox", edition.title, edition.tracks.count, url)
        var request = URLRequest(url: url)
        request.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
        let (bytes, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, [200,206].contains(http.statusCode), bytes.count > 32000 else { throw Problem("No playable data") }
        try bytes.prefix(262144).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        print("Audio HTTP",http.statusCode, bytes.count)
    }
}
