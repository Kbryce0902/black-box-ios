import SwiftUI

struct RootView: View {
    @EnvironmentObject private var player: Player
    var body: some View {
        TabView {
            SearchView().tabItem { Label("Search",systemImage:"magnifyingglass") }
            NavigationStack {
                List {
                    if player.entries.isEmpty {
                        ContentUnavailableView("Your library is empty",systemImage:"books.vertical",description:Text("Choose a recording and press Play to save it here."))
                    }
                    ForEach(player.entries) { entry in
                        Button { player.start(Candidate(book:entry.book)) } label: {
                            VStack(alignment:.leading,spacing:8) {
                                BookRow(book:entry.book)
                                if let chapter = entry.embeddedTitle { Text(chapter).font(.caption).lineLimit(1) }
                                Text(entry.finished ? "Finished · Play again" : entry.trackID.isEmpty ? "Check preparation" : "Continue · Track \(entry.index + 1) · \(clock(entry.seconds))")
                                    .font(.subheadline.weight(.medium))
                            }
                        }.swipeActions {
                            Button("Remove",role:.destructive) { player.remove(entry.id) }
                        }
                    }
                }.navigationTitle("My Library")
            }.tabItem { Label("My Library",systemImage:"books.vertical") }
        }
        .safeAreaInset(edge:.bottom) {
            if let item = player.current {
                HStack {
                    Button { player.showingPlayer = true } label: {
                        HStack {
                            Image(systemName:"waveform").font(.title2)
                            VStack(alignment:.leading) {
                                Text(item.book.title).lineLimit(1).bold().foregroundStyle(.primary)
                                Text(player.status).lineLimit(1).font(.caption)
                            }
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    if player.ready {
                        Button { player.toggle() } label: { Image(systemName:player.playing ? "pause.fill":"play.fill").frame(width:44,height:44) }
                    }
                }.padding(.horizontal,20).padding(.vertical,6).background(.regularMaterial)
            }
        }
        .sheet(isPresented:$player.showingPlayer) { NowPlaying() }
        .sheet(isPresented:$player.showingAccount) { AccountView() }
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
                Text([book.source,book.format,book.size].filter { !$0.isEmpty }.joined(separator:" · ")).font(.caption.weight(.medium)).foregroundStyle(.tint)
            }
        }.padding(.vertical,5)
    }
}
