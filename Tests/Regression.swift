import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct Regression {
    static func checkGroupedTransfer() async throws {
        let hash = String(repeating:"b",count:40)
        let files = (1...9).reversed().map { n in
            ["id":n,"path":"/Collection/Volume \(n).m4b","bytes":n*1000,"selected":1] as [String:Any]
        }
        func info(_ files:[[String:Any]],_ links:[String],_ status:String = "downloaded") throws -> Data {
            try JSONSerialization.data(withJSONObject:["hash":hash,"status":status,"files":files,"links":links])
        }
        let group = try JSONDecoder().decode(Transfer.self,from:info(files,["pack"]))
        let choice = group.audioFiles[3]
        precondition(choice.id == 4 && group.individualLink(for:choice) == nil)
        let oldBook = Recording(id:"file-old",title:"Test volumes",source:"Files",torrentID:"ROOT")
        let source = Candidate(book:oldBook)
        let old = try JSONDecoder().decode(Entry.self,from:JSONEncoder().encode(Entry(book:oldBook)))
        precondition(old.individualTransfers == nil)
        var submitted = 0, selected = 0, issued = 0
        var archive = false
        var stale = false
        var stored: String?
        var client = Debrid(token:"mock",transport:{ request in
            let url = request.url!
            let body = String(decoding:request.httpBody ?? Data(),as:UTF8.self).removingPercentEncoding!
            let reply: Data
            var code = 200
            switch url.path {
            case "/rest/1.0/torrents/addMagnet":
                precondition(body == "magnet=magnet:?xt=urn:btih:" + hash)
                submitted += 1
                code = 201
                reply = Data("{\"id\":\"CHILD\(submitted)\"}".utf8)
            case "/rest/1.0/torrents/selectFiles/CHILD\(submitted)":
                precondition(body == "files=104")
                selected += 1
                code = 204
                reply = Data()
            case "/rest/1.0/torrents/info/CHILD\(submitted)":
                if stale {
                    stale = false
                    code = 404
                    reply = Data()
                } else {
                    let ready = selected == submitted
                    let changed: [[String:Any]] = files.map { file in
                        var next = file
                        let n = file["id"] as! Int
                        next["id"] = n + 100
                        next["selected"] = (n == 4 && ready) ? 1 : 0
                        return next
                    }
                    reply = try info(changed,ready ? ["four"] : [],ready ? "downloaded" : "waiting_files_selection")
                }
            case "/rest/1.0/unrestrict/link":
                precondition(body == "link=four")
                issued += 1
                let name = archive ? "pack.part1.rar" : "Volume 4.m4b"
                reply = try JSONSerialization.data(withJSONObject:["filename":name,"download":"https://example.org/track\(issued)"])
            default: fatalError("Unexpected request \(url.path)")
            }
            return (reply,HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:nil)!)
        })
        client.delay = 0
        func openFile() async throws -> URL {
            try await client.playbackURL(parent:group,parentID:"ROOT",file:choice,source:source,savedID:stored,
                remember:{ stored = $0 }, report:{ _ in })
        }
        let first = try await openFile()
        let second = try await openFile()
        precondition(first != second && submitted == 1 && selected == 1 && stored == "CHILD1")
        stale = true
        _ = try await openFile()
        precondition(submitted == 2 && stored == "CHILD2" && selected == 2)
        archive = true
        do { _ = try await openFile(); fatalError("Archive passed to the player") }
        catch { precondition(error.localizedDescription.contains("archive")) }
        precondition(submitted == 2)
        let split = try JSONDecoder().decode(Transfer.self,from:info([files[0]],["part1","part2"]))
        do {
            _ = try await client.playbackURL(parent:split,parentID:"ROOT",file:split.audioFiles[0],source:source,
                savedID:nil,remember:{ _ in fatalError("Resubmitted split file") },report:{ _ in })
            fatalError("Unsafe split link")
        } catch { precondition(error.localizedDescription.contains("split")) }
        precondition((try? split.match(choice)) == nil)
        print("PASS · 9 files / 1 link, changed IDs, exact selection, reuse, stale recovery, archive and split rejection")
    }

    actor Replies {
        var values = [ProviderReply]()
        func add(_ reply:ProviderReply) { values.append(reply) }
    }

    static func discovery() async throws {
        let url = try Knaben.endpoint("A&B + C? #",page:2)
        let items = URLComponents(url:url,resolvingAgainstBaseURL:false)!.queryItems!
        precondition(Dictionary(uniqueKeysWithValues:items.map { ($0.name,$0.value!) }) ==
            ["q":"A&B + C? #","c":"1003000","s":"30","f":"60"])
        let hash = String(repeating:"a",count:40)
        let other = String(repeating:"b",count:40)
        let valid: Knaben.Row = ["categoryId":[1003000],"title":"Emma","hash":hash,
            "description":"English chapterized unabridged M4B 128 kbps","tracker":"Example",
            "bytes":104857600,"seeders":12,"narrator":"Voice A","author":"Jane Austen"]
        func changed(_ fields:Knaben.Row) -> Knaben.Row { valid.merging(fields) { _,b in b } }
        let records:[Any] = [changed(["categoryId":[1000000]]), changed(["categoryId":[1003000,5000000]]),
            changed(["unsafe":true]),changed(["adult":true]), changed(["seeders":0]), NSNull(),
            changed(["magnetUrl":"magnet:?xt=urn:btih:"+other]),changed(["hash":"broken"]),
            changed(["description":"abridged MP3","hash":other,"narrator":"Voice B"]),
            valid,changed(["hash":hash.uppercased(),"description":"sample","seeders":1])]
        let data = try JSONSerialization.data(withJSONObject:["hits":records,"total":["value":40]])
        let page = try Knaben.parse(data,page:0,limit:records.count)
        precondition(page.hasMore && page.items.count == 3)
        let result = Discovery.ranked(page.items,query:"Jane Austen")
        precondition(result.count == 2 && result[1].book.narrator == "Voice B")
        let best = result[0]
        precondition(best.book.origin == "Example" && best.id == "urn:btih:"+hash && best.book.chaptered == true)
        precondition(best.book.bitrate == 128 && best.book.format == "M4B" && best.book.seeds == 12)
        let bay = Candidate(book:Recording(id:"/emma",title:"Emma",source:"AudioBook Bay",size:"100 MB",detail:URL(string:Catalog.bay)))
        precondition(Discovery.possibleMatches(result+[bay]).count == 1)
        precondition(Discovery.ranked(result+[bay],query:"Emma",aliases:[bay.id:best.id]).count == 2)
        for input in ["{}", "bad", "{\"hits\":[{}]}"] {
            precondition((try? Knaben.parse(Data(input.utf8),page:0)) == nil)
        }
        let quota = Quota()
        _ = await quota.deferHost("limited",retry:"10")
        try await quota.check("other")
        do { try await quota.check("limited"); preconditionFailure() } catch is Limited {}
        let suite = "test."+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        precondition(CatalogID.allCases.allSatisfy { $0.enabled(in:defaults) })
        defaults.set(false,forKey:CatalogID.knaben.key)
        precondition(!CatalogID.knaben.enabled(in:UserDefaults(suiteName:suite)!) && CatalogID.bay.enabled(in:defaults))
        for failed in CatalogID.allCases {
            let replies = Replies()
            let slow = CatalogID.allCases.first { $0 != failed }!
            let requests = CatalogID.allCases.map { id in
                SearchRequest(provider:SearchProvider(id:id) { _,_,_ in
                    if id == failed { throw URLError(.timedOut) }
                    if id == slow { try await Task.sleep(nanoseconds:100_000_000) }
                    return page
                },page:0)
            }
            await Discovery.run(requests,query:"Emma") { response in await replies.add(response) }
            let values = await replies.values
            let healthy = values.filter { (try? $0.result.get()) != nil }
            precondition(values.count == 3 && healthy.count == 2 && healthy.last?.id == slow)
            precondition(!healthy.contains { $0.id == failed })
        }
        print("PASS · Knaben filters, pagination, ranking, identity, preferences, rate limits and three isolated provider failures")
    }

    static func metadataChecks() throws {
        let example = Recording(id:"example",title:"The Enemy - Charlie Higson [Unabridged] [MP3] [64kbps]",source:"Knaben")
        let q = BookQuery(example)
        precondition(q.title == "The Enemy" && q.author == "Charlie Higson")
        var test = example
        test.title = "The Enemy (The Enemy #1) [ASIN B0036IN93I] [Narrated by Paul Whitehouse] [2010] [456 MB].m4b"
        test.author = q.author
        let a = BookQuery(test)
        precondition(a.title == q.title && a.number == "1" && a.series == q.title && a.asin == "B0036IN93I")
        precondition(a.year == "2010" && a.narrator == "Paul Whitehouse")
        let primary = try Audnexus.parse(["title":q.title,"authors":[["name":q.author]],"asin":a.asin,"image":"https://m.media-amazon.com/art.jpg","narrators":[["name":a.narrator]],"runtimeLengthMin":90,"seriesPrimary":["name":"The Enemy","position":"1"]])
        let fallback = OpenBooks.parse(["key":"/works/OL13W","title":"The Enemy (The Enemy #1)","author_name":["Charles Higson"],"cover_i":123])!
        var wrong = primary
        wrong.author = "Lee Child"
        precondition(BookMatch.accepted([wrong,primary,fallback],a).map(\.ref) == [primary.ref,fallback.ref])
        wrong = primary; wrong.number = "2"
        precondition(BookMatch.accepted([wrong],a).isEmpty)
        wrong = primary; wrong.narrator = "Someone Else"
        precondition(BookMatch.accepted([wrong],a).isEmpty)
        var vague = q; vague.author = ""
        precondition(BookMatch.accepted([fallback],vague).isEmpty)
        let g = GoogleBooks.parse(["id":"vol","volumeInfo":["title":a.title,"authors":[a.author],"description":"A sample.","averageRating":4.2,"imageLinks":["thumbnail":"http://books.google.com/test"]]])!
        var n = Annotation(records:[primary,fallback])
        let d = BookDisplay(book:test,note:n,google:g)
        precondition(d.info.summary == "A sample." && d.info.narrator == a.narrator && d.info.duration == 5400)
        precondition(d.art.first == primary.covers.first && d.ratingSource == "Google Books")
        n.title = "My title"; n.author = "My author"; n.summary = "My notes"; n.custom = true
        let roundtrip = try JSONDecoder().decode(Annotation.self,from:JSONEncoder().encode(n))
        let updated = BookDisplay(book:test,note:roundtrip,google:g).info
        precondition(updated.title == n.title && updated.author == n.author && updated.summary == n.summary && roundtrip.custom)
        let old = #"[{"book":{"id":"id","source":"Knaben","title":"My book","author":"Author","size":"","format":"","narrator":"","tracks":[]}}]"#
        let restored = try JSONDecoder().decode([Candidate].self,from:Data(old.utf8))
        precondition(restored[0].book.audiobookASIN == nil)
        var b = restored[0].book
        b.tracks = [Track(id:"1",title:"Part one",duration:60),Track(id:"2",title:"Part two",duration:140)]
        var e = Entry(book:b)
        e.mark("2",40)
        let position = BookProgress(b,entry:e,total:5400)
        precondition(position.fraction == 0.5 && position.remaining == 100)
        precondition(!BookHTTP.allowedArt(URL(string:"https://example.com/unsafe")!))
        print("PASS · book normalization, ASIN, edition conflicts, uncertain match, provider merge, manual priority, old JSON and duration")
    }

    static func main() async throws {
        try metadataChecks()
        try await discovery()
        try await checkGroupedTransfer()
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
        let pairs = transfer.audioFiles.map { ($0.track, transfer.individualLink(for:$0)!) }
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
        let second = try await rd.unrestricted(refreshed.individualLink(for:refreshed.audioFiles[restored.index])!)
        precondition(first != second)
        let fileID = try await rd.submit(Candidate(book:entry.book,torrent: Data("d4:info0:e".utf8)))
        precondition(fileID == "FILE")
        print("PASS · magnet, file upload, polling, audio selection, numeric order, URL refresh and disk restore")
    }
}
