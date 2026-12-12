import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

struct SearchView: View {
    @EnvironmentObject private var player: Player
    @State private var query = ""
    @State private var source = 0
    @State private var byAuthor = false
    @State private var results = [Recording]()
    @State private var message = ""
    @State private var loading = false
    @State private var search: Task<Void,Never>?
    @State private var file = false
    @State private var paste = false
    @State private var uri = ""
    @State private var selected: Candidate?
    @State private var queuedPlay: Candidate?
    @State private var returnHome = false
    @State private var issue: String?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Catalog",selection:$source) {
                        Text("AudioBook Bay").tag(0)
                        Text("LibriVox").tag(1)
                    }.pickerStyle(.segmented)
                    if source == 1 {
                        Toggle("Search by author",isOn:$byAuthor)
                    }
                    HStack {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField(source == 0 ? "Title or author" : (byAuthor ? "Author surname":"Book title"),text:$query)
                            .submitLabel(.search).onSubmit { lookup() }.autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = ""; clear() } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                                .accessibilityLabel("Clear search")
                        }
                        Button { lookup() } label: { Image(systemName:"arrow.right.circle.fill").font(.title2) }.accessibilityLabel("Search")
                            .disabled(query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }.buttonStyle(.borderless)
                }
                Section {
                    HStack {
                        Button { paste = true } label: { Label("Magnet",systemImage:"link") }
                        Spacer()
                        Button { file = true } label: { Label("Import .torrent",systemImage:"folder") }
                    }.buttonStyle(.borderless)
                }
                if loading { ProgressView("Searching…") }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                if !results.isEmpty {
                    Section("Recordings") {
                        ForEach(results) { book in
                            Button { selected = Candidate(book:book) } label: { BookRow(book:book) }
                        }
                    }
                } else if !loading && message.isEmpty {
                    if let entry = player.entries.first(where:{ !$0.finished }) {
                        Section("Continue Listening") {
                            HStack {
                                let item = Candidate(book:entry.book)
                                Button { player.start(item) } label: {
                                    VStack(alignment:.leading) {
                                        BookRow(book:entry.book)
                                        ProgressLabel(entry:entry)
                                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                BookmarkButton(item:item).buttonStyle(.borderless)
                            }
                        }
                    } else {
                        Section("Try a classic") {
                            Button {
                                query = "Sleeper Awakes"
                                if source == 1 && byAuthor { byAuthor = false }
                                Task { @MainActor in await Task.yield(); lookup() }
                            } label: {
                                Label("The Sleeper Awakes · H. G. Wells",systemImage:"book")
                            }
                        }
                    }
                }
                if !player.entries.isEmpty {
                    NavigationLink { HistoryView() } label: { Label("Listening History",systemImage:"clock.arrow.circlepath") }
                }
            }.navigationTitle("Search").scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { AppearanceMenu() }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { player.showingAccount = true } label: {
                        Label(player.connected ? "Connected":"Connect",systemImage:player.connected ? "person.crop.circle.badge.checkmark":"person.crop.circle")
                    }.accessibilityLabel("Real-Debrid account")
                }
            }
            .onChange(of:source) { _,_ in clear() }
            .onChange(of:byAuthor) { _,_ in clear() }
            .sheet(item:$selected,onDismiss:{
                if returnHome {
                    returnHome = false
                    player.goHome()
                } else if let item = queuedPlay {
                    queuedPlay = nil
                    player.start(item)
                }
            }) { candidate in
                Preview(candidate:candidate,home:{
                    returnHome = true
                    selected = nil
                }) { item in
                    queuedPlay = item
                    selected = nil
                }.presentationDragIndicator(.visible)
            }
            .alert("Paste a magnet",isPresented:$paste) {
                TextField("magnet:?xt=urn:btih:…",text:$uri).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Cancel",role:.cancel) { uri = "" }
                Button("Review") {
                    do { selected = try Candidate.pasted(uri); uri = "" } catch { issue = error.localizedDescription }
                }
            }
            .alert("Import failed",isPresented:Binding(get:{issue != nil},set:{if !$0 { issue = nil }})) {
                Button("OK") { issue = nil }
            } message: { Text(issue ?? "") }
            .fileImporter(isPresented:$file,allowedContentTypes:[UTType(filenameExtension:"torrent") ?? .data]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let handle = try FileHandle(forReadingFrom:url)
                    defer { try? handle.close() }
                    guard let data = try handle.read(upToCount: 16_777_217),
                          data.count <= 16_777_216, data.first == 100, data.range(of: Data("4:infod".utf8)) != nil else {
                        throw Problem("Select a valid .torrent file up to 16 MB.")
                    }
                    let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
                    let book = Recording(id:"file-"+hash,title:url.deletingPathExtension().lastPathComponent,source:"Files")
                    selected = Candidate(book:book,torrent:data)
                } catch { issue = error.localizedDescription }
            }
        }
    }
    private func clear() {
        search?.cancel()
        results = []
        message = ""
        loading = false
    }
    private func lookup() {
        clear()
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let bay = source == 0
        loading = true
        search = Task {
            do {
                let books = try await (bay ? Catalog.searchBay(text) : Catalog.libre(text,field:byAuthor ? "author":"title"))
                try Task.checkCancellation()
                results = books
                if books.isEmpty { message = "No matches. Try fewer words or another source." }
            } catch {
                guard !Task.isCancelled else { return }
                message = (bay ? "AudioBook Bay":"LibriVox") + " unavailable. " + error.localizedDescription
            }
            loading = false
        }
    }
}

