import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum CatalogID: String, CaseIterable, Identifiable, Sendable {
    case bay = "AudioBook Bay", knaben = "Knaben", libre = "LibriVox"
    var id: String { rawValue }
    var shortName: String { self == .bay ? "ABB" : rawValue }
    var key: String { "search.enabled." + rawValue }
    func enabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey:key) == nil || defaults.bool(forKey:key)
    }
}

struct Page: Sendable {
    var items: [Candidate]
    var hasMore = false
}

struct SearchProvider: Sendable {
    let id: CatalogID
    let fetch: @Sendable (_ query: String, _ page: Int, _ authorOnly: Bool) async throws -> Page
    static let all: [Self] = [
        .init(id:.bay) { query,page,_ in
            let term = query.lowercased().encoded.replacingOccurrences(of:"%20", with:"+")
            let prefix = page == 0 ? "" : "/page/\(page+1)"
            guard let url = URL(string:Catalog.bay + prefix + "/?s=" + term) else { throw Problem("Invalid query.") }
            let html = String(decoding:try await Catalog.get(url),as:UTF8.self)
            let items = try Catalog.parseBay(html).map { Candidate(book:$0) }
            return Page(items:items,hasMore:html.contains("/page/\(page+2)/?"))
        },
        .init(id:.knaben) { query,page,_ in try await Knaben.search(query,page:page) },
        .init(id:.libre) { query,page,authorOnly in
            let size = 12
            let last = String(query.split(separator:" ").last ?? Substring(query))
            let fields = authorOnly ? ["author"] : ["title","author"]
            return try await withThrowingTaskGroup(of:Result<[Recording],Error>.self) { group in
                for field in fields {
                    group.addTask {
                        do {
                            let term = field == "author" ? last : query
                            let url = "https://librivox.org/api/feed/audiobooks/?\(field)=\(term.encoded)&format=json&extended=1&limit=\(size)&offset=\(page*size)"
                            guard let endpoint = URL(string:url) else { throw Problem("Invalid query.") }
                            let records = try Catalog.parseLibre(await Catalog.get(endpoint))
                            if field == "author" && !authorOnly && query != last {
                                let terms = Set(Discovery.words(query))
                                return .success(records.filter { terms.isSubset(of: Set(Discovery.words($0.author + " " + $0.title))) })
                            }
                            return .success(records)
                        } catch { return .failure(error) }
                    }
                }
                var response = Page(items:[])
                var success = false
                var issue: Error?
                for try await result in group {
                    switch result {
                    case .success(let records):
                        success = true
                        response.hasMore = response.hasMore || records.count == size
                        response.items += records.map { Candidate(book:$0) }
                    case .failure(let error): issue = error
                    }
                }
                if !success, let issue { throw issue }
                return response
            }
        }
    ]
}

struct Limited: LocalizedError {
    let until: Date
    var errorDescription: String? {
        let delay = until.timeIntervalSinceNow
        if delay > 86400 { return "Rate limited. Please try again later." }
        return "Rate limited. Retry in \(max(1,Int(ceil(delay)))) seconds."
    }
    static func delay(_ header: String?) -> TimeInterval {
        if let header, let value = Double(header), value.isFinite { return max(1,value) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let header, let date = formatter.date(from:header) { return max(1,date.timeIntervalSinceNow) }
        return 60
    }
}

actor Quota {
    static let shared = Quota()
    private var limits = [String:Date]()
    func check(_ host: String) throws {
        if let until = limits[host], until > Date() { throw Limited(until:until) }
    }
    func deferHost(_ host: String, retry: String?) -> Limited {
        let until = max(limits[host] ?? .distantPast,Date().addingTimeInterval(Limited.delay(retry)))
        limits[host] = until
        return Limited(until:until)
    }
}

enum Knaben {
    static let category = 1003000
    static let size = 30
    static func endpoint(_ query: String, page: Int, limit: Int = size) throws -> URL {
        guard !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              (1...300).contains(limit), (0...Int.max/limit).contains(page),
              let url = URL(string:"https://api.knaben.org/v2/search?q=\(query.encoded)&c=\(category)&s=\(limit)&f=\(page*limit)")
        else { throw Problem("Invalid Knaben search.") }
        // xxx, unsafe and dead are presence flags. Even adding '=false' opts in.
        return url
    }

    static func search(_ query: String, page: Int, limit: Int = size) async throws -> Page {
        let url = try endpoint(query,page:page,limit:limit)
        let data = try await Catalog.get(url,timeout:15,retries:0)
        try Task.checkCancellation()
        return try parse(data,page:page,limit:limit)
    }

