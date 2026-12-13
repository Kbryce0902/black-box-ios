import SwiftUI

func readingTime(_ value:Double) -> String {
    guard value.isFinite, value > 0 else { return "0 min" }
    let minutes = max(1,Int((value / 60).rounded()))
    return minutes < 60 ? "\(minutes) min" : "\(minutes/60) hr \(minutes%60) min"
}

struct LibraryCover: View {
    @EnvironmentObject private var metadata:MetadataStore
    let book:Recording
    let info:BookInfo
    let size:CGFloat
    var pixels = 540
    @State private var image:UIImage?
    private var palette: [Color] {
        let choices:[[Color]] = [[.indigo,.blue],[.teal,.indigo],[.orange,.red],[.purple,.pink],[.cyan,.teal]]
        return choices[book.id.utf8.reduce(0){ ($0+Int($1))%choices.count }]
    }
    private var online:URL? {
        guard metadata.options.pictures, metadata.notes[book.id]?.pausedArt != true,
              let url = metadata.display(book).art.first, BookHTTP.googleArt(url) else { return nil }
        return url
    }
    var body:some View {
        let file = metadata.localArt(book.id)
        let remote = online
        ZStack {
            if let image {
                Image(uiImage:image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius:size*0.044,style:.continuous))
                    .shadow(color:.black.opacity(0.22),radius:size*0.034,y:size*0.023)
                    .transition(.opacity)
            } else {
                ZStack(alignment:.leading) {
                    LinearGradient(colors:palette + [.black],startPoint:.topLeading,endPoint:.bottomTrailing)
                    Color.black.opacity(0.24)
                    Rectangle().fill(.white.opacity(0.18)).frame(width:1.5).padding(.leading,size*0.072)
                    VStack(alignment:.leading,spacing:size*0.03) {
                        Image(systemName:"headphones").font(.system(size:size*0.09,weight:.medium))
                        Spacer()
                        Text(info.title).font(.system(size:size*0.117,weight:.semibold,design:.serif))
                            .lineLimit(4).minimumScaleFactor(0.6)
                        if !info.author.isEmpty {
                            Text(info.author).font(.system(size:size*0.065,weight:.medium)).lineLimit(2)
                        }
                    }.foregroundStyle(.white).padding(size*0.12)
                }.frame(width:size*0.79,height:size)
                .clipShape(RoundedRectangle(cornerRadius:size*0.045,style:.continuous))
                .shadow(color:.black.opacity(0.17),radius:size*0.03,y:size*0.02)
            }
        }.frame(width:size,height:size)
        .accessibilityHidden(true)
        .task(id:"\(book.id)-\(file ?? "")-\(remote?.absoluteString ?? "")-\(metadata.version)") {
            var picture:UIImage?
            if let remote { picture = await ArtFiles.shared.preview(remote,pixels:pixels) }
            if picture == nil, let file { picture = await ArtFiles.shared.picture(file,pixels:pixels) }
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration:0.24)) { image = picture }
        }
    }
}

struct ListeningMeter: View {
    let progress:BookProgress
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            ProgressView(value:progress.fraction ?? 0).progressViewStyle(.linear)
            HStack(spacing:4) {
                if let fraction = progress.fraction {
                    Text(fraction >= 1 ? "Finished" : "\(Int(fraction*100))%").monospacedDigit()
                } else { Text("In progress") }
                Spacer(minLength:0)
                if let left = progress.remaining, left > 0 { Text(readingTime(left)+" left").lineLimit(1).minimumScaleFactor(0.72) }
            }.font(.caption2.weight(.medium)).foregroundStyle(.secondary)
        }
    }
}

extension Player {
    func progress(_ book:Recording,info:BookInfo) -> BookProgress {
        let active = current?.id == book.id
        return BookProgress(book,entry:active ? current : entries.first { $0.id == book.id },
                            total:info.duration,currentSeconds:active ? elapsed : nil)
    }
}

