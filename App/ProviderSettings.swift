import SwiftUI

@MainActor final class CatalogSearch: ObservableObject {
    @Published private(set) var enabled = Set(CatalogID.allCases.filter { $0.enabled() })
    @Published private(set) var rows: [Candidate] = []
    @Published private(set) var busy = Set<CatalogID>()
    @Published private(set) var checking = Set<CatalogID>()
    @Published private(set) var status = [CatalogID:String]()
    @Published private(set) var failures = [CatalogID:String]()
    @Published private(set) var more = Set<CatalogID>()
    @Published private(set) var term = ""
    @Published var scope: CatalogID?
    private var nextPage = [CatalogID:Int]()
    private var authorOnly = false
    private var search: Task<Void,Never>?
    private var revision = UUID()
    private var resolvedIDs = [String:String]()
    private var checks = [CatalogID:Task<Void,Never>]()
    private var checkID = [CatalogID:UUID]()

    var active: [CatalogID] {
        CatalogID.allCases.filter { enabled.contains($0) && (scope == nil || scope == $0) }
    }

    func set(_ id: CatalogID, enabled value: Bool) {
        clear()
        UserDefaults.standard.set(value,forKey:id.key)
        if value { enabled.insert(id) }
        else {
            enabled.remove(id)
            if scope == id { scope = nil }
            checks[id]?.cancel()
            checkID[id] = nil
            checking.remove(id)
            status[id] = nil
        }
    }

    func clear() {
        search?.cancel()
        revision = UUID()
        term = ""
        rows = []
        busy = []
        more = []
        failures = [:]
        nextPage = [:]
    }

    func begin(_ query:String, author:Bool) {
        clear()
        term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        authorOnly = author && scope == .libre
        guard !term.isEmpty else { return }
        request(Set(active))
    }

    func request(_ ids:Set<CatalogID>) {
        guard busy.isEmpty, !term.isEmpty else { return }
        search?.cancel()
        let batch = SearchProvider.all.compactMap { source -> SearchRequest? in
            guard ids.contains(source.id), active.contains(source.id) else { return nil }
            return SearchRequest(provider:source,page:nextPage[source.id] ?? 0)
        }
        let run = UUID()
        revision = run
        busy = Set(batch.map { $0.provider.id })
        for id in busy { failures[id] = nil }
        let query = term, author = authorOnly
        search = Task { [weak self] in
            await Discovery.run(batch,query:query,authorOnly:author) { [weak self] response in
                await self?.apply(response,run:run)
            }
            guard let self, self.revision == run else { return }
            for row in Discovery.possibleMatches(self.rows).prefix(3) {
                guard !Task.isCancelled, self.revision == run else { return }
                if let result = try? await Catalog.resolve(row.book), self.revision == run {
                    self.identified(row,as:result)
                }
            }
        }
    }

    private func apply(_ response:ProviderReply,run:UUID) {
        guard revision == run, enabled.contains(response.id) else { return }
        let id = response.id
        busy.remove(id)
        more.remove(id)
        switch response.result {
        case .failure(let error):
            let message = Self.explain(error)
            failures[id] = message
            status[id] = message
        case .success(let page):
            status[id] = "Connected"
            nextPage[id] = response.index + 1
            if page.hasMore { more.insert(id) }
            rows = Discovery.ranked(rows + page.items,query:term,aliases:resolvedIDs)
        }
    }

    func identified(_ source:Candidate,as result:Candidate) {
        guard source.id != result.id else { return }
        resolvedIDs[source.id] = result.id
        rows = Discovery.ranked(rows.map { $0.id == source.id ? result : $0 },query:term,aliases:resolvedIDs)
    }

    static func explain(_ error:Error) -> String {
        if let network = error as? URLError {
            if network.code == .timedOut { return "Request timed out." }
            if network.code == .notConnectedToInternet { return "No internet connection." }
        }
        return error.localizedDescription
    }

    func test(_ id: CatalogID) {
        guard let source = SearchProvider.all.first(where: { $0.id == id }),
              enabled.contains(id), !checking.contains(id), !busy.contains(id) else { return }
        let key = UUID()
        checkID[id] = key
        checking.insert(id)
        checks[id] = Task { [weak self] in
            let message: String
            do {
                _ = try await source.fetch(id == .knaben ? "librivox" : "Pride and Prejudice",0,false)
                message = "Connected"
            } catch { message = Self.explain(error) }
            guard let self, self.checkID[id] == key else { return }
            self.status[id] = message
            self.checking.remove(id)
            self.checks[id] = nil
        }
    }
    deinit {
        search?.cancel()
        for task in checks.values { task.cancel() }
    }
}

struct ProviderSettings: View {
    @ObservedObject var model: CatalogSearch
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(CatalogID.allCases) { id in
                        let on = model.enabled.contains(id)
                        let busy = model.checking.contains(id) || model.busy.contains(id)
                        VStack(alignment:.leading,spacing:8) {
                            Toggle(id.rawValue,isOn:Binding(get:{ model.enabled.contains(id) },set:{ model.set(id,enabled:$0) }))
                            HStack {
                                if busy { ProgressView().controlSize(.small) }
                                Text(!on ? "Disabled" : busy ? "Checking…" : model.status[id] ?? "Not checked")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Spacer()
                                Button("Test") { model.test(id) }
                                    .font(.subheadline).buttonStyle(.borderless).disabled(!on || busy)
                                    .accessibilityLabel("Test " + id.rawValue)
                            }
                        }.padding(.vertical,3)
                    }
                } header: { Text("Search Providers") } footer: {
                    Text("All sends your search directly to each enabled provider. Tests run a sample search. Knaben is limited to audiobooks with its adult and unsafe filters on.")
                }
                Section {
                    Button("Test enabled providers") {
                        for id in model.enabled { model.test(id) }
                    }.disabled(model.enabled.isEmpty || !model.checking.isEmpty || !model.busy.isEmpty)
                }
                MetadataControls()
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct SearchResults: View {
    @ObservedObject var model: CatalogSearch
    var select: (Candidate) -> Void
    var body: some View {
        if !model.busy.isEmpty {
            let pending = CatalogID.allCases.filter { model.busy.contains($0) }.map(\.shortName)
            HStack {
                ProgressView().controlSize(.small)
                Text("Searching " + pending.joined(separator:", ") + "…").font(.subheadline)
            }
        }
        ForEach(CatalogID.allCases) { id in
            if let problem = model.failures[id] {
                HStack {
                    Text(id.rawValue + " · " + problem).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") { model.request([id]) }.disabled(!model.busy.isEmpty)
                }
            }
        }
        if !model.rows.isEmpty {
            Section("Recordings · \(model.rows.count)") {
                ForEach(model.rows) { item in
                    Button { select(item) } label: { BookRow(book:item.book) }
                }
            }
        } else if model.busy.isEmpty && model.failures.count < model.active.count {
            Text("No matches. Try fewer words or another provider.").foregroundStyle(.secondary)
        }
        if !model.more.isEmpty {
            Button("Load more results") { model.request(model.more) }.disabled(!model.busy.isEmpty)
        }
    }
}
