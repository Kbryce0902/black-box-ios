import Foundation

enum BookProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case google = "Google Books", audio = "Audnexus", open = "Open Library"
    var id: String { rawValue }
    var key: String { "metadata.provider." + rawValue }
}

extension String {
    func replacingRE(_ pattern:String, _ replacement:String = " ") -> String {
        replacingOccurrences(of:pattern,with:replacement,options:.regularExpression)
    }
    var neat: String {
        replacingRE(#"\s+"#).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"|–—-·_,")))
    }
    var keyWords: String { Discovery.words(self).joined(separator:" ") }
    var nonblank: String? { neat.isEmpty ? nil : self }
}

struct BookQuery: Sendable {
    var title:String
    var author:String
    var narrator:String
    var series:String
    var number:String
    var year:String
    var language:String
    var isbn:String
    var asin:String
    var edition:String
    static func clean(_ raw:String) -> String {
        raw.replacingRE(#"_+"#)
            .replacingRE(#"(?<=\p{L})\.(?=\p{L}{2,}\b)"#)
            .replacingRE(#"(?i)\b(?:https?://|www\.)\S+"#)
            .replacingRE(#"(?i)\b(?:ASIN|ISBN(?:-1[03])?)\s*[:#-]?\s*(?:B0[A-Z0-9]{8}|[0-9][\d -]{8,18}[\dX])\b"#)
            .replacingRE(#"(?i)\bB0[A-Z0-9]{8}\b"#)
            .replacingRE(#"(?i)\b(?:\d+(?:[.,]\d+)?\s*(?:k(?:bit/s|bps|b/s|bs|hz)|[kmgt]i?b|bits?)|unabridged|abridged|audiobooks?|m4[ab]|mp3|flac|aac|opus|ogg|wav|aax|vbr|cbr|stereo|mono|rip|retail|web[- ]?dl|torrent|download|audiobookbay|libriVox|rartv|rargb|rarbg|yify|eztv|abb|english)\b"#)
            .replacingRE(#"(?i)[\[\(](?:upload(?:ed)? by|rip(?:ped)? by|group|release|encoded by)[^\]\)]*[\]\)]"#)
            .replacingRE(#"(?i)\b(?:narrated by|read by|narrator:)\s*[^\]\[\(\)|;]+"#)
            .replacingRE(#"[\[(]\s*(?:19\d\d|20\d\d)?\s*[\])]"#)
            .replacingRE(#"\[[A-Z0-9_-]{3,}\]\s*$"#)
            .replacingRE(#"[_|]+"#).replacingRE(#"(?<=\p{L})\.(?=\p{L}{2,}\b)"#)
            .replacingRE(#"\s*[\[(][\s/,.+-]*[\])]"#)
            .replacingRE(#"\s*[./-]+\s*$"#,"").neat
    }
    init(_ book:Recording) {
        let raw = book.title + " " + book.author
        let refs = raw + " " + book.tracks.prefix(4).map(\.title).joined(separator:" ")
        asin = book.audiobookASIN ?? refs.firstGroup(#"\b(B0[A-Z0-9]{8})\b"#).uppercased()
        if asin.isEmpty { asin = refs.firstGroup(#"\bASIN\s*[:#-]?\s*([A-Z0-9]{10})\b"#).uppercased() }
        isbn = refs.firstGroup(#"\b(?:ISBN(?:-1[03])?\s*[:#-]?\s*)?((?:97[89][ -]?)?(?:[0-9][ -]?){9}[0-9X])\b"#).replacingRE("[ -]","")
        narrator = book.narrator.nonblank ?? raw.firstGroup(#"\b(?:read by|narrated by|narrator:)\s*([^\[\]\(\)|;]+)"#).neat
        year = raw.firstGroup(#"[\[(]((?:19|20)\d\d)[\])]"#)
        language = book.language?.keyWords ?? ""
        edition = book.edition ?? raw.firstGroup(#"\b(unabridged|abridged)\b"#).lowercased()
        let normalized = Self.clean(book.title).replacingRE(#"\s+[—–]\s+"#," - ")
        title = normalized
        author = Self.clean(book.author)
        let pieces = normalized.components(separatedBy:" - ")
        if pieces.count > 1, let last = pieces.last, last.keyWords == author.keyWords && !author.isEmpty {
            title = pieces.dropLast().joined(separator:" - ")
        } else if author.isEmpty {
            let by = normalized.captures(#"^(.+?)\s+by\s+(.+)$"#).first
            if let by { title = by[1].neat; author = by[2].neat }
            else if pieces.count == 2 && pieces[1].range(of:#"(?i)\b(?:series|book|vol(?:ume)?|part|chapter)\b|#\d"#,options:.regularExpression) == nil {
                title = pieces[0].neat
                author = pieces[1].neat
            }
        }
        let parts = Self.seriesParts(title)
        series = parts.1
        number = parts.2.nonblank ?? title.firstGroup(#"(?:\b(?:book|volume|vol\.?|part)\s*|#)(\d+(?:\.\d+)?)\b"#)
        if !parts.0.isEmpty { title = parts.0 }
        if title.isEmpty { title = book.title }
    }
    static func seriesParts(_ name:String) -> (String,String,String) {
        if let m = name.captures(#"^(.+?)\s*[\[(]([^()\[\]]*?)\s*,?\s*(?:#|Book\s*|Vol(?:ume)?\.?\s*)(\d+(?:\.\d+)?)\s*[\])]\s*$"#).first {
            return (m[1].neat,m[2].neat,m[3])
        }
        return (name.neat,"","")
    }
    var searchTitle:String {
        title.replacingRE(#"(?i)\s*[\[(](?:special |deluxe |anniversary )?edition[\])]"#,"").neat
    }
}

struct BookInfo: Codable, Identifiable, Sendable {
    var provider:BookProvider
    var ref:String
    var title:String
    var author:String
    var subtitle = ""
    var narrator = ""
    var series = ""
    var number = ""
    var summary = ""
    var genres = [String]()
    var published = ""
    var language = ""
    var edition = ""
    var identifiers = [String]()
    var covers = [URL]()
    var duration:Double?
    var rating:Double?
    var chapterNames = [String]()
    var id:String { provider.rawValue + "|" + ref }
    var seriesLabel:String {
        [series,number.isEmpty ? "" : "Book " + number].filter { !$0.isEmpty }.joined(separator:" · ")
    }
    var link:URL? {
        switch provider {
        case .google: return URL(string:"https://books.google.com/books?id="+ref.encoded)
        case .open: return URL(string:"https://openlibrary.org/works/"+ref.encoded)
        case .audio: return URL(string:"https://www.audible.com/pd/"+ref.encoded)
        }
    }
}

enum BookMatch {
    static func authorFits(_ a:String,_ b:String) -> Bool {
        let x = Discovery.words(a), y = Discovery.words(b)
        guard let surname = x.last, y.contains(surname) else { return false }
        if x.count == 1 || y.count == 1 { return true }
        let given = x[0]
        return y.contains(where: { $0 == given || ($0.first == given.first && ($0.count == 1 || given.count == 1)) || ($0.count > 4 && given.count > 4 && $0.prefix(4) == given.prefix(4)) })
    }
    static func score(_ x:BookInfo, _ q:BookQuery) -> Int {
        let exactID = (!q.isbn.isEmpty && x.identifiers.contains(q.isbn)) || (!q.asin.isEmpty && x.provider == .audio && q.asin == x.ref)
        if x.provider == .audio && !q.asin.isEmpty && x.ref != q.asin { return -100 }
        if !q.number.isEmpty && !x.number.isEmpty && q.number != x.number { return -80 }
        if !q.series.isEmpty && !x.series.isEmpty && q.series.keyWords != x.series.keyWords { return -60 }
        if !q.author.isEmpty && !x.author.isEmpty && !authorFits(q.author,x.author) { return -50 }
        if !q.narrator.isEmpty && !x.narrator.isEmpty && !authorFits(q.narrator,x.narrator) { return -45 }
        if !q.edition.isEmpty && !x.edition.isEmpty && q.edition.lowercased() != x.edition.lowercased() { return -40 }
        let extras = Set(Discovery.words(x.subtitle))
        let companion = Set(["workbook","summary","analysis","companion","studyguide","abridgment"])
        if !exactID && !extras.isDisjoint(with:companion) && Set(Discovery.words(q.title)).isDisjoint(with:companion) { return -35 }
        let title = q.searchTitle.keyWords
        let name = x.title.keyWords
        let full = (x.title+" "+x.subtitle).keyWords
        let exact = name == title || full == title
        if !exact && !exactID { return 5 }
        if !exact && !title.contains(name) && !name.contains(title) && !title.isEmpty && title != q.asin.lowercased() { return 10 }
        if !q.number.isEmpty && x.number.isEmpty && !exactID && !name.contains(q.number) { return 35 }
        var score = exact ? 60 : 28
        if exactID { score += 65 }
        if !q.author.isEmpty && !x.author.isEmpty { score += q.author.keyWords == x.author.keyWords ? 30 : 26 }
        if !q.number.isEmpty && q.number == x.number { score += 9 }
        if !q.series.isEmpty && q.series.keyWords == x.series.keyWords { score += 8 }
        if !x.narrator.isEmpty && !q.narrator.isEmpty { score += 12 }
        if !q.year.isEmpty && x.published.hasPrefix(q.year) { score += 5 }
        if !q.edition.isEmpty && q.edition == x.edition { score += 3 }
        let en = ["en","eng","english"]
        if !x.language.isEmpty {
            if q.language.isEmpty { score += en.contains(x.language) ? 2 : 0 }
            else if x.language == q.language || (en.contains(q.language) && en.contains(x.language)) { score += 5 }
            else if !exactID { score -= 24 }
        }
        if !x.covers.isEmpty { score += 2 }
        if !x.series.isEmpty { score += 3 }
        if x.rating != nil { score += 1 }
        if !x.summary.isEmpty { score += 2 }
        if q.author.isEmpty && !exactID && Discovery.words(title).count >= 3 { score += 18 }
        return score
    }
    static func rank(_ values:[BookInfo], _ q:BookQuery) -> [BookInfo] {
        values.enumerated().sorted {
            let a = score($0.element,q), b = score($1.element,q)
            return a == b ? $0.offset < $1.offset : a > b
        }.map(\.element)
    }
    static func accepted(_ values:[BookInfo], _ q:BookQuery) -> [BookInfo] {
        let list = rank(values,q).filter { score($0,q) >= 80 }
        guard let winner = list.first else { return [] }
        if q.author.isEmpty && q.asin.isEmpty && q.isbn.isEmpty &&
            list.dropFirst().contains(where:{ !authorFits(winner.author,$0.author) }) { return [] }
        return list.filter { value in
            (value.id == winner.id || authorFits(winner.author,value.author)) &&
            (value.number.isEmpty || winner.number.isEmpty || value.number == winner.number) &&
            (value.series.isEmpty || winner.series.isEmpty || value.series.keyWords == winner.series.keyWords)
        }
    }
}

struct Annotation: Codable, Sendable {
    var records = [BookInfo]()
    var pinned:String?
    var title:String?
    var author:String?
    var summary:String?
    var cover:String?
    var custom = false
    var cached:String?
    var checked:Date?
    var retry:Date?
    var attempts = 0
    var pausedArt = false
    var edits:Bool { pinned != nil || title != nil || author != nil || summary != nil || cover != nil || custom }
    var missing:Bool { records.isEmpty || !records.contains { !$0.summary.isEmpty } || (!custom && cached == nil) }
}

struct BookDisplay {
    var info:BookInfo
    var sources:[BookInfo]
    var ratingSource:String?
    var art:[URL]
    init(book:Recording,note:Annotation,google:BookInfo? = nil,preferAudio:Bool = true,normalized:BookQuery? = nil) {
        let q = normalized ?? BookQuery(book)
        var all = note.records
        if let google { all.insert(google,at:0) }
        if let pinned = note.pinned, let i = all.firstIndex(where:{$0.id == pinned}) { all.insert(all.remove(at:i),at:0) }
        sources = all
        let audio = all.first { $0.provider == .audio }
        func first(_ path:KeyPath<BookInfo,String>) -> String {
            all.lazy.map { $0[keyPath:path] }.first { !$0.isEmpty } ?? ""
        }
        var result = all.first ?? BookInfo(provider:.open,ref:"",title:q.title,author:q.author)
        result.title = note.title ?? first(\.title).nonblank ?? q.title
        result.author = note.author ?? first(\.author).nonblank ?? q.author
        if note.author == nil && note.pinned == nil && audio == nil && !q.author.isEmpty &&
            result.author.keyWords != q.author.keyWords && BookMatch.authorFits(q.author,result.author) &&
            Discovery.words(q.author).count == Discovery.words(result.author).count {
            result.author = q.author
        }
        result.narrator = audio?.narrator.nonblank ?? q.narrator
        result.series = audio?.series.nonblank ?? first(\.series).nonblank ?? q.series
        result.number = all.first(where:{$0.series.keyWords == result.series.keyWords && !$0.number.isEmpty})?.number ?? q.number
        result.summary = note.summary ?? first(\.summary)
        result.published = first(\.published)
        result.genres = all.first(where:{!$0.genres.isEmpty})?.genres ?? []
        result.duration = audio?.duration
        result.chapterNames = audio?.chapterNames ?? []
        let rated = all.first { $0.rating != nil }
        result.rating = rated?.rating
        ratingSource = rated?.provider.rawValue
        result.identifiers = all.flatMap(\.identifiers)
        info = result
        var covers = all.flatMap(\.covers)
        if preferAudio, let audio, note.pinned == nil { covers = audio.covers + covers }
        if !preferAudio && note.pinned == nil {
            covers = all.filter { $0.provider != .audio }.flatMap(\.covers) + covers
        }
        if let override = note.cover, let url = URL(string:override) { covers.insert(url,at:0) }
        var seen = Set<URL>()
        art = covers.filter { seen.insert($0).inserted }
    }
}

struct BookProgress {
    let seconds:Double?
    let fraction:Double?
    let remaining:Double?
    init(_ book:Recording,entry:Entry?,total:Double?,currentSeconds:Double? = nil) {
        let tracks = entry?.book.tracks ?? book.tracks
        let lengths = tracks.compactMap(\.duration).filter { $0.isFinite && $0 > 0 }
        let complete = !tracks.isEmpty && lengths.count == tracks.count
        seconds = complete ? lengths.reduce(0,+) : total
        var percent:Double?
        var left:Double?
        if entry?.finished == true { percent = 1; left = 0 }
        else if let entry, !entry.trackID.isEmpty {
            let index = entry.index
            let local = max(0,currentSeconds ?? entry.seconds)
            if let seconds, seconds > 0, complete || tracks.count <= 1 {
                let position = lengths.prefix(index).reduce(0,+) + local
                percent = min(1,position/seconds)
                left = max(0,seconds-position)
            } else if tracks.count > 1 {
                let duration = tracks[index].duration ?? 0
                percent = (Double(index) + (duration > 0 ? min(1,local/duration) : 0))/Double(tracks.count)
            }
        } else { percent = 0; left = seconds }
        fraction = percent
        remaining = left
    }
}