    typealias Row = [String:Any]
    private static func number(_ value: Any?) -> Int? {
        if let value = value as? NSNumber { return Int(value.stringValue) }
        if let value = value as? String { return Int(value) }
        return nil
    }
    static func parse(_ data: Data, page: Int, limit: Int = size) throws -> Page {
        guard data.count <= 12_000_000, let root = (try? JSONSerialization.jsonObject(with:data)) as? Row,
              let hits = root["hits"] as? [Any], hits.count <= 300 else {
            throw Problem("Knaben returned an unreadable response.")
        }
        var malformed = 0
        var items = [Candidate]()
        for value in hits {
            guard let row = value as? Row, let raw = row["title"] as? String,
                  !raw.isEmpty, raw.utf8.count <= 2048 else { malformed += 1; continue }
            let categories = (row["categoryId"] as? [Any] ?? [row["categoryId"] as Any]).compactMap(number)
            guard categories.contains(category), !categories.contains(where:{ (5000000..<6000000).contains($0) }) else { continue }
            let flags = ["unsafe","xxx","adult","isUnsafe","isAdult","isXXX","nsfw","dead"]
            guard !flags.contains(where: { key in
                guard let v = row[key] else { return false }
                return ["1","yes","true"].contains(String(describing:v).lowercased())
            }) else { continue }
            let seeders = number(row["liveSeeders"]) ?? number(row["seeders"])
            if let seeders, seeders <= 0 { continue }
            let title = raw.plain.replacingOccurrences(of:"\\'",with:"'").replacingOccurrences(of:"_",with:" ")
            guard !title.isEmpty, title.range(of:#"(?i)\b(xxx|porn|nsfw)\b"#,options:.regularExpression) == nil else { continue }
            let hash = (row["hash"] as? String ?? "").lowercased()
            let validHash = hash.range(of:#"^[a-f0-9]{40}$"#,options:.regularExpression) != nil
            var item: Candidate?
            if let link = row["magnetUrl"] as? String, link.utf8.count <= 32768,
               let parsed = try? Candidate.pasted(link) {
                guard !validHash || parsed.id == "urn:btih:" + hash else { malformed += 1; continue }
                item = parsed
            } else if validHash {
                item = try? Candidate.pasted("magnet:?xt=urn:btih:" + hash + "&dn=" + title.encoded)
            }
            guard var candidate = item else { malformed += 1; continue }
            func text(_ key:String) -> String {
                String((row[key] as? String ?? "").prefix(256)).plain
            }
            let info = title + " " + String((row["description"] as? String ?? "").prefix(4096)).plain
            let evidence = info.replacingOccurrences(of:"_",with:" ")
            let format = (text("format") + " " + evidence).firstGroup(#"\b(m4b|mp3|m4a|aac|flac|wav|aiff)\b"#).uppercased()
            let bytes = number(row["bytes"]) ?? 0
            let length = bytes > 0 ? ByteCountFormatter.string(fromByteCount:Int64(bytes), countStyle:.binary) : ""
            var book = Recording(id:candidate.id,title:title,source:"Knaben",author:text("author"),
                                 narrator:text("narrator"),format:format,size:length)
            let tracker = text("tracker")
            book.origin = tracker.isEmpty ? text("cachedOrigin") : tracker
            book.seeds = seeders
            book.byteCount = bytes > 0 ? bytes : nil
            let lang = text("language")
            book.language = lang.isEmpty ? evidence.firstGroup(#"\b(English|French|Spanish|German|Italian|Russian|Dutch|Portuguese)\b"#) : lang
            book.bitrate = Int(evidence.firstGroup(#"\b(\d{2,3})\s*k(?:bps|b/s|b)\b"#))
            book.edition = evidence.firstGroup(#"\b(unabridged|abridged|complete|excerpt|sample)\b"#).lowercased()
            book.chaptered = evidence.range(of:#"(?i)\b(chapterized|chapterised|chaptered|embedded chapters|chapter markers|separate chapters|split by chapter)\b"#,options:.regularExpression) != nil
            book.audiobookASIN = evidence.firstGroup(#"\b(?:ASIN\s*[:#-]?\s*|audible\.com/pd/[^\s]*/)(B0[A-Z0-9]{8})\b"#).uppercased().nonblank
            candidate.book = book
            items.append(candidate)
        }
        if malformed > 0 && malformed == hits.count { throw Problem("Knaben returned no usable records.") }
        let total = root["total"] as? Row
        let count = number(total?["value"]) ?? number(root["total"])
        let more = hits.count == limit && (total?["relation"] as? String == "gte" || count.map { $0 > (page+1)*limit } ?? true)
        return Page(items:items,hasMore:more)
    }
}

struct SearchRequest: Sendable {
    let provider: SearchProvider
    let page: Int
}
struct ProviderReply: Sendable {
    let id: CatalogID
    let index: Int
    let result: Result<Page,Error>
}

enum Discovery {
    static func run(_ requests:[SearchRequest],query:String,authorOnly:Bool = false,
                    receive: @escaping @Sendable (ProviderReply) async -> Void) async {
        await withTaskGroup(of:ProviderReply.self) { group in
            for request in requests {
                group.addTask {
                    let result: Result<Page,Error>
                    do {
                        try Task.checkCancellation()
                        result = .success(try await request.provider.fetch(query,request.page,authorOnly))
                    } catch { result = .failure(error) }
                    return ProviderReply(id:request.provider.id,index:request.page,result:result)
                }
            }
            for await reply in group {
                guard !Task.isCancelled else { group.cancelAll(); return }
                await receive(reply)
            }
        }
    }

    static func words(_ text:String) -> [String] {
        text.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .split(whereSeparator:{ !$0.isLetter && !$0.isNumber }).map(String.init)
    }
    static func score(_ book:Recording,query:String) -> Int {
        let wanted = words(query)
        let title = words(book.title)
        let author = words(book.author)
        let tokens = Set(title + author)
        let matches = wanted.filter { tokens.contains($0) }.count
        var value = (matches * 180) / max(1,wanted.count)
        if title == wanted || author == wanted { value += 55 }
        else if matches == wanted.count { value += 35 }
        if ["english","en","eng"].contains(book.language?.lowercased() ?? "") || tokens.contains("english") { value += 16 }
        let hints = tokens.union([book.edition ?? ""])
        if hints.contains("unabridged") || hints.contains("complete") { value += 14 }
        if !hints.isDisjoint(with:["abridged","sample","excerpt","preview"]) { value -= 28 }
        let type = book.format.uppercased()
        if type == "M4B" { value += book.chaptered == true ? 20 : 9 }
        if type == "MP3" { value += book.chaptered == true || book.tracks.count > 1 ? 12 : 4 }
        value += min(8,max(0,book.bitrate ?? 0)/24)
        if let seeds = book.seeds { value += min(12,Int(log2(Double(max(1,seeds))))*2 + 2) }
        if !book.tracks.isEmpty { value += 8 }
        return value
    }

    // Bay search pages hide hashes. Use size and title only to decide which
    // details to check. Only confirmed matching identities are collapsed.
    static func possibleMatches(_ rows:[Candidate]) -> [Candidate] {
        let indexed = rows.filter { $0.book.byteCount != nil && $0.magnet != nil }
        guard !indexed.isEmpty else { return [] }
        return rows.filter { row in
            guard row.book.detail != nil, row.magnet == nil,
                  let parts = row.book.size.captures(#"([\d.]+)\s*([KMGT])i?B"#).first,
                  let quantity = Double(parts[1]), quantity > 0,
                  let power = ["K","M","G","T"].firstIndex(of:parts[2].uppercased()) else { return false }
            let title = Set(words(row.book.title).filter { $0.count > 2 })
            return indexed.contains { item in
                guard let bytes = item.book.byteCount else { return false }
                let similar = [1024.0,1000.0].contains {
                    abs(Double(bytes)/pow($0,Double(power+1)) - quantity) <= 0.015
                }
                return similar && !title.isDisjoint(with: words(item.book.title))
            }
        }
    }

    static func ranked(_ items:[Candidate],query:String,aliases:[String:String] = [:]) -> [Candidate] {
        // Different IDs can represent different performances of the same book.
        var unique = [String:(Candidate,Int)]()
        for item in items {
            let key = (aliases[item.id] ?? item.id).lowercased()
            let rank = score(item.book,query:query)
            if let found = unique[key], found.1 >= rank { continue }
            unique[key] = (item,rank)
        }
        return unique.values.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.id < $1.0.id
        }.map { $0.0 }
    }
}

extension Recording {
    var searchDetails: String {
        [language ?? "",edition?.capitalized ?? "",chaptered == true ? "Chaptered" : "",
         bitrate.map { "\($0) kbps" } ?? ""].filter { !$0.isEmpty }.joined(separator:" · ")
    }
}
