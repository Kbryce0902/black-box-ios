import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Transfer: Decodable {
    struct File: Decodable {
        let id: Int
        let path: String
        let selected: Int
        var audio: Bool {
            ["mp3","m4b","m4a","aac","wav","aiff","flac"].contains((path as NSString).pathExtension.lowercased())
            && !path.contains("/__MACOSX/") && !(path as NSString).lastPathComponent.hasPrefix("._")
        }
    }
    let status: String
    let progress: Double?
    let files: [File]?
    let links: [String]?
    let filename: String?
    var audioIDs: String { (files ?? []).filter(\.audio).map { String($0.id) }.joined(separator: ",") }

    func ordered() throws -> [(Track,String)] {
        let chosen = (files ?? []).filter { $0.selected == 1 }
        guard let links, !chosen.isEmpty, chosen.count == links.count else {
            throw Problem("Real-Debrid grouped or split these files. Choose a recording with individual audio links.")
        }
        // Link order corresponds to selected files, before numeric sorting.
        let pairs = zip(chosen, links).filter { $0.0.audio }.sorted { a,b in
            a.0.path.compare(b.0.path, options: [.numeric, .caseInsensitive], locale: Locale(identifier:"en_US_POSIX")) == .orderedAscending
        }
        guard !pairs.isEmpty else { throw Problem("This torrent contains no supported audio files.") }
        return pairs.map { file, link in
            (Track(id: String(file.id), title: (file.path as NSString).deletingPathExtension.split(separator: "/").suffix(2).joined(separator: " / ")), link)
        }
    }
}

struct Debrid {
    typealias Transport = (URLRequest) async throws -> (Data,URLResponse)
    let token: String
    var transport: Transport = { try await URLSession(configuration: .ephemeral).data(for: $0) }
    var delay: UInt64 = 4_000_000_000

    private func send(_ path: String, field: String? = nil, bytes: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard !token.isEmpty else { throw Problem("Connect your Real-Debrid account in Search.") }
        guard let url = URL(string: "https://api.real-debrid.com/rest/1.0/" + path) else { throw Problem("Invalid request.") }
        var r = URLRequest(url: url, timeoutInterval: 35)
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let field {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(field.utf8)
        } else if let bytes {
            r.httpMethod = "PUT"
            r.setValue("application/x-bittorrent", forHTTPHeaderField: "Content-Type")
            r.httpBody = bytes
        }
        let (data, response) = try await transport(r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return data
        case 401: throw Problem("Real-Debrid rejected the token. Reconnect in Search.")
        case 403: throw Problem("Real-Debrid denied access. Check premium status and file availability.")
        case 404: throw Problem("Real-Debrid couldn’t find this transfer. Reimport the recording.")
        case 429: throw Problem("Real-Debrid is rate limiting requests. Wait a minute and retry.")
        default:
            let info = try? JSONSerialization.jsonObject(with: data) as? [String:Any]
            let detail = (info?["error"] as? String)?.replacingOccurrences(of: "_", with: " ") ?? "Request failed"
            throw Problem("Real-Debrid (\(code)) · \(detail)")
        }
    }

    func account() async throws -> String {
        struct User: Decodable { let username: String; let type: String }
        let u = try JSONDecoder().decode(User.self, from: await send("user"))
        return u.username + " · " + u.type
    }

    func submit(_ item: Candidate) async throws -> String {
        struct Added: Decodable { let id: String }
        let response: Data
        if let magnet = item.magnet { response = try await send("torrents/addMagnet", field: "magnet=" + magnet.encoded) }
        else if let data = item.torrent { response = try await send("torrents/addTorrent", bytes: data) }
        else { throw Problem("Missing torrent. Try importing it again.") }
        return try JSONDecoder().decode(Added.self, from: response).id
    }

    func prepare(_ id: String, report: @escaping (String) async -> Void) async throws -> Transfer {
        var sentSelection = false
        for _ in 0..<225 {
            let payload = try await send("torrents/info/" + id.encoded)
            let info = try JSONDecoder().decode(Transfer.self, from: payload)
            let name = info.status.replacingOccurrences(of: "_", with: " ").capitalized
            await report(name + (info.progress.map { " · \(Int($0))%" } ?? ""))
            switch info.status {
            case "magnet_error","error","virus","dead": throw Problem("Real-Debrid stopped this torrent · " + name)
            case "waiting_files_selection":
                if !sentSelection {
                    guard !info.audioIDs.isEmpty else { throw Problem("No playable audio. Compressed archives can’t be streamed.") }
                    _ = try await send("torrents/selectFiles/" + id.encoded, field: "files=" + info.audioIDs.encoded)
                    sentSelection = true
                }
            case "downloaded":
                if info.links?.isEmpty == false { return info }
            default: break
            }
            try await Task.sleep(nanoseconds: delay)
        }
        throw Problem("Still preparing at Real-Debrid. Retry later to check this transfer.")
    }

    func unrestricted(_ link: String) async throws -> URL {
        struct Link: Decodable { let download: String; let filename: String? }
        let result = try JSONDecoder().decode(Link.self, from: await send("unrestrict/link", field: "link=" + link.encoded))
        guard let url = URL(string: result.download), url.scheme == "https", url.host != nil,
              !["rar","zip","7z"].contains(((result.filename ?? "") as NSString).pathExtension.lowercased()) else {
            throw Problem("Real-Debrid returned an archive or an unusable stream.")
        }
        return url
    }
}

struct Entry: Codable, Identifiable {
    var book: Recording
    var trackID = ""
    var positions: [String:Double] = [:]
    var embeddedPositions: [String:Double]? = nil
    var embeddedTitle: String?
    var finished = false
    var id: String { book.id }
    var index: Int { book.tracks.firstIndex { $0.id == trackID } ?? 0 }
    var seconds: Double { positions[trackID] ?? 0 }
    mutating func mark(_ id: String, _ seconds: Double) {
        guard seconds.isFinite && seconds >= 0 else { return }
        if trackID != id { embeddedTitle = nil }
        trackID = id
        positions[id] = seconds
        finished = false
    }
}

struct Shelf {
    let url: URL
    func read() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
    }
    func write(_ entries: [Entry]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}

// Progress remains in the original shelf.json. Only an explicit bookmark
// action writes here, including the source needed to play an unopened book.
struct Bookmarks {
    let url: URL
    func read() throws -> [Candidate] {
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        return try JSONDecoder().decode([Candidate].self, from:Data(contentsOf:url))
    }
    func toggle(_ item: Candidate) throws -> [Candidate] {
        var saved = try read()
        if saved.contains(where: { $0.id == item.id }) {
            saved.removeAll { $0.id == item.id }
        } else {
            saved.insert(item,at:0)
        }
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(saved).write(to:url,options:.atomic)
        return saved
    }
}
