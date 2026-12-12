import SwiftUI

struct NowPlaying: View {
    @EnvironmentObject private var player: Player
    @State private var drag: Double?
    @State private var chapters = false
    var body: some View {
        NavigationStack {
            if let entry = player.current {
                ScrollView {
                    VStack(spacing:20) {
                        Spine(book:entry.book,width:155).shadow(color:.black.opacity(0.18),radius:17,y:10).padding(.vertical)
                        VStack(spacing:6) {
                            Text(entry.book.title).font(.title2.bold()).multilineTextAlignment(.center)
                            Text(entry.book.author).foregroundStyle(.secondary)
                            Text(player.chapter).font(.subheadline).multilineTextAlignment(.center)
                        }
                        if player.choosingFile {
                            Text("Choose an audio file").font(.headline)
                            Text("This collection has no separate links. The app will request one file at a time from Real-Debrid.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            LazyVStack(spacing:0) {
                                ForEach(Array(entry.book.tracks.enumerated()),id:\.element.id) { index, track in
                                    Button { player.jump(index) } label: {
                                        HStack(spacing:12) {
                                            Image(systemName:"play.circle.fill").font(.title2)
                                            Text(track.title).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                                            Spacer()
                                        }.padding(.vertical,13).contentShape(Rectangle())
                                    }
                                    Divider()
                                }
                            }
                        } else if let problem = player.failure {
                            Label("Failed",systemImage:"exclamationmark.circle").foregroundStyle(.red)
                            Text(problem).multilineTextAlignment(.center)
                            Button("Retry") { player.open() }.buttonStyle(.borderedProminent)
                            if entry.book.tracks.count > 1 {
                                Button("Choose another file") { chapters = true }.buttonStyle(.bordered)
                            }
                        } else if entry.finished {
                            Button("Play again") { player.start(Candidate(book:entry.book)) }.buttonStyle(.borderedProminent)
                        } else if !player.ready {
                            ProgressView(player.status)
                        } else {
                            Text(player.status).font(.caption.bold()).foregroundStyle(.tint)
                            VStack {
                                Slider(value:Binding(get:{min(drag ?? player.elapsed,max(1,player.duration))},set:{drag = $0}),
                                       in:0...max(1,player.duration),onEditingChanged:{ editing in
                                    if !editing, let value = drag { drag = nil; player.seek(value) }
                                }).disabled(player.duration <= 0).accessibilityLabel("Playback position")
                                HStack { Text(clock(drag ?? player.elapsed)); Spacer(); Text(clock(player.duration)) }.font(.caption.monospacedDigit())
                            }
                            HStack {
                                control("backward.end.fill","Previous chapter") { player.advance(-1) }
                                Spacer()
                                control("gobackward.15","Back 15 seconds") { player.seek(player.elapsed-15) }
                                Spacer()
                                Button { player.toggle() } label: {
                                    Image(systemName:player.playing ? "pause.circle.fill":"play.circle.fill").font(.system(size:64))
                                }.accessibilityLabel(player.playing ? "Pause":"Play")
                                Spacer()
                                control("goforward.15","Forward 15 seconds") { player.seek(player.elapsed+15) }
                                Spacer()
                                control("forward.end.fill","Next chapter") { player.advance(1) }
                            }
                            HStack {
                                Menu {
                                    ForEach([0.65,0.75,1,1.1,1.25,1.5,1.75,2,2.5,3],id:\.self) { rate in
                                        Button(rate.formatted() + "×") { player.speed = rate }
                                    }
                                } label: { Label(player.speed.formatted() + "×",systemImage:"speedometer") }
                                Spacer()
                                Button { chapters = true } label: { Label("Chapters",systemImage:"list.bullet") }
                            }.buttonStyle(.bordered)
                        }
                    }.padding(.horizontal,24).padding(.bottom,24)
                }.navigationTitle("Now Playing").navigationBarTitleDisplayMode(.inline)
                 .toolbar {
                     ToolbarItem(placement:.topBarLeading) { HomeButton { player.goHome() } }
                     ToolbarItemGroup(placement:.topBarTrailing) {
                         if let item = player.activeCandidate { BookmarkButton(item:item) }
                         Button { player.closePlayer() } label: { Image(systemName:"xmark") }
                             .accessibilityLabel("Stop and close player")
                     }
                 }
                 .sheet(isPresented:$chapters) {
                     NavigationStack {
                         List {
                             if !player.markers.isEmpty {
                                 Section("In this file") {
                                     ForEach(player.markers) { mark in
                                         Button { player.chooseMarker(mark); chapters = false } label: {
                                             VStack(alignment:.leading) { Text(mark.title); Text(clock(mark.start)).font(.caption) }
                                         }
                                     }
                                 }
                             }
                             if entry.book.tracks.count > 1 || player.markers.isEmpty {
                                 Section("Tracks") {
                                     ForEach(Array(entry.book.tracks.enumerated()),id:\.element.id) { index, track in
                                         Button {
                                             if index == entry.index && player.ready { player.seek(0) } else { player.jump(index) }
                                             chapters = false
                                         } label: {
                                             HStack {
                                                 Text(track.title)
                                                 if index == entry.index { Spacer(); Image(systemName:"waveform") }
                                             }
                                         }
                                     }
                                 }
                             }
                         }.navigationTitle("Chapters").toolbar {
                             ToolbarItem(placement:.topBarLeading) {
                                 HomeButton { chapters = false; player.goHome() }
                             }
                             ToolbarItem(placement:.topBarTrailing) { Button("Done") { chapters = false } }
                         }
                     }
                 }
            } else {
                ContentUnavailableView {
                    Label("Nothing playing",systemImage:"headphones")
                } description: {
                    Text("Choose a recording in Search or My Library.")
                } actions: {
                    if let recent = player.entries.first(where:{ !$0.finished }) {
                        Button("Resume " + recent.book.title) { player.start(Candidate(book:recent.book)) }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Find a book") { player.goHome() }
                }.navigationTitle("Player")
                .toolbar { ToolbarItem(placement:.topBarLeading) { HomeButton { player.goHome() } } }
            }
        }
    }
    private func control(_ icon: String,_ label: String,_ action: @escaping ()->Void) -> some View {
        Button(action:action) { Image(systemName:icon).font(.title2).frame(width:40,height:46) }.accessibilityLabel(label)
    }
}
