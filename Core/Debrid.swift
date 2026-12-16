import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Transfer: Decodable {
    struct File: Decodable {
        let id: Int
        let path: String
        let selected: Int
        let bytes: Int64?
        var name: String { (path as NSString).lastPathComponent }
        var track: Track {
            let label = (path as NSString).deletingPathExtension.split(separator:"/").suffix(2).joined(separator:" / ")
            return Track(id:String(id), title:label)
        }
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

    let hash: String?
    var selected: [File] { (files ?? []).filter { $0.selected == 1 } }

    // Keep the full playlist even if a single host link covers the entire pack.
    var audioFiles: [File] {
        let subset = selected.filter(\.audio)
        return (subset.isEmpty ? (files ?? []).filter(\.audio) : subset).sorted { a,b in
            let order = a.path.compare(b.path, options:[.numeric,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    func individualLink(for file: File) -> String? {
        // Preserve the service's original selection order when associating links.
        let chosen = selected
        guard let links, chosen.count == links.count,
              let pos = chosen.firstIndex(where:{ $0.id == file.id && $0.path == file.path }),
              !links[pos].isEmpty, !links[pos].containsArchiveSuffix else { return nil }
        return links[pos]
    }

    func match(_ wanted: File) throws -> File {
        let matches = (files ?? []).filter { $0.path == wanted.path && $0.audio &&
            ($0.bytes == nil || wanted.bytes == nil || $0.bytes == wanted.bytes) }
        guard matches.count == 1, let match = matches.first else {
            throw Problem("The requested audio file couldn’t be identified in the new transfer. Choose a different file.")
        }
        return match
    }
}

private extension String {
    var containsArchiveSuffix: Bool {
        let name = (URL(string:self)?.lastPathComponent ?? self).lowercased()
        return name.range(of:#"\.(rar|zip|7z|r[0-9]{2}|[0-9]{3})$"#,options:.regularExpression) != nil
    }
}

private struct ArchiveResponse: LocalizedError {
    var errorDescription: String? {
        "Real-Debrid returned an archive even for this individual file. Try another file or recording."
    }
}

private struct MissingTransfer: LocalizedError {
    var errorDescription: String? { "Real-Debrid couldn’t find this transfer. Try a new recording." }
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
        case 404: throw MissingTransfer()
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

    func prepare(_ id: String, only wanted: Transfer.File? = nil, report: @escaping (String) async -> Void) async throws -> Transfer {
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
                    let selection: String
                    if let wanted { selection = String(try info.match(wanted).id) }
                    else { selection = info.audioIDs }
                    guard !selection.isEmpty else { throw Problem("No playable audio. Compressed archives can’t be streamed.") }
                    _ = try await send("torrents/selectFiles/" + id.encoded, field: "files=" + selection.encoded)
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

    // A new selection is a separate RD transfer. Never change or remove
    // the original, and never submit the whole playlist in a retry loop.
    func playbackURL(parent: Transfer, parentID: String, file: Transfer.File,
                     source: Candidate, savedID: String?,
                     remember: (String) async -> Void,
                     report: @escaping (String) async -> Void) async throws -> URL {
        if savedID == nil, let direct = parent.individualLink(for:file) {
            do { return try await unrestricted(direct) }
            catch is ArchiveResponse { /* Try a new single-file selection below. */ }
        }
        if parent.selected.count == 1, parent.selected.first?.id == file.id {
            throw Problem("Real-Debrid returned an archive or split parts for this individual file. Choose another file or recording.")
        }
        var childID = savedID
        for _ in 0..<2 {
            try Task.checkCancellation()
            let reused = childID != nil
            if childID == nil {
                await report("Requesting only " + file.name)
                let selection: Candidate
                if source.magnet != nil || source.torrent != nil {
                    selection = source
                } else if let hash = parent.hash, hash.range(of:#"(?i)^[0-9a-f]{40}$"#,options:.regularExpression) != nil {
                    selection = try Candidate.pasted("magnet:?xt=urn:btih:" + hash)
                } else if source.book.id.hasPrefix("urn:btih:") {
                    selection = try Candidate.pasted("magnet:?xt=" + source.book.id)
                } else {
                    throw Problem("Reopen this recording from Search or import the original torrent to select a single file.")
                }
                let added = try await submit(selection)
                guard added != parentID else { throw Problem("Real-Debrid reused the grouped transfer. Try another recording.") }
                childID = added
                await remember(added)
            }
            guard let transferID = childID, transferID != parentID else { throw Problem("No separate transfer available.") }
            let single: Transfer
            do {
                single = try await prepare(transferID, only:file, report:report)
            } catch is MissingTransfer where reused {
                // A previously saved individual transfer was removed from RD.
                childID = nil
                continue
            }
            let matched = try single.match(file)
            guard single.selected.count == 1, let link = single.individualLink(for:matched) else {
                throw Problem("Real-Debrid didn’t provide one playable link for \(file.name). Choose another file or recording.")
            }
            return try await unrestricted(link)
        }
        throw Problem("The individual transfer is unavailable.")
    }

    func unrestricted(_ link: String) async throws -> URL {
        struct Link: Decodable { let download: String; let filename: String? }
        let result = try JSONDecoder().decode(Link.self, from: await send("unrestrict/link", field: "link=" + link.encoded))
        if result.filename?.containsArchiveSuffix == true || result.download.containsArchiveSuffix {
            throw ArchiveResponse()
        }
        guard let url = URL(string: result.download), url.scheme == "https", url.host != nil else {
            throw Problem("Real-Debrid returned an unusable stream.")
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
    var individualTransfers: [String:String]?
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
        // Progress is personal app data, not credentials. Keep it accessible
        // while locked after the user has unlocked the phone once.
        #if os(iOS)
        try JSONEncoder().encode(entries).write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        #else
        try JSONEncoder().encode(entries).write(to:url,options:.atomic)
        #endif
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
