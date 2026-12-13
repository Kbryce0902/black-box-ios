import SwiftUI
import CryptoKit
import ImageIO
import UIKit

actor ArtFiles {
    static let shared = ArtFiles()
    private let files = FileManager.default
    private let folder = URL.applicationSupportDirectory.appendingPathComponent("BookArtwork",isDirectory:true)
    private let cache = NSCache<NSString,UIImage>()
    init() { cache.totalCostLimit = 32*1024*1024 }
    nonisolated static func key(_ value:String) -> String {
        SHA256.hash(data:Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    nonisolated static func customKey(_ id:String) -> String { "photo-" + key(id) }
    private func path(_ name:String) -> URL { folder.appendingPathComponent(name+".jpg") }
    func exists(_ name:String) -> Bool { files.fileExists(atPath:path(name).path) }
    func usage() -> Int64 {
        let list = (try? files.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.fileSizeKey])) ?? []
        return list.filter { !$0.lastPathComponent.hasPrefix("photo-") }.reduce(0) {
            $0 + Int64((try? $1.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        }
    }
    func prune(_ keep:Set<String>) {
        let list = (try? files.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? []
        for url in list where !url.lastPathComponent.hasPrefix("photo-") && !keep.contains(url.deletingPathExtension().lastPathComponent) {
            try? files.removeItem(at:url)
        }
        cache.removeAllObjects()
    }
    func removePhoto(_ id:String) {
        let name = Self.customKey(id)
        try? files.removeItem(at:path(name))
        cache.removeAllObjects()
    }
    private func scale(_ data:Data,pixels:Int) -> UIImage? {
        guard data.count <= 50_000_000,
              let src = CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceThumbnailMaxPixelSize:pixels,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceShouldCacheImmediately:true
              ] as CFDictionary), cg.width > 16, cg.height > 16 else { return nil }
        return UIImage(cgImage:cg)
    }
    func save(_ data:Data,as name:String) throws {
        guard let image = scale(data,pixels:2000), let output = image.jpegData(compressionQuality:0.93) else {
            throw Problem("Choose a readable cover image.")
        }
        try files.createDirectory(at:folder,withIntermediateDirectories:true)
        var url = path(name)
        try output.write(to:url,options:.atomic)
        if !name.hasPrefix("photo-") {
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try? url.setResourceValues(flags)
        }
        for pixels in [240,540,1200] { cache.removeObject(forKey:"\(name)-\(pixels)" as NSString) }
    }
    func download(_ url:URL) async throws -> String {
        let name = Self.key(url.absoluteString)
        if exists(name) { return name }
        let data = try await BookHTTP.shared.read(url,image:true)
        try Task.checkCancellation()
        try save(data,as:name)
        return name
    }
    func picture(_ name:String,pixels:Int) -> UIImage? {
        let token = "\(name)-\(pixels)" as NSString
        if let image = cache.object(forKey:token) { return image }
        guard let data = try? Data(contentsOf:path(name),options:.mappedIfSafe),let image = scale(data,pixels:pixels) else { return nil }
        cache.setObject(image,forKey:token,cost:Int(image.size.width*image.size.height*4))
        return image
    }
    func preview(_ url:URL,pixels:Int) async -> UIImage? {
        let key = Self.key(url.absoluteString)
        if let image = picture(key,pixels:pixels) { return image }
        guard let data = try? await BookHTTP.shared.read(url,image:true) else { return nil }
        return scale(data,pixels:pixels)
    }
}

actor NoteFiles {
    let path = URL.applicationSupportDirectory.appendingPathComponent("book-info-v1.json")
    private var last = 0
    func load() throws -> [String:Annotation] {
        guard FileManager.default.fileExists(atPath:path.path) else { return [:] }
        return try JSONDecoder().decode([String:Annotation].self,from:Data(contentsOf:path))
    }
    func save(_ values:[String:Annotation],revision:Int) throws {
        guard revision > last else { return }
        try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(values).write(to:path,options:.atomic)
        last = revision
    }
}

@MainActor final class MetadataStore: ObservableObject {
    @Published private(set) var notes = [String:Annotation]()
    @Published private(set) var google = [String:BookInfo]()
    @Published private(set) var working = Set<String>()
    @Published private(set) var loaded = false
    @Published var issue:String?
    @Published var status = [String:String]()
    @Published var usage:Int64 = 0
    @Published var version = 0
    @Published var options = LookupOptions()
    private let disk = NoteFiles()
    private var books = [String:Recording]()
    private var normalized = [String:BookQuery]()
    private var queue = [String]()
    private var forced = Set<String>()
    private var worker:Task<Void,Never>?
    private var retryTask:Task<Void,Never>?
    private var generation = UUID()
    private var revisions = [String:UUID]()
    private var writing = 0
    private var loading = false
    private var requestedGoogle = Set<String>()
    private let store = UserDefaults.standard
    init() {
        func enabled(_ key:String) -> Bool { store.object(forKey:key) == nil || store.bool(forKey:key) }
        options.enabled = Set(BookProvider.allCases.filter { enabled($0.key) })
        options.googleKey = Vault.token(books:true)
        options.automatic = enabled("metadata.auto")
        options.pictures = enabled("metadata.art")
        options.preferAudio = enabled("metadata.audioFirst")
    }
    func settingsChanged() {
        store.set(options.automatic,forKey:"metadata.auto")
        store.set(options.pictures,forKey:"metadata.art")
        store.set(options.preferAudio,forKey:"metadata.audioFirst")
        for p in BookProvider.allCases { store.set(options.enabled.contains(p),forKey:p.key) }
        cancel()
        if !options.active.contains(.google) { google.removeAll() }
        requestedGoogle.removeAll()
        if options.automatic { enqueue(Array(books.keys)) }
    }
    func display(_ book:Recording) -> BookDisplay {
        let query = normalized[book.id] ?? BookQuery(book)
        normalized[book.id] = query
        return BookDisplay(book:book,note:notes[book.id] ?? Annotation(),google:google[book.id],preferAudio:options.preferAudio,normalized:query)
    }
    func localArt(_ id:String) -> String? {
        guard let note = notes[id] else { return nil }
        if note.custom { return ArtFiles.customKey(id) }
        return note.cached
    }
    func sync(_ items:[Candidate]) async {
        books = Dictionary(items.map { ($0.id,$0.book) },uniquingKeysWith:{first,_ in first})
        normalized = normalized.filter { books[$0.key] != nil }
        if !loaded {
            guard !loading else { return }
            loading = true
            defer { loading = false }
            do { notes = try await disk.load(); loaded = true }
            catch { issue = "Couldn’t read saved book details. Your bookmarks and progress are separate."; return }
        }
        let removed = notes.keys.filter { books[$0] == nil && notes[$0]?.cached != nil }
        for id in removed {
            revisions[id] = UUID()
            notes[id]?.cached = nil
            if notes[id]?.edits == false { notes[id] = nil }
        }
        if !removed.isEmpty { persist() }
        resume()
        if worker == nil { await tidy() }
    }
    func resume() {
        guard loaded, options.automatic else { return }
        let due = books.keys.filter { id in
            guard let n = notes[id] else { return true }
            if let date = n.retry { return date <= Date() }
            if n.checked == nil { return true }
            if options.active.contains(.google) && !requestedGoogle.contains(id) &&
                (n.pinned == nil || n.pinned?.hasPrefix("Google Books|") == true) { return true }
            if n.pinned != nil { return n.cached == nil && !n.custom && !n.pausedArt && options.pictures && !n.records.isEmpty }
            return n.checked!.timeIntervalSinceNow < -30*86400 || (n.cached == nil && options.pictures && !n.custom && !n.pausedArt && n.records.contains { !$0.covers.isEmpty })
        }
        enqueue(Array(due))
        scheduleRetry()
    }
    private func scheduleRetry() {
        retryTask?.cancel()
        guard options.automatic,let date = books.keys.compactMap({notes[$0]?.retry}).filter({$0>Date()}).min() else { return }
        let delay = UInt64(max(1,min(date.timeIntervalSinceNow,86400))*1e9)
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds:delay)
            if !Task.isCancelled { self?.resume() }
        }
    }
    private func persist() {
        writing += 1
        let snapshot = notes, rev = writing
        Task {
            do { try await disk.save(snapshot,revision:rev) }
            catch { issue = "Couldn’t save book details. Check available storage." }
        }
    }
    private func cancel() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        retryTask?.cancel()
        working.removeAll()
        forced.removeAll()
        queue.removeAll()
    }
    func refresh(_ id:String? = nil,missing:Bool = false) {
        let ids = id.map { [$0] } ?? books.keys.filter { !missing || notes[$0]?.missing != false }
        for key in ids {
            if notes[key] != nil { notes[key]?.pausedArt = false }
        }
        enqueue(Array(ids),force:true)
    }
    private func enqueue(_ ids:[String],force:Bool = false) {
        guard loaded else { return }
        for id in ids where books[id] != nil && !working.contains(id) {
            queue.append(id)
            working.insert(id)
            if force { forced.insert(id) }
        }
        guard worker == nil,!queue.isEmpty else { return }
        let run = generation
        worker = Task {
            while generation == run,!queue.isEmpty,!Task.isCancelled {
                let id = queue.removeFirst()
                if let book = books[id] { await update(book,force:forced.remove(id) != nil,run:run) }
                guard generation == run else { return }
                working.remove(id)
            }
            if generation == run {
                worker = nil
                scheduleRetry()
                await tidy()
            }
        }
    }
    private func update(_ book:Recording,force:Bool,run:UUID) async {
        let id = book.id, start = revisions[book.id]
        var note = notes[id] ?? Annotation()
        let pinned = note.pinned
        let needGoogle = options.active.contains(.google) && !requestedGoogle.contains(id)
        let due = needGoogle || note.checked == nil || note.retry != nil || (note.checked?.timeIntervalSinceNow ?? 0) < -30*86400
        var failed = false
        if needGoogle { requestedGoogle.insert(id) }
        if (force || due) && pinned == nil {
            let result = await BookLookup.find(BookQuery(book),options:options)
            guard run == generation, start == revisions[id],books[id] != nil else { return }
            failed = !result.failures.isEmpty
            if let g = result.matches.first(where:{$0.provider == .google}) { google[id] = g }
            for match in result.matches where match.provider != .google {
                if let index = note.records.firstIndex(where:{$0.provider == match.provider}) {
                    let old = note.records[index]
                    if old.ref == match.ref && !old.summary.isEmpty && match.summary.isEmpty { continue }
                    note.records[index] = match
                } else { note.records.append(match) }
            }
            note.records.sort { $0.provider == .audio && $1.provider != .audio }
            note.checked = Date()
            if failed { status[id] = "Unavailable · " + result.failures.keys.map(\.rawValue).sorted().joined(separator:", ") }
            else { status[id] = note.records.isEmpty && google[id] == nil ? "No confident match. Try Fix Match." : nil }
        } else if let pinned, force || due {
            if let prior = note.records.first(where:{$0.id == pinned}),options.active.contains(prior.provider) {
                do {
                    var chosen = prior
                    if prior.provider == .open { chosen = try await OpenBooks.detail(prior) }
                    if prior.provider == .audio {
                        var q = BookQuery(book); q.asin = prior.ref
                        chosen = try await Audnexus().search(q).first ?? prior
                    }
                    note.records = [chosen]
                } catch { failed = true }
            } else if pinned.hasPrefix("Google Books|"),options.active.contains(.google) {
                do {
                    let ref = String(pinned.dropFirst("Google Books|".count))
                    let url = URL(string:"https://www.googleapis.com/books/v1/volumes/"+ref.encoded)!
                    let data = try await BookHTTP.shared.read(url,key:options.googleKey)
                    guard run == generation, start == revisions[id] else { return }
                    google[id] = try GoogleBooks.parse(bookJSON(data))
                } catch { failed = true }
            }
            note.checked = Date()
        }
        guard run == generation,start == revisions[id],books[id] != nil else { return }
        if let latest = notes[id] {
            note.title = latest.title; note.author = latest.author; note.summary = latest.summary
            note.custom = latest.custom
        }
        // Show text immediately. An interrupted image download resumes on next launch.
        notes[id] = note
        let display = BookDisplay(book:book,note:note,google:google[id],preferAudio:options.preferAudio)
        if options.pictures && !note.custom && !note.pausedArt {
            let urls = display.art.filter { url in
                if let fixed = note.cover, url.absoluteString != fixed { return false }
                return !BookHTTP.googleArt(url) && options.active.contains(url.host == "covers.openlibrary.org" ? .open : .audio)
            }
            var success = false
            for url in urls.prefix(3) {
                guard run == generation,start == revisions[id],!Task.isCancelled else { return }
                if let name = try? await ArtFiles.shared.download(url) {
                    note.cached = name
                    success = true
                    break
                }
            }
            if !urls.isEmpty && !success { failed = true }
        }
        guard run == generation, start == revisions[id],books[id] != nil else { return }
        note.retry = nil
        if failed {
            note.attempts = min(4,note.attempts+1)
            let delays:[TimeInterval] = [120,900,3600,86400]
            note.retry = Date().addingTimeInterval(delays[note.attempts-1])
        } else { note.attempts = 0 }
        // Preserve edits that arrived while waiting for network or disk I/O.
        if let updated = notes[id] {
            note.title = updated.title
            note.author = updated.author
            note.summary = updated.summary
            if updated.custom { note.custom = true; note.cached = nil }
        }
        notes[id] = note
        persist()
    }
    private func tidy() async {
        await ArtFiles.shared.prune(Set(notes.values.compactMap(\.cached)))
        usage = await ArtFiles.shared.usage()
    }
    func clearArtwork() async {
        cancel()
        for id in Array(notes.keys) {
            notes[id]?.cached = nil
            notes[id]?.pausedArt = true
        }
        version += 1
        persist()
        await tidy()
    }
    func edit(_ book:Recording,title:String,author:String,summary:String) {
        let d = display(book).info
        var n = notes[book.id] ?? Annotation()
        if title != d.title { n.title = title.neat.nonblank }
        if author != d.author { n.author = author.neat }
        if summary != d.summary { n.summary = summary.trimmingCharacters(in:.whitespacesAndNewlines) }
        notes[book.id] = n
        persist()
    }
    func choose(_ value:BookInfo,book:Recording) async {
        let id = book.id
        revisions[id] = UUID()
        let token = revisions[id]
        var result = value
        if value.provider == .open, let full = try? await OpenBooks.detail(value) { result = full }
        guard revisions[id] == token,books[id] != nil else { return }
        var n = notes[id] ?? Annotation()
        n.pinned = result.id
        n.title = nil; n.author = nil; n.summary = nil
        n.cover = nil; n.cached = nil; n.pausedArt = false
        n.checked = Date(); n.retry = nil
        n.records = result.provider == .google ? [] : [result]
        google[id] = result.provider == .google ? result : nil
        status[id] = nil
        notes[id] = n
        persist()
        if !n.custom && options.pictures, let url = result.covers.first, !BookHTTP.googleArt(url) {
            do { try await cover(url,book:book,manual:false) } catch { status[id] = "Cover unavailable. Try Refresh Metadata." }
        }
    }
    func cover(_ url:URL,book:Recording,manual:Bool = true) async throws {
        let id = book.id
        guard !BookHTTP.googleArt(url) else { throw Problem("Google artwork is available online for its selected edition.") }
        let name = try await ArtFiles.shared.download(url)
        guard books[id] != nil else { return }
        revisions[id] = UUID()
        var n = notes[id] ?? Annotation()
        if manual { n.cover = url.absoluteString }
        n.custom = false; n.cached = name; n.pausedArt = false
        notes[id] = n
        persist()
        await ArtFiles.shared.removePhoto(id)
        if worker == nil { await tidy() }
    }
    func photo(_ data:Data,id:String) async throws {
        try await ArtFiles.shared.save(data,as:ArtFiles.customKey(id))
        var n = notes[id] ?? Annotation()
        n.custom = true
        n.cached = nil
        notes[id] = n
        version += 1
        persist()
        if worker == nil { await tidy() }
    }
    func restore(_ id:String) async {
        revisions[id] = UUID()
        notes[id] = nil
        google[id] = nil
        status[id] = nil
        persist()
        await ArtFiles.shared.removePhoto(id)
        if working.contains(id) { cancel() }
        refresh(id)
        resume()
    }
}
