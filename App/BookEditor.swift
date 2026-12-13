import SwiftUI
import PhotosUI

struct ArtPreview: View {
    let url:URL
    var size:CGFloat = 76
    @State private var image:UIImage?
    @State private var loading = true
    var body:some View {
        ZStack {
            if let image {
                Image(uiImage:image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:6))
            } else if loading { ProgressView() }
            else { Text("Unavailable").font(.caption2).foregroundStyle(.secondary) }
        }.frame(width:size,height:size)
        .task(id:url) {
            image = await ArtFiles.shared.preview(url,pixels:540)
            loading = false
        }
    }
}

struct FixBook: View {
    @EnvironmentObject private var metadata:MetadataStore
    @Environment(\.dismiss) private var dismiss
    let item:Candidate
    @State private var title = ""
    @State private var author = ""
    @State private var summary = ""
    @State private var query = ""
    @State private var writer = ""
    @State private var identifier = ""
    @State private var choices = [BookInfo]()
    @State private var photo:PhotosPickerItem?
    @State private var busy = false
    @State private var warning:String?
    @State private var found:String?
    @State private var restore = false
    @State private var initialized = false
    @State private var original:BookInfo?

    private func populate() {
        let display = metadata.display(item.book)
        let q = BookQuery(item.book)
        original = display.info
        title = display.info.title
        author = display.info.author
        summary = display.info.summary
        query = q.title
        writer = q.author
        identifier = q.asin.nonblank ?? q.isbn
    }
    private func search() {
        busy = true
        found = nil
        var q = BookQuery(Recording(id:"manual",title:query,source:"",author:writer))
        let code = identifier.replacingRE("[ -]","").uppercased()
        if code.count == 10 && (code.hasPrefix("B") || code.rangeOfCharacter(from:.letters) != nil) { q.asin = code }
        else if !code.isEmpty { q.isbn = code }
        Task {
            let response = await BookLookup.find(q,options:metadata.options,manual:true)
            choices = response.choices
            if choices.isEmpty { found = response.failures.isEmpty ? "No matches. Try another title or identifier." : "Couldn’t reach " + response.failures.keys.map(\.rawValue).joined(separator:", ") }
            busy = false
        }
    }
    private func usePhoto(_ selection:PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        do {
            guard let data = try await selection.loadTransferable(type:Data.self) else { throw Problem("Couldn’t load the photo.") }
            try await metadata.photo(data,id:item.id)
        } catch { warning = error.localizedDescription }
    }
    private var searchSection:some View {
        Section {
            TextField("Title",text:$query)
            TextField("Author",text:$writer)
            TextField("Audiobook ASIN or ISBN",text:$identifier).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Search for Matches") { search() }.disabled(query.neat.isEmpty && identifier.isEmpty)
            if let found { Text(found).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Find another edition") } footer: {
            Text("Audnexus needs an audiobook ASIN. Clear the identifier to search by title and author only. Selecting a match replaces the displayed details.")
        }
    }
    private var detailsSection:some View {
        Section("Edit details") {
            TextField("Title",text:$title,axis:.vertical)
            TextField("Author",text:$author)
            TextField("Summary",text:$summary,axis:.vertical).lineLimit(4...10)
        }
    }
    private var artSection:some View {
        let urls = metadata.display(item.book).art.filter { !BookHTTP.googleArt($0) }
        return Section {
            HStack {
                LibraryCover(book:item.book,info:metadata.display(item.book).info,size:78,pixels:240)
                PhotosPicker(selection:$photo,matching:.images) {
                    Label("Choose from Photos",systemImage:"photo.on.rectangle")
                }
            }
            if !urls.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:12) {
                        ForEach(urls,id:\.self) { url in
                            Button {
                                busy = true
                                Task {
                                    do { try await metadata.cover(url,book:item.book) }
                                    catch { warning = error.localizedDescription }
                                    busy = false
                                }
                            } label: { ArtPreview(url:url,size:106) }.buttonStyle(.plain).accessibilityLabel("Use this cover")
                        }
                    }
                }
            }
        } header: { Text("Cover artwork") } footer: { Text("Tap a cover to use it. Artwork changes save immediately. Photos stay on this iPhone.") }
    }
    private var alternatives:some View {
        Section("Choose a match") {
            ForEach(choices) { value in
                VStack(alignment:.leading,spacing:8) {
                    Button {
                        busy = true
                        Task {
                            await metadata.choose(value,book:item.book)
                            populate()
                            choices = []
                            found = "Match saved"
                            busy = false
                        }
                    } label: {
                        HStack {
                            if let url = value.covers.first { ArtPreview(url:url) }
                            VStack(alignment:.leading,spacing:4) {
                                Text(value.title).font(.headline)
                                Text([value.author,value.published,value.narrator,value.seriesLabel].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                                Text(value.provider.rawValue).font(.caption.weight(.semibold))
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if !value.summary.isEmpty { Text(value.summary).lineLimit(3).font(.footnote).foregroundStyle(.secondary) }
                    HStack {
                        if let url = value.link { Link("View on " + value.provider.rawValue,destination:url) }
                        Spacer()
                        if let cover = value.covers.first,!BookHTTP.googleArt(cover) {
                            Button("Use cover only") {
                                busy = true
                                Task {
                                    do { try await metadata.cover(cover,book:item.book); choices = [] }
                                    catch { warning = error.localizedDescription }
                                    busy = false
                                }
                            }
                        }
                    }.buttonStyle(.borderless).font(.caption)
                }
            }
        }
    }
    var body:some View {
        NavigationStack {
            Form {
                searchSection
                if !choices.isEmpty { alternatives }
                artSection
                detailsSection
                Button("Restore Automatic Metadata",role:.destructive) { restore = true }
            }
            .disabled(busy || !metadata.loaded)
            .overlay { if busy { ProgressView().padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16)) } }
            .navigationTitle("Fix Match").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Save") {
                        let now = metadata.display(item.book).info
                        metadata.edit(item.book,title:title == original?.title ? now.title : title,
                                      author:author == original?.author ? now.author : author,
                                      summary:summary == original?.summary ? now.summary : summary)
                        dismiss()
                    }.disabled(busy || title.neat.isEmpty || !metadata.loaded)
                }
            }
            .onAppear { if !initialized { populate(); initialized = true } }
            .task(id:photo) { if let photo { await usePhoto(photo) } }
            .alert("Artwork",isPresented:Binding(get:{warning != nil},set:{ if !$0 { warning = nil } })) { Button("OK") {} } message: { Text(warning ?? "") }
            .confirmationDialog("Remove your edits and custom cover?",isPresented:$restore,titleVisibility:.visible) {
                Button("Restore Automatic Metadata",role:.destructive) {
                    Task { await metadata.restore(item.id); dismiss() }
                }
            }
        }
    }
}

