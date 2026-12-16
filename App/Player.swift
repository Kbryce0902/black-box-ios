import Foundation
import Combine
import AVFoundation
import MediaPlayer
import UIKit
import OSLog

@MainActor final class Player: ObservableObject {
    @Published private(set) var entries: [Entry] = []
    @Published var current: Entry?
    @Published var markers: [Marker] = []
    @Published var elapsed = 0.0
    @Published var duration = 0.0
    @Published var playing = false
    @Published var ready = false
    @Published private(set) var choosingFile = false
    #if targetEnvironment(simulator) && DEBUG
    var simulatedDebrid: Debrid?
    var simulatedAudio: URL?
    #endif
    @Published var status = ""
    @Published var failure: String?
    @Published var storageError: String?
    @Published var speed = 1.0 {
        didSet { if playing { audio.rate = Float(speed) }; publish() }
    }
    enum Tab: Hashable { case search, library, player }
    @Published var tab: Tab = .search
    @Published var homeID = UUID()
    @Published private(set) var bookmarks = [Candidate]()
    private let savedBooks = Bookmarks(url: URL.applicationSupportDirectory.appendingPathComponent("bookmarks.json"))
    @Published var showingAccount = false
    @Published var connected = !Vault.token().isEmpty

    private let shelf = Shelf(url: URL.applicationSupportDirectory.appendingPathComponent("shelf.json"))
    private static let log = Logger(subsystem:"com.kbryce.thelibrary",category:"Playback")
    // Keep the audio engine app-scoped, including after an AVPlayer failure.
    private static func makeAudio() -> AVPlayer {
        let player = AVPlayer()
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        return player
    }
    private var audio = Player.makeAudio()
    private var inBackground = false

