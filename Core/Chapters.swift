import Foundation

struct Marker: Identifiable {
    let title: String
    let start: Double
    var id: Double { start }
}

// Some M4Bs carry Nero chapter lists that AVFoundation does not expose
// as localized chapter groups. Only accept a complete, bounded chpl box.
enum ChapterList {
    static func parse(_ data: Data) -> [Marker] {
        var start = data.startIndex
        let type = Data("chpl".utf8)
        while start < data.endIndex, let range = data.range(of:type,in:start..<data.endIndex) {
            start = range.upperBound
            guard range.lowerBound >= data.startIndex + 4, data.endIndex - start >= 5 else { continue }
            let size = data[(range.lowerBound-4)..<range.lowerBound].reduce(0) { $0*256 + Int($1) }
            guard size >= 13, size <= 70000, size - 8 <= data.endIndex - start else { continue }
            let end = start + size - 8
            let version = data[start]
            guard version <= 1 else { continue }
            var cursor = start + (version == 1 ? 8 : 4)
            guard cursor < end else { continue }
            let count = Int(data[cursor])
            cursor += 1
            var chapters = [Marker]()
            for n in 0..<count {
                guard end - cursor >= 9 else { break }
                let ticks = data[cursor..<(cursor+8)].reduce(UInt64.zero) { ($0 << 8) | UInt64($1) }
                let seconds = Double(ticks)/10_000_000
                let length = Int(data[cursor+8])
                cursor += 9
                guard seconds > (chapters.last?.start ?? -1), seconds < 31_536_000, length <= end - cursor else { break }
                let name = String(decoding:data[cursor..<(cursor+length)],as:UTF8.self)
                chapters.append(Marker(title:name.isEmpty ? "Chapter \(n+1)" : name,start:seconds))
                cursor += length
            }
            if chapters.count == count && count > 0 && cursor == end { return chapters }
        }
        return []
    }

    #if os(iOS)
    static func load(_ url: URL) async throws -> [Marker] {
        let limit = 1024 * 1024
        for tail in [false,true] {
            try Task.checkCancellation()
            let data: Data
            if url.isFileURL {
                let handle = try FileHandle(forReadingFrom:url)
                defer { try? handle.close() }
                if tail {
                    let end = try handle.seekToEnd()
                    guard end > UInt64(limit) else { return [] }
                    try handle.seek(toOffset:end-UInt64(limit))
                }
                data = try handle.read(upToCount:limit) ?? Data()
            } else {
                var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12)
                request.setValue(tail ? "bytes=-\(limit)" : "bytes=0-\(limit-1)",forHTTPHeaderField:"Range")
                let (stream,response) = try await URLSession.shared.bytes(for:request)
                guard (response as? HTTPURLResponse)?.statusCode == 206 else { return [] }
                var bytes = Data()
                bytes.reserveCapacity(limit)
                for try await byte in stream {
                    bytes.append(byte)
                    if bytes.count >= limit { break }
                }
                data = bytes
            }
            let result = parse(data)
            if !result.isEmpty { return result }
        }
        return []
    }
    #endif
}