struct Preview: View {
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    let candidate: Candidate
    let home: () -> Void
    let start: (Candidate)->Void
    @State private var resolved: Candidate?
    @State private var issue: String?
    @State private var account = false
    @State private var retry = 0
    var body: some View {
        NavigationStack {
            List {
                let book = resolved?.book ?? candidate.book
                Section {
                    BookRow(book:book)
                    if let resolved { BookmarkButton(item:resolved,showText:true).buttonStyle(.borderless) }
                    if !book.tracks.isEmpty { Text("\(book.tracks.count) tracks · Direct playback") }
                }
                if let issue {
                    Text(issue)
                    Button("Try again") { retry += 1 }
                } else if let resolved {
                    if book.source != "LibriVox" && !player.connected {
                        Button("Connect Real-Debrid") { account = true }
                    } else {
                        Button { start(resolved) } label: {
                            Label("Play",systemImage:"play.fill").font(.headline).frame(maxWidth:.infinity).padding(.vertical,6)
                        }.buttonStyle(.borderedProminent)
                        if book.source != "LibriVox" {
                            Text("Play sends this recording to Real-Debrid. Only use recordings you have permission to access.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if !book.tracks.isEmpty {
                        Section("Chapters") { ForEach(book.tracks) { Text($0.title) } }
                    }
                } else { ProgressView("Checking recording…") }
            }.navigationTitle("Recording").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { HomeButton(action:home) }
                ToolbarItem(placement:.topBarTrailing) { Button("Back") { dismiss() } }
            }
            .sheet(isPresented:$account) { AccountView() }
            .task(id:retry) {
                issue = nil
                do {
                    if candidate.book.detail == nil { resolved = candidate }
                    else { resolved = try await Catalog.resolve(candidate.book) }
                } catch { issue = "AudioBook Bay · " + error.localizedDescription }
            }
        }
    }
}

struct AccountView: View {
    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var message = ""
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if player.connected { Label("Token saved",systemImage:"checkmark.shield") }
                    Link("Get my private API token", destination:URL(string:"https://real-debrid.com/apitoken")!)
                    SecureField(player.connected ? "Replace token":"Paste token",text:$token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Verify and save") { verify(token) }.disabled(busy || token.isEmpty)
                    if busy { ProgressView() }
                    if !message.isEmpty { Text(message) }
                } footer: { Text("The token stays in this iPhone’s Keychain and goes only to Real-Debrid. LibriVox works without an account.") }
                if player.connected {
                    Button("Disconnect this iPhone",role:.destructive) {
                        do {
                            try Vault.set("")
                            player.connected = false
                            message = ""
                            token = ""
                            dismiss()
                        } catch { message = error.localizedDescription }
                    }.disabled(busy)
                }
            }.navigationTitle("Real-Debrid").toolbar { Button("Done") { dismiss() } }
            .onAppear { if player.connected { verify(Vault.token(),save:false) } }
        }
    }
    private func verify(_ raw: String,save: Bool = true) {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        busy = true
        Task {
            defer { busy = false }
            do {
                let name = try await Debrid(token:value).account()
                if save {
                    try Vault.set(value)
                    player.connected = true
                    token = ""
                }
                message = name
            } catch { message = error.localizedDescription }
        }
    }
}
