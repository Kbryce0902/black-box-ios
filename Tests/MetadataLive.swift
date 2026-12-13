import Foundation

@main struct MetadataLive {
    static let samples = [
        ("The Enemy","Charlie Higson","B0036IN93I"),
        ("Gone","Michael Grant","B01M9C78A2"),
        ("I Am Number Four","Pittacus Lore","B003WZ02WG"),
        ("The Lightning Thief","Rick Riordan","B002V0JZOO"),
        ("The Hunger Games","Suzanne Collins","B07HHH7L77"),
        ("Project Hail Mary","Andy Weir","B08G9PRS1K")
    ]
    static func main() async {
        var failed = 0
        for (title,author,id) in samples {
            let book = Recording(id:id,title:title+" - "+author+" [Unabridged] [MP3] [64kbps]",source:"Knaben")
            var q = BookQuery(book)
            precondition(q.title == title && q.author == author)
            q.asin = id
            let result = await BookLookup.find(q,options:LookupOptions())
            let display = BookDisplay(book:book,note:Annotation(records:result.matches))
            let d = display.info
            let fallback = result.matches.first { $0.provider == .open }
            print(title, d.author,d.narrator,d.seriesLabel, d.chapterNames.count,"chapters", "summary",d.summary.count,"art",display.art.count,"OL",fallback?.ref ?? "-",fallback?.summary.count ?? 0,result.failures)
            if d.title.keyWords != title.keyWords || !BookMatch.authorFits(author,d.author) || d.narrator.isEmpty || d.summary.isEmpty || display.art.isEmpty || fallback == nil { failed += 1 }
        }
        if failed > 0 { exit(1) }
    }
}
