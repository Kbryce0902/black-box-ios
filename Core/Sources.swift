import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Track: Codable, Identifiable {
    var id: String
    var title: String
    var direct: URL? = nil
    var duration: Double? = nil
}

struct Recording: Codable, Identifiable {
    var id: String
    var title: String
    var source: String
    var author = ""
    var narrator = ""
    var format = ""
    var size = ""
    var detail: URL?
    var torrentID: String?
    var tracks = [Track]()
    var origin: String?
    var seeds: Int?
    var byteCount: Int?
    var language: String?
    var bitrate: Int?
    var edition: String?
    var chaptered: Bool?
    var audiobookASIN: String?
}

struct Candidate: Codable, Identifiable {
    var book: Recording
    var id: String { book.id }
    var magnet: String?
    var torrent: Data?

    static func pasted(_ text: String) throws -> Self {
        let uri = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: uri), parts.scheme?.lowercased() == "magnet",
              let items = parts.queryItems,
              let xt = items.compactMap({ $0.name.lowercased() == "xt" ? $0.value : nil })
                .first(where: { $0.range(of: #"(?i)^urn:btih:([a-f0-9]{40}|[a-z2-7]{32})$"#, options: .regularExpression) != nil })
        else { throw Problem("Paste a magnet with a valid BitTorrent info hash.") }
        let name = items.first { $0.name == "dn" }?.value?.replacingOccurrences(of: "+", with: " ")
        let title = name?.isEmpty == false ? name! : "Magnet " + String(xt.suffix(8))
        return Candidate(book: Recording(id: xt.lowercased(), title: title, source: "Magnet"), magnet: uri)
    }
}

extension String {
    func captures(_ pattern: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return re.matches(in: self, range: NSRange(startIndex..., in: self)).map { match in
            (0..<match.numberOfRanges).map { i in
                Range(match.range(at: i), in: self).map { String(self[$0]) } ?? ""
            }
        }
    }
    func firstGroup(_ pattern: String) -> String { captures(pattern).first?[1] ?? "" }
    var plain: String {
        var s = replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        for m in s.captures(#"&#(x?[0-9a-f]+);"#) {
            let hex = m[1].lowercased().hasPrefix("x")
            if let value = UInt32(hex ? String(m[1].dropFirst()) : m[1], radix: hex ? 16 : 10),
               let scalar = UnicodeScalar(value) { s = s.replacingOccurrences(of: m[0], with: String(scalar)) }
        }
        for (k,v) in [("&nbsp;"," "),("&quot;","\""),("&apos;","'"),("&lt;","<"),("&gt;",">"),("&amp;","&")] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var encoded: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
    }
}

enum Catalog {
    static let bay = "https://audiobookbay.lu"
    static func get(_ url: URL, timeout: TimeInterval = 20, retries: Int = 2) async throws -> Data {
        let host = url.host ?? ""
        for attempt in 0...retries {
            try Task.checkCancellation()
            try await Quota.shared.check(host)
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = timeout
            request.httpShouldHandleCookies = false
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return data }
            if code == 404 && url.host == "librivox.org" { return Data(#"{"books":[]}"#.utf8) }
            if code == 429 {
                let retry = (response as? HTTPURLResponse)?.value(forHTTPHeaderField:"Retry-After")
                throw await Quota.shared.deferHost(host,retry:retry)
            }
            guard attempt < retries, (500...504).contains(code) else { throw Problem("Source unavailable (HTTP \(code)).") }
            try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
        }
        throw Problem("Source unavailable.")
    }

    static func searchBay(_ query: String) async throws -> [Recording] {
        let q = query.lowercased().encoded.replacingOccurrences(of: "%20", with: "+")
        guard !q.isEmpty, let url = URL(string: bay + "/?s=" + q) else { throw Problem("Enter a title or author.") }
        return try parseBay(String(decoding: await get(url), as: UTF8.self))
    }

    static func parseBay(_ html: String) throws -> [Recording] {
        let blocks = html.captures(#"class=['"]postTitle['"]\s*>\s*<h2[^>]*>\s*<a[^>]*href=['"]([^'"]+)['"][^>]*>(.*?)</a>(.*?)(?=class=['"]postTitle|class=['"]postLink|$)"#)
        var seen = Set<String>()
        let books: [Recording] = blocks.compactMap { match in
            guard let page = URL(string: match[1], relativeTo: URL(string: bay))?.absoluteURL,
                  page.scheme == "https", page.host == "audiobookbay.lu", page.path.hasPrefix("/"),
                  seen.insert(page.path).inserted else { return nil }
            var pieces = match[2].plain.components(separatedBy: " - ")
            let author = pieces.count > 1 ? pieces.removeLast() : ""
            let body = match[3].plain
            return Recording(id: page.path, title: pieces.joined(separator: " - "), source: "AudioBook Bay",
                             author: author, format: body.firstGroup(#"Format:\s*([^\s/]+)"#),
                             size: body.firstGroup(#"File Size:\s*([\d.,]+\s*[KMGT]i?B)"#), detail: page,
                             language:body.firstGroup(#"Language:\s*([A-Za-z]+)"#),
                             bitrate:Int(body.firstGroup(#"Bitrate:\s*(\d+)"#)))
        }
        if books.isEmpty && html.range(of: "no posts|not found|no results|nothing found|sorry, but", options: [.regularExpression,.caseInsensitive]) == nil {
            throw Problem("AudioBook Bay returned an unreadable page. Try again or import a torrent.")
        }
        return books
    }

    static func resolve(_ book: Recording) async throws -> Candidate {
        guard let url = book.detail else { return Candidate(book: book) }
        return try resolveHTML(String(decoding: await get(url), as: UTF8.self), book)
    }

    static func resolveHTML(_ html: String, _ book: Recording) throws -> Candidate {
        var result = book
        func field(_ name: String, _ fallback: String) -> String {
            let entries = html.captures("class=['\"]" + name + "['\"][^>]*>(.*?)</span>").map { $0[1].plain }
            return entries.isEmpty ? fallback : entries.joined(separator: ", ")
        }
        result.author = field("author", book.author)
        result.narrator = field("narrator", book.narrator)
        result.format = field("format", book.format)
        let size = html.plain.firstGroup(#"Combined File Size:\s*([\d.,]+\s*[KMGT]i?B)"#)
        if !size.isEmpty { result.size = size }
        var uri = html.firstGroup(#"href=['"](magnet:\?[^'"]+)['"]"#).plain
        if uri.isEmpty {
            let hash = html.plain.firstGroup(#"Info Hash:\s*([a-f0-9]{40})\b"#)
            guard !hash.isEmpty else { throw Problem("No usable magnet on this page. Import a magnet or .torrent instead.") }
            uri = "magnet:?xt=urn:btih:" + hash + "&dn=" + result.title.encoded
            var trackers = Set<String>()
            for row in html.captures(#"<td[^>]*>\s*((?:https?|udp)://[^\s<]+/announce[^<\s]*)\s*</td>"#)
                where trackers.insert(row[1]).inserted {
                uri += "&tr=" + row[1].plain.encoded
            }
        }
        result.audiobookASIN = html.plain.firstGroup(#"\bASIN\s*[:#-]?\s*(B0[A-Z0-9]{8})\b"#).uppercased().nonblank
        result.id = try Candidate.pasted(uri).id
        return Candidate(book: result, magnet: uri)
    }

    static func libre(_ query: String, field: String = "title") async throws -> [Recording] {
        guard !query.isEmpty, let url = URL(string: "https://librivox.org/api/feed/audiobooks/?\(field)=\(query.encoded)&format=json&extended=1")
        else { throw Problem("Enter a title or author.") }
        return try parseLibre(await get(url))
    }

    static func parseLibre(_ data: Data) throws -> [Recording] {
        typealias Object = [String:Any]
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
              let books = root["books"] as? [Object] else { throw Problem("LibriVox returned an unreadable listing.") }
        func str(_ v: Any?) -> String { v as? String ?? (v as? NSNumber)?.stringValue ?? "" }
        return books.compactMap { b in
            let id = str(b["id"])
            let authors = (b["authors"] as? [Object] ?? []).map { (str($0["first_name"]) + " " + str($0["last_name"])).plain }
            var voices = [String]()
            let sections = (b["sections"] as? [Object] ?? []).sorted { (Int(str($0["section_number"])) ?? 0) < (Int(str($1["section_number"])) ?? 0) }
            let tracks: [Track] = sections.compactMap { s in
                for reader in s["readers"] as? [Object] ?? [] {
                    let name = str(reader["display_name"]).plain
                    if !name.isEmpty && !voices.contains(name) { voices.append(name) }
                }
                let path = str(s["listen_url"]).replacingOccurrences(of: "http://", with: "https://")
                    .replacingOccurrences(of: "https://www.archive.org/", with: "https://archive.org/")
                guard let url = URL(string: path), url.scheme == "https", url.host != nil else { return nil }
                return Track(id: str(s["id"]), title: str(s["title"]).plain, direct: url, duration: Double(str(s["playtime"])))
            }
            guard !id.isEmpty, !tracks.isEmpty else { return nil }
            return Recording(id: "lv-" + id, title: str(b["title"]).plain, source: "LibriVox", author: authors.joined(separator: ", "),
                             narrator: voices.joined(separator: ", "), format: "MP3", tracks: tracks, language:str(b["language"]))
        }
    }
}
