import AppKit
import Combine

final class HoverState: ObservableObject {
    @Published var hovering = false
}

final class PlaybackController: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var status = "Ожидание Spotify или Apple Music"
    @Published private(set) var issue: String?
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var canSeek = false
    @Published private(set) var isScrubbing = false
    let hoverStates = Dictionary(uniqueKeysWithValues: PlaybackCommand.allCases.map { ($0, HoverState()) })

    private struct SourceState {
        var snapshot: PlaybackSnapshot?
        var error: PlaybackError?
        var activity = 0
        var revision = 0
        var fetching = false
        var needsRefresh = false
    }

    private static let browserPreference = "soundCloudBrowsers"
    private let queue = DispatchQueue(label: "local.notchplayer.playback", qos: .userInitiated)
    private var sources = Dictionary(uniqueKeysWithValues: PlaybackSource.allCases.map { ($0, SourceState()) })
    private var activity = 0
    private var timer: Timer?
    private var progressTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var current: PlaybackSnapshot?
    private var positionAnchor = 0.0
    private var anchorTime = ProcessInfo.processInfo.systemUptime
    private var scrubKey: TrackKey?
    private var seekGeneration = 0
    private var seeking = false
    private var imageTask: URLSessionDataTask?
    private var soundCloudBrowsers = Set(UserDefaults.standard.stringArray(forKey: browserPreference) ?? [])

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let source = PlaybackSource.allCases.first(where: { $0.bundleID == app.bundleIdentifier })
                else { return }
                if name == NSWorkspace.didTerminateApplicationNotification {
                    self?.clear(source)
                }
                self?.refresh(source, force: true)
                self?.showActiveTrack()
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] notification in
            self?.spotifyChanged(notification)
        })
        refreshAll()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in self?.refreshAll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let progressTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateProgress() }
        RunLoop.main.add(progressTimer, forMode: .common)
        self.progressTimer = progressTimer
    }

    func isSoundCloudEnabled(in source: PlaybackSource) -> Bool {
        soundCloudBrowsers.contains(source.bundleID)
    }

    func toggleSoundCloud(in source: PlaybackSource) {
        if soundCloudBrowsers.remove(source.bundleID) != nil {
            clear(source)
        } else {
            soundCloudBrowsers.insert(source.bundleID)
            refresh(source, force: true)
        }
        UserDefaults.standard.set(soundCloudBrowsers.sorted(), forKey: Self.browserPreference)
        showActiveTrack()
    }

    private func clear(_ source: PlaybackSource) {
        let previous = sources[source, default: SourceState()]
        sources[source] = SourceState(revision: previous.revision + 1, fetching: previous.fetching)
    }

    private func refreshAll() {
        for source in PlaybackSource.allCases {
            refresh(source)
        }
        showActiveTrack()
    }

    private func refresh(_ source: PlaybackSource, force: Bool = false) {
        guard !source.isBrowser || isSoundCloudEnabled(in: source) else { return }
        let state = sources[source, default: SourceState()]
        guard source.isRunning else {
            if state.fetching || state.snapshot != nil || state.error != nil { clear(source) }
            return
        }
        if state.fetching {
            if force { sources[source]?.needsRefresh = true }
            return
        }

        sources[source]?.fetching = true
        queue.async { [weak self] in
            let result = Result { try source.read(previous: state.snapshot) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                let latest = self.sources[source, default: SourceState()]
                self.sources[source]?.fetching = false
                self.sources[source]?.needsRefresh = false
                if state.revision == latest.revision {
                    switch result {
                    case .success(let snapshot):
                        self.update(source, with: snapshot)
                    case .failure(let error):
                        self.update(source, with: nil, error: error as? PlaybackError ?? PlaybackError(nil))
                    }
                }
                if latest.needsRefresh { self.refresh(source) }
            }
        }
    }

    private func spotifyChanged(_ notification: Notification) {
        let source = PlaybackSource.spotify
        guard source.isRunning else { return }
        sources[source]?.revision += 1
        if let info = notification.userInfo,
           let id = info["Track ID"] as? String, !id.isEmpty,
           let title = info["Name"] as? String, !title.isEmpty,
           let artist = info["Artist"] as? String {
            let key = TrackKey(source: source, id: id)
            let previous = sources[source]?.snapshot
            let sameTrack = previous?.track.key == key
            let playbackState = (info["Player State"] as? String)?.lowercased()
            let track = Track(key: key, title: title, artist: artist,
                              artwork: PlaybackSource.remoteArtwork(info["Artwork URL"] as? String)
                                ?? (sameTrack ? previous?.track.artwork : nil),
                              playing: playbackState.map { $0 == "playing" } ?? (sameTrack && previous?.track.playing == true))
            let snapshot = PlaybackSnapshot(track: track, duration: sameTrack ? previous?.duration : nil,
                                            position: sameTrack ? previous.flatMap(estimatedPosition) : nil)
            update(source, with: snapshot)
        }
        refresh(source, force: true)
    }

    private func update(_ source: PlaybackSource, with snapshot: PlaybackSnapshot?, error: PlaybackError? = nil) {
        let old = sources[source]?.snapshot?.track
        if let track = snapshot?.track, track.playing, old?.playing != true || old?.key != track.key {
            activity += 1
            sources[source]?.activity = activity
        }
        sources[source]?.snapshot = snapshot
        sources[source]?.error = error
        showActiveTrack()
    }

    private func showActiveTrack() {
        let ordered = PlaybackSource.allCases.compactMap { source -> SourceState? in
            guard let state = sources[source], state.snapshot != nil else { return nil }
            return state
        }.sorted { $0.activity > $1.activity }
        let retained = current.flatMap { sources[$0.track.key.source]?.snapshot }
        let next = ordered.first { $0.snapshot?.track.playing == true }?.snapshot
            ?? retained ?? ordered.first?.snapshot
        let previous = current
        current = next
        if next?.track.key != track?.key {
            scrubKey = nil
            isScrubbing = false
            seeking = false
            seekGeneration += 1
            duration = next?.duration ?? 0
            setPosition(next.flatMap(estimatedPosition) ?? 0)
        } else if next?.sampledAt != previous?.sampledAt {
            duration = next?.duration ?? 0
            if !isScrubbing && !seeking {
                setPosition(next.flatMap(estimatedPosition) ?? position)
            }
        }
        canSeek = next?.canSeek == true && next?.position != nil && duration > 0
        if track?.artwork != next?.track.artwork {
            updateArtwork(next?.track.artwork)
        }
        if track != next?.track { track = next?.track }

        let message: String
        if let source = next?.track.key.source {
            message = "Источник: \(source.name)"
        } else {
            message = soundCloudBrowsers.isEmpty
                ? "Ожидание Spotify или Apple Music"
                : "Ожидание Spotify, Apple Music или SoundCloud"
        }
        if status != message { status = message }

        var issueMessage: String?
        if let source = PlaybackSource.allCases.first(where: { sources[$0]?.error != nil }),
           let error = sources[source]?.error {
            if error.code == -1743 {
                issueMessage = "\(source.name): разреши управление в разделе «Автоматизация»"
            } else if source.isBrowser && error.message.localizedCaseInsensitiveContains("JavaScript") {
                issueMessage = "\(source.name): проверь настройку JavaScript из событий Apple"
            } else {
                issueMessage = "\(source.name): \(error.message)"
            }
        }
        if issue != issueMessage { issue = issueMessage }
    }

    private func estimatedPosition(_ snapshot: PlaybackSnapshot) -> Double? {
        guard let position = snapshot.position else { return nil }
        let elapsed = snapshot.track.playing ? ProcessInfo.processInfo.systemUptime - snapshot.sampledAt : 0
        return position + elapsed
    }

    private func setPosition(_ seconds: Double) {
        positionAnchor = min(duration, max(0, seconds))
        anchorTime = ProcessInfo.processInfo.systemUptime
        if position != positionAnchor { position = positionAnchor }
    }

    private func updateProgress() {
        guard !isScrubbing, duration > 0, track?.playing == true else { return }
        let next = min(duration, positionAnchor + ProcessInfo.processInfo.systemUptime - anchorTime)
        if position != next { position = next }
    }

    func updateScrub(fraction: Double) {
        guard canSeek, fraction.isFinite, let key = track?.key else { return }
        if !isScrubbing {
            isScrubbing = true
            scrubKey = key
        }
        guard scrubKey == key else { return }
        position = max(0, min(1, fraction)) * duration
    }

    func finishScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        let key = scrubKey
        scrubKey = nil
        guard canSeek, let snapshot = current, key == snapshot.track.key else {
            setPosition(current.flatMap(estimatedPosition) ?? 0)
            return
        }
        let target = position
        setPosition(target)
        seeking = true
        seekGeneration += 1
        let generation = seekGeneration
        let source = snapshot.track.key.source
        sources[source]?.revision += 1
        queue.async { [weak self] in
            let result = Result { try source.seek(to: target, in: snapshot) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.sources[source]?.revision += 1
                if self.seekGeneration == generation {
                    self.seeking = false
                    if case .success(true) = result {
                        self.setPosition(target)
                    } else {
                        self.setPosition(snapshot.position ?? 0)
                    }
                }
                self.refresh(source, force: true)
            }
        }
    }

    func command(_ command: PlaybackCommand) {
        guard let snapshot = current else { return }
        let source = snapshot.track.key.source
        sources[source]?.revision += 1
        queue.async { [weak self] in
            let result = Result { try source.send(command, to: snapshot) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.sources[source]?.revision += 1
                if self.track?.key == snapshot.track.key, case .failure(let error) = result {
                    self.issue = "\(source.name): \((error as? PlaybackError)?.message ?? error.localizedDescription)"
                }
                self.refresh(source, force: true)
            }
        }
    }

    private func updateArtwork(_ cover: TrackArtwork?) {
        imageTask?.cancel()
        imageTask = nil
        artwork = nil
        switch cover {
        case .embedded(let data):
            artwork = NSImage(data: data)
        case .remote(let url):
            imageTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                guard let data = data, let image = NSImage(data: data) else { return }
                DispatchQueue.main.async {
                    guard self?.track?.artwork == cover else { return }
                    self?.artwork = image
                }
            }
            imageTask?.resume()
        case nil:
            break
        }
    }
}