    private func activateAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .spokenAudio {
            try session.setCategory(.playback,mode:.spokenAudio)
        }
        try session.setActive(true)
        audio.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
    }

    // Scene changes are not media interruptions. Preserve the player's rate and
    // session across Lock Screen, Home, Control Center and app switching.
    func sceneChanged(background: Bool, active: Bool) {
        inBackground = background
        Self.log.info("Scene background=\(background) active=\(active) playing=\(self.playing) rate=\(self.audio.rate)")
        if !active {
            save()
        } else if ready {
            publish()
        }
    }

    #if targetEnvironment(simulator) && DEBUG
    var backgroundAudioConfigured: Bool {
        audio.audiovisualBackgroundPlaybackPolicy == .continuesIfPossible &&
        AVAudioSession.sharedInstance().category == .playback &&
        AVAudioSession.sharedInstance().mode == .spokenAudio
    }
    #endif
    private var load: Task<Void,Never>?
    private var chapters: Task<Void,Never>?
    private var events = Set<AnyCancellable>()
    private var monitoring: Task<Void,Never>?
    private var pending: Candidate?
    private var generation = UUID()
    private var seeking = false
    private var lastMoved = Date()
    private var renewed = false
    private var lastSave = 0.0
    private var openedAt = Date()
    private var seekToken = UUID()
    private var resumeAfterInterruption = false
    private var readable = true

    var markerIndex: Int { markers.lastIndex { $0.start <= elapsed + 0.05 } ?? 0 }
    var chapter: String {
        if markers.indices.contains(markerIndex) { return markers[markerIndex].title }
        guard let c = current, c.book.tracks.indices.contains(c.index) else { return "" }
        return c.book.tracks[c.index].title
    }

    init() {
        do { entries = try shelf.read() }
        catch { readable = false; storageError = "Couldn’t open saved progress. The original file has been preserved." }
        do { bookmarks = try savedBooks.read() }
        catch { storageError = "Couldn’t open your bookmarks. The original file has been preserved." }
        remoteControls()
        let nc = NotificationCenter.default
        nc.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
                if type == AVAudioSession.InterruptionType.began.rawValue {
                    Self.log.info("Audio interruption began; playing=\(self.playing)")
                    self.resumeAfterInterruption = self.playing
                    self.pause()
                } else {
                    let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    if self.resumeAfterInterruption && AVAudioSession.InterruptionOptions(rawValue:options).contains(.shouldResume) { self.play() }
                    self.resumeAfterInterruption = false
                }
            }.store(in:&events)
        nc.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    Self.log.info("Audio output disconnected")
                    self?.resumeAfterInterruption = false
                    self?.pause()
                }
            }.store(in:&events)
        nc.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let item = note.object as? AVPlayerItem, item === self.audio.currentItem, self.ready else { return }
                self.endOfTrack()
            }.store(in:&events)
        nc.publisher(for: .AVPlayerItemFailedToPlayToEndTime).receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let item = note.object as? AVPlayerItem, item === self.audio.currentItem, self.ready else { return }
                self.recover()
            }.store(in:&events)
    }

    private func write() {
        guard readable else { return }
        do { try shelf.write(entries) } catch { storageError = "Couldn’t save progress. Check free space." }
    }

    func save() {
        guard var item = current else { return }
        if ready && !seeking && !item.finished && audio.currentItem?.status == .readyToPlay {
            let value = audio.currentTime().seconds
            if value.isFinite && value >= 0 { elapsed = value }
        }
        if !item.trackID.isEmpty && !item.finished { item.mark(item.trackID,elapsed) }
        if ready && markers.indices.contains(markerIndex) && !item.finished {
            let mark = markers[markerIndex]
            item.embeddedTitle = mark.title
            if item.embeddedPositions == nil { item.embeddedPositions = [:] }
            item.embeddedPositions?[item.trackID + "/" + String(mark.start)] = elapsed
        }
        if item.book.torrentID == nil && item.book.tracks.isEmpty { return }
        current = item
        entries.removeAll { $0.id == item.id }
        entries.insert(item, at:0)
        lastSave = elapsed
        write()
    }

    var activeCandidate: Candidate? {
        guard let item = current else { return nil }
        var source = pending ?? Candidate(book:item.book)
        source.book = item.book
        return source
    }

    func isBookmarked(_ id: String) -> Bool {
        bookmarks.contains { $0.id == id }
    }

    func toggleBookmark(_ candidate: Candidate) {
        do { bookmarks = try savedBooks.toggle(candidate) }
        catch { storageError = "Couldn’t save this bookmark change. Your listening position is separate." }
    }

    func goHome() {
        homeID = UUID()
        tab = .search
    }

    func closePlayer() {
        save()
        reset()
        current = nil
        pending = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        if tab == .player { goHome() }
    }

    private func reset() {
        generation = UUID()
        load?.cancel()
        chapters?.cancel()
        monitoring?.cancel()
        audio.pause()
        audio.replaceCurrentItem(with:nil)
        if audio.status == .failed { audio = Self.makeAudio() }
        playing = false
        ready = false
        choosingFile = false
        seeking = false
        markers = []
        duration = 0
        failure = nil
    }

    func restart(_ item:Candidate) {
        if current?.id == item.id { closePlayer() }
        if let index = entries.firstIndex(where: { $0.id == item.id }) {
            let old = entries[index]
            var fresh = Entry(book:old.book)
            fresh.individualTransfers = old.individualTransfers
            fresh.trackID = old.book.tracks.first?.id ?? ""
            entries[index] = fresh
            write()
        }
        start(item)
    }

    func start(_ candidate: Candidate) {
        if current?.id == candidate.id, current?.finished == false, failure == nil {
            tab = .player
            if ready && !playing { play() }
            return
        }
        save()
        reset()
        pending = candidate
        var item = entries.first { $0.id == candidate.id } ?? Entry(book:candidate.book)
        if item.finished {
            let ids = item.individualTransfers
            item = Entry(book:item.book)
            item.individualTransfers = ids
        }
        current = item
        elapsed = item.seconds
        tab = .player
        open()
    }

    func open(refresh: Bool = false) {
        reset()
        guard var entry = current else { return }
        let run = generation
        let candidate = pending
        let extend = current?.book.torrentID != nil || refresh || UIApplication.shared.applicationState != .active
        renewed = refresh
        status = refresh ? "Refreshing playback link…" : "Preparing…"
        load = Task { [weak self] in
            guard let self, self.generation == run, !Task.isCancelled else { return }
            // Keep the handoff to the next track alive while the phone is locked.
            var background: UIBackgroundTaskIdentifier = .invalid
            if extend {
                background = UIApplication.shared.beginBackgroundTask(withName:"Open chapter") {
                    if background != .invalid {
                        UIApplication.shared.endBackgroundTask(background)
                        background = .invalid
                    }
                }
            }
            defer {
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            }
            var loadingAudio = false
            do {
                var parent: Transfer?
                #if targetEnvironment(simulator) && DEBUG
                let rd = simulatedDebrid ?? Debrid(token:Vault.token())
                #else
                let rd = Debrid(token:Vault.token())
                #endif
                let report: (String) async -> Void = { [weak self] message in
                    await MainActor.run {
                        guard let self, self.generation == run else { return }
                        self.status = "Preparing · " + message
                    }
                }
                if entry.book.source != "LibriVox" {
                    if entry.book.torrentID == nil, let candidate {
                        status = "Sending to Real-Debrid…"
                        let id = try await rd.submit(candidate)
                        try Task.checkCancellation()
                        entry.book.torrentID = id
                        current = entry
                        save()
                    }
                    guard let id = entry.book.torrentID else { throw Problem("Choose the recording again.") }
                    let transfer = try await rd.prepare(id,report:report)
                    try Task.checkCancellation()
                    let files = transfer.audioFiles
                    guard !files.isEmpty else {
                        throw Problem("No separate audio files found. An archive-only torrent needs a different recording.")
                    }
                    parent = transfer
                    let prior = entry.book.tracks
                    entry.book.tracks = files.map { file in
                        var track = file.track
                        track.duration = prior.first { $0.id == track.id }?.duration
                        return track
                    }
                    if entry.book.source == "Magnet", let name = transfer.filename { entry.book.title = name }
                    let needsSelection = files.count > 1 && transfer.individualLink(for:files[0]) == nil
                    if needsSelection && !files.contains(where:{ String($0.id) == entry.trackID }) {
                        entry.trackID = ""
                        current = entry
                        elapsed = 0
                        save()
                        status = "Choose an audio file"
                        choosingFile = true
                        return
                    }
                } else if refresh {
                    let id = String(entry.id.dropFirst(3))
                    if let updated = try await Catalog.libre(id,field:"id").first(where: { $0.id == entry.id }) { entry.book = updated }
                    try Task.checkCancellation()
                }
                guard !entry.book.tracks.isEmpty else { throw Problem("No audio chapters available.") }
                let track = entry.book.tracks[entry.index]
                entry.trackID = track.id
                current = entry
                elapsed = entry.seconds
                save()
                status = "Opening audio…"
                let url: URL
                if let direct = track.direct { url = direct }
                else if let parent, let id = entry.book.torrentID,
                        let file = parent.audioFiles.first(where:{ String($0.id) == track.id }) {
                    let source = candidate ?? Candidate(book:entry.book)
                    let stream = try await rd.playbackURL(parent:parent,parentID:id,file:file,
                        source:source,savedID:entry.individualTransfers?[track.id],
                        remember:{ [weak self] transferID in
                            await MainActor.run {
                                guard let self, self.generation == run, var item = self.current else { return }
                                var saved = item.individualTransfers ?? [:]
                                saved[track.id] = transferID
                                item.individualTransfers = saved
                                self.current = item
                                self.save()
                            }
                        },report:report)
                    #if targetEnvironment(simulator) && DEBUG
                    url = simulatedAudio ?? stream
                    #else
                    url = stream
                    #endif
                }
                else { throw Problem("This chapter has no link.") }
                try Task.checkCancellation()
                status = "Opening audio…"
                try activateAudioSession()
                let asset = AVURLAsset(url:url)
                let item = AVPlayerItem(asset:asset)
                item.audioTimePitchAlgorithm = .timeDomain
                audio.replaceCurrentItem(with:item)
                loadingAudio = true
                for _ in 0..<400 {
                    if item.status != .unknown { break }
                    try await Task.sleep(nanoseconds:100_000_000)
                }
                guard item.status == .readyToPlay else { throw Problem("Stream failed to load.") }
                // Audiobook containers sometimes include a cover-art video track.
                // This is an audio player: don't let a visual track dictate lock-screen playback.
                for track in item.tracks where track.assetTrack?.mediaType == .video {
                    track.isEnabled = false
                }
                let length = item.duration.seconds
                duration = length.isFinite && length > 0 ? length : (track.duration ?? 0)
                if duration > 0 { current?.book.tracks[entry.index].duration = duration }
                if elapsed > 0 {
                    if duration > 0 { elapsed = min(elapsed,max(0,duration-0.1)) }
                    let ok = await audio.seek(to: CMTime(seconds:elapsed,preferredTimescale:60000),toleranceBefore:.zero,toleranceAfter:.zero)
                    try Task.checkCancellation()
                    guard ok else { throw Problem("Couldn’t restore the listening position.") }
                }
                try Task.checkCancellation()
                openedAt = Date()
                ready = true
                play()
                observe(run)
                if url.pathExtension.lowercased() == "m4b" || entry.book.format.uppercased().contains("M4B") || entry.book.tracks.count == 1 || track.direct == nil {
                    readMarkers(asset,run,checkBox: url.pathExtension.lowercased() == "m4b" || entry.book.format.uppercased().contains("M4B") || (track.direct == nil && entry.book.tracks.count == 1))
                }
            } catch {
                guard !Task.isCancelled, generation == run else { return }
                if loadingAudio && !refresh { recover() }
                else { failure = error.localizedDescription; status = "Failed" }
            }
        }
    }

    private func readMarkers(_ asset: AVURLAsset, _ run: UUID, checkBox: Bool) {
        chapters = Task {
            if checkBox && asset.url.isFileURL, let local = try? await ChapterList.load(asset.url), !local.isEmpty {
                guard generation == run else { return }
                markers = local
                publish()
                return
            }
            let groups = (try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages:Locale.preferredLanguages + ["und"])) ?? []
            var result = [Marker]()
            for group in groups {
                guard !Task.isCancelled else { return }
                let time = group.timeRange.start.seconds
                guard time.isFinite, time >= 0, result.last?.start != time else { continue }
                var name = "Chapter \(result.count+1)"
                if let title = group.items.first(where: { $0.commonKey == .commonKeyTitle }),
                   let text = try? await title.load(.stringValue), !text.isEmpty { name = text }
                result.append(Marker(title:name,start:time))
            }
            if result.isEmpty && checkBox { result = (try? await ChapterList.load(asset.url)) ?? [] }
            if generation == run { markers = result; publish() }
        }
    }

    private func observe(_ run: UUID) {
        monitoring = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:500_000_000)
                guard let self, self.generation == run, self.ready else { return }
                if self.audio.currentItem?.status == .failed || self.audio.status == .failed { self.recover(); return }
                guard self.playing, !self.seeking else { continue }
                let value = self.audio.currentTime().seconds
                if let d = self.audio.currentItem?.duration.seconds, d.isFinite && d > 0 { self.duration = d }
                if value.isFinite && value >= 0 && value != self.elapsed {
                    let prior = self.markerIndex
                    self.elapsed = value
                    self.lastMoved = Date()
                    if Date().timeIntervalSince(self.openedAt) > 30 { self.renewed = false }
                    if abs(value-self.lastSave) >= (self.inBackground ? 5 : 2) { self.save() }
                    if prior != self.markerIndex { self.publish(); self.save() }
                    self.status = "Playing"
                } else if Date().timeIntervalSince(self.lastMoved) > 25 { self.recover(); return }
                else if self.audio.timeControlStatus == .waitingToPlayAtSpecifiedRate { self.status = "Buffering…" }
            }
        }
    }

    private func recover() {
        save()
        if renewed {
            reset()
            status = "Failed"
            failure = "Audio stopped after refreshing the stream. Check the connection or try another recording."
        } else { open(refresh:true) }
    }
    func play() {
        guard ready else { return }
        do { try activateAudioSession() }
        catch { failure = error.localizedDescription; return }
        lastMoved = Date()
        playing = true
        audio.playImmediately(atRate:Float(speed))
        status = "Playing"
        publish()
    }
    func pause() {
        guard ready else { return }
        audio.pause()
        playing = false
        status = "Ready · Paused"
        save()
        publish()
    }
    func toggle() { if playing { pause() } else { play() } }
    func seek(_ offset: Double) {
        guard ready, offset.isFinite else { return }
        let run = generation
        elapsed = max(0,min(offset,duration > 0 ? duration : offset))
        seeking = true
        seekToken = UUID()
        let seekID = seekToken
        save()
        audio.seek(to: CMTime(seconds:elapsed,preferredTimescale:60000),toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] done in
            Task { @MainActor in
                guard let self, self.generation == run, self.seekToken == seekID else { return }
                if !done { self.recover(); return }
                self.seeking = false
                self.lastMoved = Date()
                self.save()
                self.publish()
            }
        }
    }
    func jump(_ index: Int, resume: Bool = true) {
        guard let item = current, item.book.tracks.indices.contains(index) else { return }
        save()
        let id = item.book.tracks[index].id
        elapsed = resume ? (current?.positions[id] ?? 0) : 0
        current?.mark(id,elapsed)
        open()
        save()
    }
    func chooseMarker(_ mark: Marker) {
        guard let item = current else { return }
        let key = item.trackID + "/" + String(mark.start)
        let previous = item.embeddedPositions?[key]
        seek(markers[markerIndex].id == mark.id ? mark.start : (previous ?? mark.start))
    }
    func advance(_ delta: Int) {
        guard let item = current, ready else { return }
        if markers.indices.contains(markerIndex + delta) { seek(markers[markerIndex+delta].start) }
        else if item.book.tracks.indices.contains(item.index+delta) { jump(item.index+delta,resume:false) }
        else if delta < 0 { seek(0) }
    }
    private func endOfTrack() {
        guard let item = current else { return }
        if item.book.tracks.indices.contains(item.index+1) { jump(item.index+1,resume:false) }
        else {
            pause()
            current?.finished = true
            save()
            ready = false
            status = "Finished"
            monitoring?.cancel()
        }
    }
    private func publish() {
        guard let item = current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: chapter.isEmpty ? item.book.title : chapter,
            MPMediaItemPropertyAlbumTitle: item.book.title,
            MPMediaItemPropertyArtist: item.book.author,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? speed : 0.0]
    }
    private func remoteControls() {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        func bind(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player)->Void) {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        bind(center.playCommand) { $0.play() }
        bind(center.pauseCommand) { $0.pause() }
        bind(center.togglePlayPauseCommand) { $0.toggle() }
        bind(center.skipForwardCommand) { $0.seek($0.elapsed+15) }
        bind(center.skipBackwardCommand) { $0.seek($0.elapsed-15) }
        bind(center.nextTrackCommand) { $0.advance(1) }
        bind(center.previousTrackCommand) { $0.advance(-1) }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let value = event.positionTime
            Task { @MainActor in self?.seek(value) }
            return .success
        }
    }
}