struct MetadataControls: View {
    @EnvironmentObject private var model:MetadataStore
    @State private var googleKey = ""
    @State private var message:String?
    @State private var clear = false
    private func setting(_ path:WritableKeyPath<LookupOptions,Bool>) -> Binding<Bool> {
        Binding(get:{model.options[keyPath:path]},set:{model.options[keyPath:path] = $0; model.settingsChanged()})
    }
    private func save(_ key:String) {
        do {
            let value = key.trimmingCharacters(in:.whitespacesAndNewlines)
            try Vault.set(value,books:true)
            model.options.googleKey = value
            model.settingsChanged()
            googleKey = ""
            message = value.isEmpty ? "Key removed" : "Key saved in Keychain"
        } catch { message = error.localizedDescription }
    }
    var body:some View {
        Section {
            Toggle("Automatically Retrieve Metadata",isOn:setting(\.automatic))
            Toggle("Automatically Download Cover Artwork",isOn:setting(\.pictures))
            Toggle("Prefer Audiobook Covers",isOn:setting(\.preferAudio))
            ForEach(BookProvider.allCases) { source in
                Toggle(source.rawValue,isOn:Binding(get:{model.options.enabled.contains(source)},set:{ on in
                    if on { model.options.enabled.insert(source) } else { model.options.enabled.remove(source) }
                    model.settingsChanged()
                }))
            }
            if model.options.enabled.contains(.google) {
                DisclosureGroup(model.options.googleKey.isEmpty ? "Google Books · Optional API key" : "Google Books · Key saved") {
                    SecureField("API key",text:$googleKey).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Save Key") { save(googleKey) }.disabled(googleKey.isEmpty)
                    if !model.options.googleKey.isEmpty { Button("Remove Key",role:.destructive) { save("") } }
                    if let message { Text(message).font(.caption) }
                    Link("Google Books API",destination:URL(string:"https://developers.google.com/books/docs/v1/using")!)
                    Link("Google Books privacy",destination:URL(string:"https://books.google.com/googlebooks/privacy.html")!)
                }
            }
        } header: { Text("Metadata & Artwork") } footer: {
            Text("Lookups send book titles, authors or identifiers to enabled services. Open Library works without a key. Audnexus uses audiobook ASINs. Google Books requires a key and displays its results online. Content submitted through Google Books may be public.")
        }
        Section {
            if !model.working.isEmpty {
                HStack { ProgressView(); Text("Updating \(model.working.count) books…").font(.subheadline) }
            }
            Button("Refresh Missing Metadata") { model.refresh(missing:true) }
            Button("Refresh All Metadata") { model.refresh() }
            LabeledContent("Artwork cache",value:ByteCountFormatter.string(fromByteCount:model.usage,countStyle:.file))
            Button("Clear Artwork Cache",role:.destructive) { clear = true }
                .confirmationDialog("Clear downloaded covers?",isPresented:$clear,titleVisibility:.visible) {
                    Button("Clear Artwork Cache",role:.destructive) { Task { await model.clearArtwork() } }
                } message: { Text("Photos and saved details stay. Use Refresh Missing Metadata to download covers again.") }
            Link("Report a metadata issue",destination:URL(string:"https://github.com/Kbryce0902/black-box-ios/issues")!)
        } footer: { Text("Your edits take priority during refresh. Downloaded artwork is separate from your photos, bookmarks and listening history.") }
    }
}
