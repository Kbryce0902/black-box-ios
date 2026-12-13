import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct LookupOptions: Sendable {
    var enabled:Set<BookProvider> = Set(BookProvider.allCases)
    var googleKey = ""
    var pictures = true
    var preferAudio = true
    var automatic = true
    var active:Set<BookProvider> {
        googleKey.isEmpty ? enabled.subtracting([.google]) : enabled
    }
}

actor BookHTTP {
    static let shared = BookHTTP()
    private var inFlight = [String:Task<Data,Error>]()
    private var next = [String:Date]()
    private var recent = [URL:(Date,Data)]()
    private let session:URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 40
        return URLSession(configuration:config)
    }()
    func read(_ url:URL, key:String = "", image:Bool = false) async throws -> Data {
        try Task.checkCancellation()
        let host = url.host?.lowercased() ?? ""
        guard url.scheme == "https", !host.isEmpty, !image || Self.allowedArt(url) else { throw Problem("Invalid artwork address.") }
        let token = url.absoluteString + "|" + key
        if let (until,data) = recent[url], until > Date() { return data }
        if let existing = inFlight[token] { return try await existing.value }
        let task = Task<Data,Error> {
            try await self.load(url,host:host,key:key,image:image)
        }
        inFlight[token] = task
        defer { inFlight[token] = nil }
        let result = try await task.value
        try Task.checkCancellation()
        return result
    }
    nonisolated static func allowedArt(_ url:URL) -> Bool {
        let h = url.host?.lowercased() ?? ""
        return url.scheme == "https" && ["covers.openlibrary.org","m.media-amazon.com","images-na.ssl-images-amazon.com","images-eu.ssl-images-amazon.com","books.google.com","books.googleusercontent.com","books.google.co.uk"].contains(h)
    }
    nonisolated static func googleArt(_ url:URL) -> Bool { url.host?.contains("google") == true }
    private func load(_ url:URL,host:String,key:String,image:Bool) async throws -> Data {
        let lane = host.hasSuffix("openlibrary.org") ? "openlibrary.org" : host
        let interval:TimeInterval = lane == "openlibrary.org" ? 1.15 : 0.5
        for attempt in 0...1 {
            try await Quota.shared.check(lane)
            let start = max(Date(), next[lane] ?? .distantPast)
            next[lane] = start.addingTimeInterval(interval)
            let wait = start.timeIntervalSinceNow
            if wait > 0 { try await Task.sleep(nanoseconds:UInt64(wait*1e9)) }
            try await Quota.shared.check(lane)
            var request = URLRequest(url:url)
            request.timeoutInterval = 18
            request.setValue("TheLibrary/0.4.0 (https://github.com/Kbryce0902/black-box-ios/issues)",forHTTPHeaderField:"User-Agent")
            if host == "www.googleapis.com", !key.isEmpty {
                request.setValue(key,forHTTPHeaderField:"X-Goog-Api-Key")
                request.setValue("com.kbryce.thelibrary",forHTTPHeaderField:"X-Ios-Bundle-Identifier")
            }
            do {
                let (data,reply) = try await session.data(for:request)
                guard let http = reply as? HTTPURLResponse else { throw Problem("Invalid response.") }
                let code = http.statusCode
                if code == 429 {
                    let delay = http.value(forHTTPHeaderField:"Retry-After") ?? http.value(forHTTPHeaderField:"X-RateLimit-Reset") ?? "90"
                    throw await Quota.shared.deferHost(lane,retry:delay)
                }
                if code >= 500 && attempt == 0 { try await Task.sleep(nanoseconds:2_000_000_000); continue }
                guard code == 200 else { throw Problem("HTTP \(code)") }
                guard !data.isEmpty, data.count < (image ? 18_000_000 : 5_000_000) else { throw Problem("Invalid response size.") }
                if !image && key.isEmpty && !host.contains("google") && data.count < 400_000 &&
                    !(http.value(forHTTPHeaderField:"Cache-Control") ?? "").contains("no-store") {
                    if recent.count >= 32 { recent.removeAll() }
                    recent[url] = (Date().addingTimeInterval(90),data)
                }
                return data
            } catch let e as URLError where attempt == 0 && [.timedOut,.networkConnectionLost].contains(e.code) {
                try await Task.sleep(nanoseconds:1_500_000_000)
            }
        }
        throw Problem("Please retry later.")
    }
}

typealias Fields = [String:Any]
extension Dictionary where Key == String, Value == Any {
    func str(_ name:String) -> String { (self[name] as? String ?? (self[name] as? NSNumber)?.stringValue ?? "").plain }
    func array(_ name:String) -> [Fields] { self[name] as? [Fields] ?? [] }
    func strings(_ name:String) -> [String] { self[name] as? [String] ?? [] }
    func field(_ name:String) -> Fields { self[name] as? Fields ?? [:] }
    func stars(_ name:String) -> Double? {
        guard let value = Double(str(name)), value > 0, value <= 5 else { return nil }
        return value
    }
}
func bookJSON(_ data:Data) throws -> Fields {
    guard let fields = try JSONSerialization.jsonObject(with:data) as? Fields else { throw Problem("Unreadable book information.") }
    return fields
}

