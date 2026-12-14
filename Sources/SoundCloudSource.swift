import Foundation

private struct SoundCloudPlayback: Decodable {
    let id: String
    let document: String
    let title: String
    let artist: String
    let artworkURL: String?
    let playing: Bool
    let duration: Double?
    let position: Double?
    let canSeek: Bool
}

private struct SoundCloudAction: Encodable {
    let id: String
    let document: String
    let action: String
    let seconds: Double?
}

extension PlaybackSource {
    private static let soundCloudJavaScript: String? = {
        guard let url = Bundle.main.url(forResource: "SoundCloud", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    func readSoundCloud(previous: PlaybackSnapshot?) throws -> PlaybackSnapshot? {
        let reply = try script(soundCloudReadBody())
        let readings = (0..<reply.numberOfItems).compactMap { offset -> PlaybackSnapshot? in
            guard let row = reply.atIndex(offset + 1), row.numberOfItems == 3,
                  let windowID = row.atIndex(1)?.stringValue, !windowID.isEmpty,
                  let tabIndex = row.atIndex(2)?.int32Value, tabIndex > 0,
                  let bytes = row.atIndex(3)?.stringValue?.data(using: .utf8),
                  let reading = try? JSONDecoder().decode(SoundCloudPlayback.self, from: bytes)
            else { return nil }
            return PlaybackSnapshot(
                track: Track(key: TrackKey(source: self, id: reading.id, document: reading.document),
                             title: reading.title, artist: reading.artist,
                             artwork: Self.remoteArtwork(reading.artworkURL), playing: reading.playing),
                duration: reading.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                position: reading.position.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                canSeek: reading.canSeek,
                tab: BrowserTab(windowID: windowID, index: tabIndex)
            )
        }

        let lastDocument = readings.first { $0.track.key.document == previous?.track.key.document }
        return lastDocument.flatMap { $0.track.playing ? $0 : nil }
            ?? readings.first { $0.track.playing }
            ?? lastDocument ?? readings.first
    }

    func controlSoundCloud(_ snapshot: PlaybackSnapshot, action: String, seconds: Double? = nil) throws -> Bool {
        let reply = try script(soundCloudControlBody(snapshot, action: action, seconds: seconds))
        return reply.booleanValue
    }

    func soundCloudReadBody() throws -> String {
        let expression = try soundCloudExpression()
        let call = soundCloudCall(expression, tab: "browserTab")
        let windowFilter = self == .soundCloudChrome ? "if mode of browserWindow is \"normal\" then" : ""
        let endFilter = self == .soundCloudChrome ? "end if" : ""
        return """
        set readings to {}
        repeat with browserWindow in every window
            \(windowFilter)
                set windowID to (id of browserWindow) as text
                set tabURLs to URL of every tab of browserWindow
                repeat with tabIndex from 1 to count of tabURLs
                    set tabURL to item tabIndex of tabURLs
                    if (class of tabURL is text) and (\(Self.soundCloudURLCheck)) then
                        set browserTab to tab tabIndex of browserWindow
                        set reading to \(call)
                        if class of reading is text then set end of readings to {windowID, tabIndex, reading}
                    end if
                end repeat
            \(endFilter)
        end repeat
        return readings
        """
    }

    func soundCloudControlBody(_ snapshot: PlaybackSnapshot, action: String, seconds: Double?) throws -> String {
        guard let tab = snapshot.tab, let document = snapshot.track.key.document else { return "return false" }
        let request = SoundCloudAction(id: snapshot.track.key.id, document: document, action: action, seconds: seconds)
        let expression = try soundCloudExpression(request)
        let windowID = Self.scriptString(tab.windowID)
        let windowSpecifier = self == .soundCloudChrome ? windowID : "(\(windowID) as integer)"
        return """
        set browserTab to tab \(tab.index) of window id \(windowSpecifier)
        set tabURL to URL of browserTab
        if not (\(Self.soundCloudURLCheck)) then return false
        return \(soundCloudCall(expression, tab: "browserTab"))
        """
    }

    private static let soundCloudURLCheck = """
    tabURL is "https://soundcloud.com" or tabURL begins with "https://soundcloud.com/" or ¬
    tabURL is "https://www.soundcloud.com" or tabURL begins with "https://www.soundcloud.com/"
    """

    private func soundCloudExpression(_ request: SoundCloudAction? = nil) throws -> String {
        guard let javaScript = Self.soundCloudJavaScript else { throw PlaybackError(nil) }
        let json = try JSONEncoder().encode(request)
        return "\(javaScript)(\(String(decoding: json, as: UTF8.self)))"
    }

    private func soundCloudCall(_ expression: String, tab: String) -> String {
        let source = Self.scriptString(expression)
        return self == .soundCloudChrome
            ? "execute \(tab) javascript \(source)"
            : "do JavaScript \(source) in \(tab)"
    }
}
