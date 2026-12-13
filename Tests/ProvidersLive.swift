import Foundation

@main struct ProvidersLive {
    static func main() async {
        do {
            let first = try await Knaben.search("librivox",page:0,limit:5)
            let next = try await Knaben.search("librivox",page:1,limit:5)
            print("Knaben pages",first.items.count,next.items.count,first.hasMore)
            guard first.hasMore, !first.items.isEmpty, !next.items.isEmpty,
                  next.items.contains(where:{ x in !first.items.contains(where:{ $0.id == x.id }) }) else {
                throw Problem("Expected distinct results on the next page")
            }
            for result in first.items + next.items {
                guard let magnet = result.magnet, try Candidate.pasted(magnet).id == result.id else {
                    throw Problem("Invalid magnet")
                }
            }
            let requests = SearchProvider.all.map { SearchRequest(provider:$0,page:0) }
            let check = Probe()
            await Discovery.run(requests,query:"Pride and Prejudice") { reply in await check.add(reply) }
            guard await check.count == 3 else { throw Problem("Incomplete live search") }
            let author = try await Knaben.search("Jane Austen",page:0)
            print("Knaben author hits",author.items.count)
            guard !author.items.isEmpty else { throw Problem("Empty author search") }
        } catch { print(error.localizedDescription); exit(1) }
    }
    actor Probe {
        var count = 0
        func add(_ reply:ProviderReply) {
            switch reply.result {
            case .failure(let error): print(reply.id.rawValue,error.localizedDescription)
            case .success(let page):
                print(reply.id.rawValue,page.items.count,"usable,",Discovery.ranked(page.items,query:"Pride and Prejudice").count,"unique")
                if !page.items.isEmpty { count += 1 }
            }
        }
    }
}