protocol MetadataSource: Sendable {
    var provider:BookProvider { get }
    func search(_ query:BookQuery) async throws -> [BookInfo]
}

struct GoogleBooks: MetadataSource {
    let key:String
    let provider = BookProvider.google
    func search(_ q:BookQuery) async throws -> [BookInfo] {
        guard !key.isEmpty else { return [] }
        let terms = !q.isbn.isEmpty ? "isbn:"+q.isbn : "intitle:\"" + q.searchTitle + "\"" + (q.author.isEmpty ? "" : " inauthor:\""+q.author+"\"")
        guard let url = URL(string:"https://www.googleapis.com/books/v1/volumes?printType=books&maxResults=8&q="+terms.encoded) else { return [] }
        let data = try await BookHTTP.shared.read(url,key:key)
        let root = try bookJSON(data)
        guard root["items"] != nil || root.str("totalItems") == "0" else { throw Problem("Google Books returned an unreadable result.") }
        return root.array("items").compactMap(Self.parse)
    }
    static func parse(_ row:Fields) -> BookInfo? {
        let v = row.field("volumeInfo")
        let title = v.str("title")
        guard !row.str("id").isEmpty, !title.isEmpty else { return nil }
        var x = BookInfo(provider:.google,ref:row.str("id"),title:title,author:v.strings("authors").joined(separator:", "))
        x.subtitle = v.str("subtitle")
        x.published = v.str("publishedDate")
        x.language = v.str("language")
        x.genres = v.strings("categories")
        x.summary = v.str("description")
        x.rating = v.stars("averageRating")
        x.identifiers = v.array("industryIdentifiers").map { $0.str("identifier") }
        x.covers = ["extraLarge","large","medium","small","thumbnail","smallThumbnail"].compactMap {
            let address = v.field("imageLinks").str($0).replacingOccurrences(of:"http://",with:"https://")
            guard let url = URL(string:address), BookHTTP.allowedArt(url) else { return nil }
            return url
        }
        return x
    }
}

struct Audnexus: MetadataSource {
    let provider = BookProvider.audio
    func search(_ q:BookQuery) async throws -> [BookInfo] {
        guard q.asin.range(of:"^[A-Z0-9]{10}$",options:.regularExpression) != nil else { return [] }
        let base = "https://api.audnex.us/books/" + q.asin
        let data = try await BookHTTP.shared.read(URL(string:base)!)
        var x = try Self.parse(bookJSON(data))
        guard x.ref == q.asin else { throw Problem("Audiobook identifier mismatch.") }
        if let json = try? await BookHTTP.shared.read(URL(string:base+"/chapters")!),
           let chapters = try? bookJSON(json), chapters.str("asin") == q.asin {
            x.chapterNames = chapters.array("chapters").map { $0.str("title") }.filter { !$0.isEmpty }
        }
        return [x]
    }
    static func parse(_ v:Fields) throws -> BookInfo {
        guard !v.str("asin").isEmpty, !v.str("title").isEmpty else { throw Problem("No audiobook edition found.") }
        var x = BookInfo(provider:.audio,ref:v.str("asin"),title:v.str("title"),author:v.array("authors").map{$0.str("name")}.joined(separator:", "))
        x.narrator = v.array("narrators").map{$0.str("name")}.joined(separator:", ")
        x.subtitle = v.str("subtitle")
        x.edition = v.str("formatType").lowercased()
        x.language = v.str("language").lowercased()
        x.identifiers = [v.str("isbn")].filter { !$0.isEmpty }
        x.genres = v.array("genres").filter { $0.str("type") == "genre" }.map { $0.str("name") }
        x.published = String(v.str("releaseDate").prefix(10))
        x.series = v.field("seriesPrimary").str("name")
        x.number = v.field("seriesPrimary").str("position")
        x.rating = v.stars("rating") ?? v.field("ratings").stars("value")
        if let minutes = Double(v.str("runtimeLengthMin")), minutes > 0 && minutes < 1_000_000 { x.duration = minutes*60 }
        if let url = URL(string:v.str("image")),BookHTTP.allowedArt(url) { x.covers = [url] }
        x.summary = v.str("summary").nonblank ?? v.str("description")
        return x
    }
}

