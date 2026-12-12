import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct Regression {
    static func main() async throws {
        let encoded = try Data(contentsOf:URL(fileURLWithPath:"Tests/Chapters.m4b.base64"))
        guard let fixture = Data(base64Encoded:encoded,options:.ignoreUnknownCharacters) else { fatalError("Bad fixture") }
        let chapters = ChapterList.parse(fixture)
        precondition(chapters.map { $0.start } == [0,10,25] && chapters[1].title == "Ascent")
        precondition(ChapterList.parse(fixture.prefix(3900)).isEmpty)
        print("PASS · M4B chpl parsing and truncation")
        let page = """
        <div class="postTitle"><h2><a href="/abss/example/">Example 2 - Author</a></h2></div>
        Format: <span>MP3</span> / File Size: <span>91</span> MBs<span class='postLink'>
        """
        let results = try Catalog.parseBay(page)
        let candidate = try Catalog.resolveHTML("<span class='narrator'>A &amp; B</span><td>Info Hash:</td><td>" + String(repeating:"a",count:40) + "</td>", results[0])
        precondition(candidate.book.narrator == "A & B" && results[0].size == "91 MB")
        precondition((try? Candidate.pasted("magnet:?xt=urn:btih:bad")) == nil)
        precondition((try? Catalog.parseBay("<h1>Database error</h1>")) == nil)
        let ready = """
        {"status":"downloaded","files":[{"id":1,"path":"/Disc 10/1.mp3","selected":1},
        {"id":2,"path":"/Disc 2/10.MP3","selected":1},{"id":3,"path":"/Disc 2/2.mp3","selected":1},
        {"id":4,"path":"/Disc 2/cover.jpg","selected":0}],"links":["ten","twoTen","twoTwo"]}
        """
        var stage = 0
        var issued = 0
        var rd = Debrid(token: "fixture",transport: { request in
            let url = request.url!
            let body = String(decoding:request.httpBody ?? Data(),as:UTF8.self)
            precondition(url.host == "api.real-debrid.com" && request.value(forHTTPHeaderField:"Authorization") == "Bearer fixture")
            var code = 200
            let json: String
            switch url.lastPathComponent {
            case "addMagnet":
                precondition(body.hasPrefix("magnet=magnet%3F") || body.hasPrefix("magnet=magnet%3A%3F"))
                code = 201
                json = #"{"id":"ABC"}"#
            case "addTorrent":
                precondition(request.httpMethod == "PUT" && body == "d4:info0:e")
                code = 201
                json = #"{"id":"FILE"}"#
            case "ABC" where url.path.contains("selectFiles"):
                precondition(body.removingPercentEncoding == "files=1,2,3")
                code = 204
                json = ""
            case "ABC":
                stage += 1
                switch stage {
                case 1: json = #"{"status":"magnet_conversion"}"#
                case 2: json = ready.replacingOccurrences(of:"downloaded",with:"waiting_files_selection")
                case 3: json = #"{"status":"downloading","progress":72}"#
                default: json = ready
                }
            case "link":
                precondition(body == "link=twoTwo")
                issued += 1
                json = "{\"download\":\"https://example.org/\(issued).mp3\"}"
            default: fatalError("Unexpected route")
            }
            return (Data(json.utf8), HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:nil)!)
        })
        rd.delay = 0
        var entry = Entry(book:candidate.book)
        let id = try await rd.submit(candidate)
        entry.book.torrentID = id
        let transfer = try await rd.prepare(id) { print($0) }
        let pairs = try transfer.ordered()
        precondition(pairs.map { $0.0.id } == ["3","2","1"])
        entry.book.tracks = pairs.map { $0.0 }
        let first = try await rd.unrestricted(pairs[0].1)
        entry.mark("2",35.5)
        entry.mark("3",15.125)
        let shelf = Shelf(url:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at:shelf.url) }
        try shelf.write([entry])
        let restored = try shelf.read()[0]
        precondition(restored.seconds == 15.125 && restored.positions["2"] == 35.5)
        let bookmarks = Bookmarks(url:shelf.url.appendingPathExtension("bookmarks"))
        defer { try? FileManager.default.removeItem(at:bookmarks.url) }
        let original = try bookmarks.read()
        precondition(original.isEmpty)
        _ = try bookmarks.toggle(candidate)
        let file = Candidate(book:Recording(id:"file-test",title:"Imported",source:"Files"),torrent:Data("example".utf8))
        _ = try bookmarks.toggle(file)
        try shelf.write([restored])
        let list = try bookmarks.read()
        precondition(list.count == 2 && list[0].torrent == file.torrent && list[1].magnet == candidate.magnet)
        _ = try bookmarks.toggle(candidate)
        let remaining = try bookmarks.read()
        let unchanged = try shelf.read()[0]
        precondition(remaining.count == 1 && remaining[0].id == file.id && unchanged.seconds == 15.125)
        print("PASS · legacy progress stays separate, bookmark imports survive reload and removal preserves progress")
        let refreshed = try await rd.prepare(id) { _ in }
        let second = try await rd.unrestricted(refreshed.ordered()[restored.index].1)
        precondition(first != second)
        let fileID = try await rd.submit(Candidate(book:entry.book,torrent: Data("d4:info0:e".utf8)))
        precondition(fileID == "FILE")
        print("PASS · magnet, file upload, polling, audio selection, numeric order, URL refresh and disk restore")
    }
}