struct ShelfCard: View {
    @EnvironmentObject private var metadata:MetadataStore
    @EnvironmentObject private var player:Player
    let book:Recording
    let grid:Bool
    let size:CGFloat
    var body:some View {
        let display = metadata.display(book)
        let info = display.info
        let layout = grid ? AnyLayout(VStackLayout(alignment:.leading,spacing:12)) : AnyLayout(HStackLayout(spacing:14))
        layout {
            LibraryCover(book:book,info:info,size:size,pixels:grid ? 540 : 240)
                .overlay(alignment:.bottomTrailing) {
                    if metadata.working.contains(book.id) && metadata.localArt(book.id) == nil {
                        ProgressView().controlSize(.small).padding(7).background(.regularMaterial,in:Circle())
                    }
                }
            VStack(alignment:.leading,spacing:4) {
                Text(info.title).font(grid ? .subheadline.bold() : .headline).foregroundStyle(.primary).lineLimit(2)
                if !info.author.isEmpty { Text(info.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                if !grid && !info.seriesLabel.isEmpty { Text(info.seriesLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if display.sources.contains(where:{$0.provider == .google}) { Text("Google Books").font(.caption2).foregroundStyle(.secondary) }
                ListeningMeter(progress:player.progress(book,info:info)).padding(.top,5)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
    }
}

struct LibraryView: View {
    @EnvironmentObject private var player:Player
    @EnvironmentObject private var metadata:MetadataStore
    @AppStorage("library.grid") private var grid = true
    @State private var fixing:Candidate?
    @State private var selection:Candidate?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder private func card(_ item:Candidate, size:CGFloat) -> some View {
        Button { selection = item } label: {
            ShelfCard(book:item.book,grid:grid,size:size)
        }.buttonStyle(.plain)
        .contextMenu {
            Button { player.start(item) } label: { Label("Play",systemImage:"play.fill") }
            Button { fixing = item } label: { Label("Fix Match",systemImage:"text.magnifyingglass") }
            Button { metadata.refresh(item.id) } label: { Label("Refresh Metadata",systemImage:"arrow.clockwise") }
            Button(role:.destructive) { player.toggleBookmark(item) } label: { Label("Remove Bookmark",systemImage:"bookmark.slash") }
        }
    }
    var body:some View {
        NavigationStack {
            Group {
                if player.bookmarks.isEmpty {
                    ContentUnavailableView {
                        Label("No bookmarks yet",systemImage:"bookmark")
                    } description: {
                        Text("Bookmark a recording to add it here.")
                    } actions: {
                        Button("Find a book") { player.goHome() }.buttonStyle(.borderedProminent)
                    }
                } else if grid {
                    GeometryReader { geo in
                        let columns = typeSize.isAccessibilitySize ? 1 : 2
                        let width = max(44,(geo.size.width - 40 - CGFloat(columns-1)*20)/CGFloat(columns))
                        ScrollView {
                            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:20,alignment:.top),count:columns),spacing:26) {
                                ForEach(player.bookmarks) { item in
                                    card(item,size:width)
                                }
                            }.padding(.horizontal,20).padding(.vertical,12)
                        }
                    }
                } else {
                    List(player.bookmarks) { item in
                        card(item,size:90).padding(.vertical,6)
                            .swipeActions { Button("Remove",role:.destructive) { player.toggleBookmark(item) } }
                    }.listStyle(.plain)
                }
            }
            .navigationTitle("My Library")
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { HomeButton { player.goHome() } }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { withAnimation(.easeInOut(duration:0.2)) { grid.toggle() } } label: {
                        Image(systemName:grid ? "list.bullet" : "square.grid.2x2")
                    }.accessibilityLabel(grid ? "List view" : "Grid view")
                }
                ToolbarItem(placement:.topBarTrailing) { AppearanceMenu() }
            }
            .navigationDestination(isPresented:Binding(get:{selection != nil},set:{ if !$0 { selection = nil } })) {
                if let selection { BookPage(item:selection) }
            }
            .sheet(item:$fixing) { FixBook(item:$0) }
            .onChange(of:player.homeID) { _,_ in selection = nil }
            .alert("Book details",isPresented:Binding(get:{metadata.issue != nil},set:{ if !$0 { metadata.issue = nil } })) { Button("OK") {} } message: { Text(metadata.issue ?? "") }
        }
    }
}

struct BookPage: View {
    @EnvironmentObject private var player:Player
    @EnvironmentObject private var metadata:MetadataStore
    @Environment(\.dismiss) private var dismiss
    let item:Candidate
    @State private var expanded = false
    @State private var fix = false
    @State private var restart = false
    @State private var showChapters = false
    @State private var remove = false
    var body:some View {
        let display = metadata.display(item.book)
        let info = display.info
        let progress = player.progress(item.book,info:info)
        let entry = player.entries.first { $0.id == item.id }
        let tracks = entry?.book.tracks ?? item.book.tracks
        let markers = player.current?.id == item.id ? player.markers : []
        ScrollView {
            VStack(spacing:20) {
                LibraryCover(book:item.book,info:info,size:252,pixels:1200)
                VStack(spacing:6) {
                    if !info.seriesLabel.isEmpty { Text(info.seriesLabel).font(.subheadline.weight(.medium)).foregroundStyle(.tint) }
                    Text(info.title).font(.title.bold())
                    if !info.subtitle.isEmpty && info.subtitle != info.seriesLabel { Text(info.subtitle).font(.subheadline).foregroundStyle(.secondary) }
                    if !info.author.isEmpty { Text(info.author).font(.title3.weight(.medium)) }
                    if !info.narrator.isEmpty { Text("Read by "+info.narrator).font(.subheadline).foregroundStyle(.secondary) }
                    if let rating = info.rating,let source = display.ratingSource {
                        Label(String(format:"%.1f / 5 · %@",rating,source),systemImage:"star.fill")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }
                }.multilineTextAlignment(.center)
                VStack(spacing:14) {
                    ListeningMeter(progress:progress)
                    Button { player.start(item) } label: {
                        Label(entry == nil || entry?.finished == true ? "Play" : "Resume",systemImage:"play.fill")
                            .font(.headline).frame(maxWidth:.infinity).padding(.vertical,10)
                    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    HStack {
                        if entry != nil { Button { restart = true } label: { Label("Restart",systemImage:"backward.end.fill") } }
                        Spacer()
                        if !tracks.isEmpty || !info.chapterNames.isEmpty || !markers.isEmpty {
                            Button { showChapters = true } label: { Label("Chapters",systemImage:"list.bullet") }
                        }
                    }.font(.subheadline.weight(.medium))
                }.padding(18).background(.thinMaterial,in:RoundedRectangle(cornerRadius:24))
                if metadata.working.contains(item.id) { ProgressView("Updating book details…").font(.footnote) }
                else if let message = metadata.status[item.id] { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if !info.summary.isEmpty {
                    VStack(alignment:.leading,spacing:10) {
                        Text("About the book").font(.title3.bold())
                        Text(info.summary).lineSpacing(4).lineLimit(expanded ? nil : 5)
                        if info.summary.count > 165 || info.summary.contains("\n") {
                            Button(expanded ? "Show Less" : "Read More") { withAnimation { expanded.toggle() } }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                VStack(alignment:.leading,spacing:12) {
                    if !info.genres.isEmpty { LabeledContent("Genre",value:info.genres.prefix(3).joined(separator:", ")) }
                    if !info.published.isEmpty { LabeledContent("Published",value:info.published) }
                    if let duration = progress.seconds { LabeledContent("Duration",value:readingTime(duration)) }
                    if let isbn = info.identifiers.first(where:{$0.count == 13}) { LabeledContent("ISBN",value:isbn) }
                    LabeledContent("Recording",value:item.book.source)
                    ForEach(display.sources) { source in
                        if let link = source.link {
                            Link(destination:link) { Label(source.provider.rawValue,systemImage:"arrow.up.right.square") }
                        }
                    }
                    DisclosureGroup("Original listing") { BookRow(book:item.book).padding(.top,10) }
                }.font(.subheadline).padding(18).background(.thinMaterial,in:RoundedRectangle(cornerRadius:20))
                VStack(spacing:19) {
                    Button { fix = true } label: { Label("Fix Match",systemImage:"text.magnifyingglass") }
                    Button { metadata.refresh(item.id) } label: { Label("Refresh Metadata",systemImage:"arrow.clockwise") }
                        .disabled(metadata.working.contains(item.id))
                    Button("Remove Bookmark",role:.destructive) { remove = true }
                }
            }.padding(.horizontal,20).padding(.bottom,34)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement:.topBarTrailing) {
            Button { fix = true } label: { Image(systemName:"pencil") }.accessibilityLabel("Fix Match")
        } }
        .sheet(isPresented:$fix) { FixBook(item:item) }
        .sheet(isPresented:$showChapters) {
            NavigationStack {
                List {
                    if !markers.isEmpty {
                        Section("Embedded chapters") {
                            ForEach(markers) { marker in
                                Button(marker.title) { showChapters = false; player.chooseMarker(marker); player.start(item) }
                            }
                        }
                    } else if !info.chapterNames.isEmpty {
                        Section("Audiobook edition") {
                            ForEach(Array(info.chapterNames.enumerated()),id:\.offset) { pair in Text(pair.element) }
                        }
                    }
                    if !tracks.isEmpty {
                        Section("Recording tracks") {
                            ForEach(Array(tracks.enumerated()),id:\.offset) { pair in
                                Button(pair.element.title) {
                                    showChapters = false
                                    player.start(item)
                                    player.jump(pair.offset)
                                }
                            }
                        }
                    }
                }.navigationTitle("Chapters").toolbar { Button("Done") { showChapters = false } }
            }
        }
        .confirmationDialog("Restart from the beginning?",isPresented:$restart,titleVisibility:.visible) {
            Button("Restart",role:.destructive) { player.restart(item) }
        } message: { Text("Your saved listening position for this recording will reset.") }
        .confirmationDialog("Remove this bookmark?",isPresented:$remove,titleVisibility:.visible) {
            Button("Remove Bookmark",role:.destructive) { player.toggleBookmark(item); dismiss() }
        } message: { Text("Listening history and progress will remain.") }
        .onAppear { if !player.isBookmarked(item.id) { dismiss() } }
    }
}