struct OpenBooks: MetadataSource {
    let provider = BookProvider.open
    func search(_ q:BookQuery) async throws -> [BookInfo] {
        let terms = !q.isbn.isEmpty ? "isbn="+q.isbn.encoded : "title="+q.searchTitle.encoded+(q.author.isEmpty ? "" : "&author="+q.author.encoded)
        let fields = "key,title,subtitle,author_name,cover_i,first_publish_year,language,isbn,ratings_average,id_amazon,series,subject"
        guard let url = URL(string:"https://openlibrary.org/search.json?"+terms+"&limit=8&lang=en&fields="+fields) else { return [] }
        let root = try bookJSON(await BookHTTP.shared.read(url))
        guard root["docs"] is [Fields] else { throw Problem("Open Library returned an unreadable result.") }
        return root.array("docs").compactMap(Self.parse)
    }
    static func cover(_ id:String) -> URL? {
        guard let n = Int(id), n > 0 else { return nil }
        return URL(string:"https://covers.openlibrary.org/b/id/\(n)-L.jpg?default=false")
    }
    static func parse(_ row:Fields) -> BookInfo? {
        let id = row.str("key").firstGroup(#"^/works/(OL\d+W)$"#)
        let parts = BookQuery.seriesParts(row.str("title"))
        guard !id.isEmpty, !parts.0.isEmpty else { return nil }
        var x = BookInfo(provider:.open,ref:id,title:parts.0,author:row.strings("author_name").reduce(into:[String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator:", "))
        x.subtitle = row.str("subtitle")
        x.series = parts.1
        x.number = parts.2
        x.published = row.str("first_publish_year")
        let languages = row.strings("language")
        x.language = languages.contains("eng") ? "eng" : languages.first ?? ""
        x.identifiers = row.strings("isbn")
        x.genres = Array(row.strings("subject").filter { !$0.contains(":") && $0.count < 50 }.prefix(3))
        x.rating = row.stars("ratings_average")
        if let url = cover(row.str("cover_i")) { x.covers = [url] }
        return x
    }
    static func detail(_ book:BookInfo) async throws -> BookInfo {
        guard book.provider == .open, book.ref.range(of:"^OL[0-9]+W$",options:.regularExpression) != nil else { return book }
        let url = URL(string:"https://openlibrary.org/works/"+book.ref+".json")!
        let row = try bookJSON(await BookHTTP.shared.read(url))
        guard row.str("key") == "/works/"+book.ref else { throw Problem("Work identifier mismatch.") }
        var x = book
        x.summary = row.str("description").nonblank ?? row.field("description").str("value")
        for n in (row["covers"] as? [Int] ?? []).prefix(5) {
            if let url = cover(String(n)), !x.covers.contains(url) { x.covers.append(url) }
        }
        if let s = row.array("series").first {
            let path = s.field("series").str("key")
            if path.range(of:#"^/series/OL\d+L$"#,options:.regularExpression) != nil,
               let data = try? await BookHTTP.shared.read(URL(string:"https://openlibrary.org"+path+".json")!),
               let info = try? bookJSON(data), !info.str("name").isEmpty {
                x.series = info.str("name")
                x.number = s.str("position")
            }
        }
        return x
    }
}

struct LookupResult: Sendable {
    var choices = [BookInfo]()
    var matches = [BookInfo]()
    var failures = [BookProvider:String]()
}

enum BookLookup {
    static func find(_ query:BookQuery,options:LookupOptions,manual:Bool = false) async -> LookupResult {
        let sources:[any MetadataSource] = [GoogleBooks(key:options.googleKey),Audnexus(),OpenBooks()]
        var result = LookupResult()
        await withTaskGroup(of:(BookProvider,Result<[BookInfo],Error>).self) { group in
            for source in sources where options.active.contains(source.provider) {
                group.addTask {
                    do { return (source.provider,.success(try await source.search(query))) }
                    catch { return (source.provider,.failure(error)) }
                }
            }
            for await (id,reply) in group {
                switch reply {
                case .success(let list): result.choices += list
                case .failure(let error): result.failures[id] = error.localizedDescription
                }
            }
        }
        var q = query
        if !Task.isCancelled, result.choices.isEmpty, options.active.contains(.open),
           result.failures[.open] == nil, !q.author.isEmpty, q.isbn.isEmpty {
            swap(&q.title,&q.author)
            if let list = try? await OpenBooks().search(q), !list.isEmpty { result.choices = list }
            else { q = query }
        }
        result.choices = BookMatch.rank(result.choices,q)
        guard !manual, !Task.isCancelled else { return result }
        var accepted = BookMatch.accepted(result.choices,q)
        if let index = accepted.firstIndex(where:{ $0.provider == .open }) {
            do {
                accepted[index] = try await OpenBooks.detail(accepted[index])
                if accepted[index].summary.isEmpty,
                   let other = accepted.dropFirst(index+1).first(where:{$0.provider == .open}),
                   let detailed = try? await OpenBooks.detail(other), !detailed.summary.isEmpty {
                    accepted[index] = detailed
                }
            } catch { result.failures[.open] = error.localizedDescription }
        }
        var ids = Set<BookProvider>()
        result.matches = accepted.filter { BookMatch.score($0,q) >= 80 && ids.insert($0.provider).inserted }
        return result
    }
}
