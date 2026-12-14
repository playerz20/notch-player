import AppKit

enum PlaybackCommand: String, CaseIterable {
    case previous = "previous track"
    case toggle = "playpause"
    case next = "next track"
}

enum TrackArtwork: Equatable {
    case remote(URL)
    case embedded(Data)
}

struct TrackKey: Hashable {
    let source: PlaybackSource
    let id: String
    var document: String? = nil
}

struct BrowserTab: Equatable {
    let windowID: String
    let index: Int32
}

struct Track: Equatable {
    let key: TrackKey
    let title: String
    let artist: String
    var artwork: TrackArtwork?
    let playing: Bool
}

struct PlaybackSnapshot {
    var track: Track
    var duration: Double? = nil
    var position: Double? = nil
    var canSeek = true
    var tab: BrowserTab? = nil
    let sampledAt = ProcessInfo.processInfo.systemUptime
}

struct PlaybackError: Error {
    let code: Int
    let message: String

    init(_ error: NSDictionary?) {
        code = error?[NSAppleScript.errorNumber] as? Int ?? 0
        message = error?[NSAppleScript.errorMessage] as? String ?? "Не удалось выполнить команду"
    }
}

enum PlaybackSource: CaseIterable {
    case spotify, music, soundCloudChrome, soundCloudSafari

    var name: String {
        switch self {
        case .spotify: return "Spotify"
        case .music: return "Apple Music"
        case .soundCloudChrome: return "SoundCloud · Chrome"
        case .soundCloudSafari: return "SoundCloud · Safari"
        }
    }

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        case .soundCloudChrome: return "com.google.Chrome"
        case .soundCloudSafari: return "com.apple.Safari"
        }
    }

    var isBrowser: Bool { self == .soundCloudChrome || self == .soundCloudSafari }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    func read(previous: PlaybackSnapshot?) throws -> PlaybackSnapshot? {
        if isBrowser { return try readSoundCloud(previous: previous) }

        let reply = try script(Self.musicReadBody(for: self, previous: previous))
        guard reply.numberOfItems == 7,
              let id = reply.atIndex(1)?.stringValue, !id.isEmpty,
              let title = reply.atIndex(2)?.stringValue, !title.isEmpty else { return nil }

        let key = TrackKey(source: self, id: id)
        let art = reply.atIndex(4)
        let artwork: TrackArtwork?
        if self == .spotify {
            artwork = Self.remoteArtwork(art?.stringValue)
        } else if let art = art, art.descriptorType != DescType(typeType), !art.data.isEmpty {
            artwork = .embedded(art.data)
        } else {
            artwork = previous?.track.key == key ? previous?.track.artwork : nil
        }

        let track = Track(key: key, title: title, artist: reply.atIndex(3)?.stringValue ?? "",
                          artwork: artwork, playing: reply.atIndex(5)?.booleanValue ?? false)
        let duration = reply.atIndex(6)?.doubleValue ?? 0
        let position = reply.atIndex(7)?.doubleValue ?? -1
        return PlaybackSnapshot(track: track,
                                duration: duration.isFinite && duration > 0 ? duration : nil,
                                position: position.isFinite && position >= 0 ? position : nil)
    }

    static func musicReadBody(for source: Self, previous: PlaybackSnapshot?) -> String {
        let artwork: String
        if source == .spotify {
            artwork = "set coverImage to artwork url of activeTrack"
        } else {
            let artworkID = previous?.track.artwork == nil ? "" : previous?.track.key.id ?? ""
            artwork = """
            if songID is not \(scriptString(artworkID)) then
                set coverImage to raw data of artwork 1 of activeTrack
            end if
            """
        }
        let duration = source == .spotify ? "(duration of activeTrack) / 1000" : "duration of activeTrack"
        return """
        set playbackState to player state
        \(source == .music ? "if playbackState is stopped then return {}" : "")
        try
            set activeTrack to current track
            set songID to (\(source.trackIDProperty) of activeTrack) as text
            set songName to name of activeTrack
        on error messageText number errorCode
            if errorCode is -1728 or errorCode is -10000 then return {}
            error messageText number errorCode
        end try
        set songArtist to ""
        set coverImage to missing value
        set songDuration to 0
        set songPosition to -1
        try
            set songArtist to artist of activeTrack
        end try
        try
            \(artwork)
        end try
        try
            set songDuration to \(duration)
            set songPosition to player position
        end try
        return {songID, songName, songArtist, coverImage, playbackState is playing, songDuration, songPosition}
        """
    }

    func send(_ command: PlaybackCommand, to snapshot: PlaybackSnapshot) throws {
        if isBrowser {
            _ = try controlSoundCloud(snapshot, action: command.rawValue)
        } else {
            _ = try script(command.rawValue)
        }
    }

    func seek(to seconds: Double, in snapshot: PlaybackSnapshot) throws -> Bool {
        if isBrowser {
            return try controlSoundCloud(snapshot, action: "seek", seconds: seconds)
        }
        let id = Self.scriptString(snapshot.track.key.id)
        let reply = try script(Self.musicSeekBody(for: self, id: id, seconds: seconds))
        return reply.booleanValue
    }

    static func musicSeekBody(for source: Self, id: String, seconds: Double) -> String {
        """
        if ((\(source.trackIDProperty) of current track) as text) is not \(id) then return false
        set player position to \(seconds)
        return true
        """
    }

    private var trackIDProperty: String { self == .music ? "persistent ID" : "id" }

    func script(_ body: String) throws -> NSAppleEventDescriptor {
        guard isRunning else { return .null() }
        let source = wrappedScript(body)
        var error: NSDictionary?
        guard let descriptor = NSAppleScript(source: source)?.executeAndReturnError(&error) else {
            throw PlaybackError(error)
        }
        return descriptor
    }

    func wrappedScript(_ body: String) -> String {
        """
        if application id "\(bundleID)" is not running then return
        with timeout of 3 seconds
            tell application id "\(bundleID)"
                \(body)
            end tell
        end timeout
        """
    }

    static func scriptString(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    static func remoteArtwork(_ value: String?) -> TrackArtwork? {
        guard let value = value, let url = URL(string: value),
              url.scheme == "https", url.host != nil else { return nil }
        return .remote(url)
    }
}
