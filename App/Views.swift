import SwiftUI

struct RootView: View {
    @EnvironmentObject private var player: Player
    var body: some View {
        TabView(selection:$player.tab) {
            SearchView().id(player.homeID)
                .safeAreaInset(edge:.bottom,spacing:0) { MiniPlayer() }
                .tabItem { Label("Search",systemImage:"magnifyingglass") }.tag(Player.Tab.search)
            LibraryView()
                .safeAreaInset(edge:.bottom,spacing:0) { MiniPlayer() }
                .tabItem { Label("My Library",systemImage:"books.vertical") }.tag(Player.Tab.library)
            NowPlaying()
                .tabItem { Label("Player",systemImage:"play.circle") }.tag(Player.Tab.player)
        }
        .sheet(isPresented:$player.showingAccount) { AccountView() }
    }
}

struct AppearanceMenu: View {
    @AppStorage("appearance") private var appearance = "system"
    var body: some View {
        Menu {
            Picker("Appearance",selection:$appearance) {
                Label("System",systemImage:"iphone").tag("system")
                Label("Light",systemImage:"sun.max").tag("light")
                Label("Dark",systemImage:"moon").tag("dark")
            }
        } label: {
            Image(systemName:"circle.lefthalf.filled")
        }.accessibilityLabel("Appearance").accessibilityValue(appearance.capitalized)
    }
}

struct HomeButton: View {
    var action: () -> Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:5) { Image(systemName:"house"); Text("Home") }
        }.accessibilityLabel("Home")
    }
}

struct BookmarkButton: View {
    @EnvironmentObject private var player: Player
    let item: Candidate
    var showText = false
    var body: some View {
        let saved = player.isBookmarked(item.id)
        Button { player.toggleBookmark(item) } label: {
            HStack(spacing:8) {
                Image(systemName:saved ? "bookmark.fill" : "bookmark")
                if showText { Text(saved ? "Bookmarked" : "Bookmark") }
            }.frame(minWidth:40,minHeight:40).contentShape(Rectangle())
        }
        .accessibilityLabel(saved ? "Remove bookmark" : "Bookmark recording")
        .accessibilityHint("Changes My Library and keeps your listening progress.")
    }
}

struct MiniPlayer: View {
    @EnvironmentObject private var player: Player
    var body: some View {
        if let item = player.current {
            HStack(spacing:4) {
                Button { player.tab = .player } label: {
                    HStack(spacing:12) {
                        Image(systemName:"waveform").font(.title2)
                        VStack(alignment:.leading,spacing:2) {
                            Text(item.book.title).lineLimit(1).font(.subheadline.bold()).foregroundStyle(Color.primary)
                            Text(player.status).lineLimit(1).font(.caption)
                        }
                        Spacer(minLength:0)
                    }.contentShape(Rectangle()).frame(minHeight:48)
                }.accessibilityHint("Open player")
                if player.ready {
                    Button { player.toggle() } label: {
                        Image(systemName:player.playing ? "pause.fill" : "play.fill").frame(width:44,height:44)
                    }.accessibilityLabel(player.playing ? "Pause" : "Play")
                }
                Button { player.closePlayer() } label: {
                    Image(systemName:"xmark").frame(width:44,height:44)
                }.accessibilityLabel("Stop and close player")
            }
            .padding(.leading,18).padding(.trailing,6).padding(.vertical,5)
            .background(.regularMaterial).overlay(alignment:.top) { Divider() }
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject private var player: Player
    var body: some View {
        NavigationStack {
            List {
                ForEach(player.bookmarks) { item in
                    let entry = player.entries.first { $0.id == item.id }
                    HStack(spacing:6) {
                        Button { player.start(item) } label: {
                            VStack(alignment:.leading,spacing:6) {
                                BookRow(book:entry?.book ?? item.book)
                                if let entry { ProgressLabel(entry:entry) }
                                else { Label("Play",systemImage:"play.fill").font(.subheadline) }
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        BookmarkButton(item:item).buttonStyle(.borderless)
                    }.swipeActions {
                        Button("Remove bookmark",role:.destructive) { player.toggleBookmark(item) }
                    }
                }
            }
            .overlay {
                if player.bookmarks.isEmpty {
                    ContentUnavailableView {
                        Label("No bookmarks yet",systemImage:"bookmark")
                    } description: {
                        Text("Tap the bookmark on a recording or in the player to save it here.")
                    } actions: {
                        Button("Find a book") { player.goHome() }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("My Library")
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { HomeButton { player.goHome() } }
                ToolbarItem(placement:.topBarTrailing) { AppearanceMenu() }
            }
        }
    }
}

struct ProgressLabel: View {
    let entry: Entry
    var body: some View {
        if let chapter = entry.embeddedTitle { Text(chapter).font(.caption).lineLimit(1) }
        Text(entry.finished ? "Finished · Play again" : entry.trackID.isEmpty ? "Check preparation" : "Continue · Track \(entry.index + 1) · \(clock(entry.seconds))")
            .font(.subheadline.weight(.medium)).foregroundStyle(.tint)
    }
}

struct HistoryView: View {
    @EnvironmentObject private var player: Player
    var body: some View {
        List(player.entries) { entry in
            let item = Candidate(book:entry.book)
            HStack {
                Button { player.start(item) } label: {
                    VStack(alignment:.leading) {
                        BookRow(book:entry.book)
                        ProgressLabel(entry:entry)
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                BookmarkButton(item:item).buttonStyle(.borderless)
            }
        }.navigationTitle("Listening History")
        .toolbar { ToolbarItem(placement:.topBarTrailing) { HomeButton { player.goHome() } } }
    }
}

func clock(_ value: Double) -> String {
    let seconds = value.isFinite ? max(0,Int(value)) : 0
    return String(format:"%d:%02d:%02d",seconds/3600,(seconds/60)%60,seconds%60)
}

struct Spine: View {
    let book: Recording
    let width: CGFloat
    var body: some View {
        let palette: [Color] = [.teal,.indigo,.orange,.blue,.pink]
        let color = palette[book.title.utf8.reduce(0) { ($0 + Int($1)) % palette.count }]
        ZStack {
            RoundedRectangle(cornerRadius:width/10).fill(LinearGradient(colors:[color, color.opacity(0.4),.black.opacity(0.78)],startPoint:.topLeading,endPoint:.bottomTrailing)).background(Color.black,in:RoundedRectangle(cornerRadius:width/10))
            Rectangle().fill(.white.opacity(0.22)).frame(width:width/35).offset(x:-width*0.36)
            Image(systemName:"waveform").font(.system(size:width*0.48,weight:.light)).foregroundStyle(.white)
        }.frame(width:width,height:width*1.26).accessibilityHidden(true)
    }
}

struct BookRow: View {
    let book: Recording
    var body: some View {
        HStack(spacing:14) {
            Spine(book:book,width:50)
            VStack(alignment:.leading,spacing:4) {
                Text(book.title).font(.headline).lineLimit(3).foregroundStyle(Color.primary)
                if !book.author.isEmpty { Text(book.author).font(.subheadline).foregroundStyle(.secondary) }
                if !book.narrator.isEmpty { Text("Read by " + book.narrator).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Text([book.source,book.format,book.size,book.seeds.map { "\($0) " + ($0 == 1 ? "seeder":"seeders") } ?? ""].filter { !$0.isEmpty }.joined(separator:" · ")).font(.caption.weight(.medium)).foregroundStyle(.tint)
                if !book.searchDetails.isEmpty {
                    Text(book.searchDetails).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical,5)
    }
}
