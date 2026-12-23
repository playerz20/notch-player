import AppKit
import SwiftUI
import Combine
import QuartzCore
#if NOTCH_UPDATES
import Sparkle
#endif

private let playerContentHeight: CGFloat = 118
private let shelfBottomPadding: CGFloat = 12

private struct NotchContentView: View {
    @ObservedObject var playback: PlaybackController
    @ObservedObject var shelf: FileShelf
    let notchHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            if let track = playback.track {
                PlayerView(playback: playback, track: track)
                    .frame(height: playerContentHeight, alignment: .top)
            }
            FileShelfView(shelf: shelf)
                .padding(.horizontal, 12)
                .padding(.bottom, shelfBottomPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundColor(.white)
        .background(Color.black)
        .clipShape(UnevenPanelShape())
    }
}

private struct PlayerView: View {
    @ObservedObject var playback: PlaybackController
    let track: Track

    var body: some View {
        VStack(spacing: 4) {
                HStack(spacing: 14) {
                    Group {
                        if let image = playback.artwork {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                Color.white.opacity(0.1)
                                Image(systemName: "music.note").foregroundColor(.white.opacity(0.55))
                            }
                        }
                    }
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(track.title).font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(track.artist).font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.65)).lineLimit(1)
                        HStack(spacing: 23) {
                            control("backward.fill", "Предыдущий трек", .previous)
                            control(track.playing ? "pause.fill" : "play.fill",
                                    track.playing ? "Пауза" : "Воспроизвести", .toggle)
                            control("forward.fill", "Следующий трек", .next)
                        }.padding(.top, 5)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 10)
                progressBar.id(track.key)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    private var progressBar: some View {
        HStack(spacing: 8) {
            Text(formatTime(playback.position))
                .frame(minWidth: 34, alignment: .leading)
            GeometryReader { geometry in
                let fraction = playback.duration > 0 ? min(1, max(0, playback.position / playback.duration)) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 4)
                    Capsule().fill(Color.white.opacity(0.9))
                        .frame(width: max(0, geometry.size.width * fraction), height: 4)
                    Circle().fill(Color.white)
                        .frame(width: 8, height: 8)
                        .offset(x: max(0, min(geometry.size.width - 8, geometry.size.width * fraction - 4)))
                        .opacity(playback.duration > 0 ? 1 : 0)
                }
                .frame(height: geometry.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard geometry.size.width > 0 else { return }
                        playback.updateScrub(fraction: Double(value.location.x / geometry.size.width))
                    }
                    .onEnded { _ in playback.finishScrub() })
                .accessibilityElement()
                .accessibilityLabel(Text("Позиция воспроизведения"))
                .accessibilityValue(Text("\(formatTime(playback.position)) из \(formatTime(playback.duration))"))
                .accessibilityAdjustableAction { direction in
                    guard playback.canSeek else { return }
                    let delta: Double = direction == .increment ? 10 : -10
                    playback.updateScrub(fraction: (playback.position + delta) / playback.duration)
                    playback.finishScrub()
                }
            }
            .frame(height: 20)
            Text(playback.duration > 0 ? "-\(formatTime(max(0, playback.duration - playback.position)))" : "--:--")
                .frame(minWidth: 39, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundColor(.white.opacity(0.6))
    }

    private func formatTime(_ seconds: Double) -> String {
        let time = (0..<Double(Int.max)).contains(seconds) ? Int(seconds) : 0
        if time >= 3600 {
            return String(format: "%d:%02d:%02d", time / 3600, time / 60 % 60, time % 60)
        }
        return String(format: "%d:%02d", time / 60, time % 60)
    }

    private func control(_ icon: String, _ label: String, _ command: PlaybackCommand) -> some View {
        Button(action: { playback.command(command) }) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(PlayerButtonStyle(hover: playback.hoverStates[command] ?? HoverState()))
        .help(label)
        .accessibilityLabel(Text(label))
    }
}

private struct PlayerButtonStyle: ButtonStyle {
    let hover: HoverState

    func makeBody(configuration: Configuration) -> some View {
        PlayerButtonAppearance(configuration: configuration, hover: hover)
    }
}

private struct PlayerButtonAppearance: View {
    let configuration: ButtonStyle.Configuration
    @ObservedObject var hover: HoverState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.20 : (hover.hovering ? 0.11 : 0))))
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.87 : (hover.hovering ? 1.08 : 1)))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover.hovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { hover.hovering = $0 }
    }
}

private struct UnevenPanelShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(20, rect.width / 2, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY),
                       control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r),
                       control: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class NotchHostingView: NSHostingView<NotchContentView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private let fileURLReadingOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let accepted = acceptsFiles(from: sender)
        rootView.shelf.setDropTargeted(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        rootView.shelf.setDropTargeted(false)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        rootView.shelf.setDropTargeted(false)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        acceptsFiles(from: sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        rootView.shelf.setDropTargeted(false)
        guard acceptsFiles(from: sender),
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                               options: fileURLReadingOptions) as? [URL]
        else { return false }
        return rootView.shelf.add(urls)
    }

    private func acceptsFiles(from sender: any NSDraggingInfo) -> Bool {
        sender.draggingSource == nil
            && sender.draggingSourceOperationMask.contains(.copy)
            && sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: fileURLReadingOptions)
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let playback = PlaybackController()
    private let shelf = FileShelf()
    #if NOTCH_UPDATES
    private lazy var updateController = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )
    #endif
    private var panel: NotchPanel?
    private var statusItem: NSStatusItem?
    private var mouseTimer: Timer?
    private var subscriptions = Set<AnyCancellable>()
    private var expanded = false
    private var lastInside = Date.distantPast
    private var currentFrame: NSRect = .zero
    private var currentCollapsedFrame: NSRect = .zero
    private var animationGeneration = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Notch Player")
        let menu = NSMenu()
        let state = NSMenuItem(title: playback.status, action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        let issue = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        issue.isHidden = true
        menu.addItem(issue)
        menu.addItem(.separator())
        let soundCloud = NSMenuItem(title: "SoundCloud в браузере", action: nil, keyEquivalent: "")
        let browsers = NSMenu(title: soundCloud.title)
        for (source, title) in [(PlaybackSource.soundCloudSafari, "Safari"), (.soundCloudChrome, "Google Chrome")] {
            let browser = NSMenuItem(title: title, action: #selector(toggleSoundCloud(_:)), keyEquivalent: "")
            browser.target = self
            browser.representedObject = source
            browser.state = playback.isSoundCloudEnabled(in: source) ? .on : .off
            browsers.addItem(browser)
        }
        soundCloud.submenu = browsers
        menu.addItem(soundCloud)
        #if NOTCH_UPDATES
        menu.addItem(.separator())
        let checkUpdates = NSMenuItem(title: "Проверить обновления…",
                                      action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                                      keyEquivalent: "")
        checkUpdates.target = updateController
        menu.addItem(checkUpdates)
        let autoUpdates = NSMenuItem(title: "Устанавливать обновления автоматически",
                                     action: #selector(toggleAutomaticUpdates(_:)), keyEquivalent: "")
        autoUpdates.target = self
        updateController.updater.publisher(for: \.automaticallyDownloadsUpdates)
            .receive(on: RunLoop.main)
            .sink { autoUpdates.state = $0 ? .on : .off }
            .store(in: &subscriptions)
        menu.addItem(autoUpdates)
        #endif
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Выйти из Notch Player", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
        playback.$status.receive(on: RunLoop.main).sink { state.title = $0 }.store(in: &subscriptions)
        playback.$issue.receive(on: RunLoop.main).sink { message in
            issue.title = message ?? ""
            issue.isHidden = message == nil
        }.store(in: &subscriptions)
        playback.start()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.updateMouse()
        }
        RunLoop.main.add(timer, forMode: .common)
        mouseTimer = timer
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func toggleSoundCloud(_ sender: NSMenuItem) {
        guard let source = sender.representedObject as? PlaybackSource else { return }
        playback.toggleSoundCloud(in: source)
        sender.state = playback.isSoundCloudEnabled(in: source) ? .on : .off
    }

    #if NOTCH_UPDATES
    @objc private func toggleAutomaticUpdates(_ sender: NSMenuItem) {
        updateController.updater.automaticallyDownloadsUpdates.toggle()
    }
    #endif

    @objc private func screensChanged() {
        animationGeneration += 1
        expanded = false
        panel?.orderOut(nil)
        panel = nil
        currentFrame = .zero
        shelf.setDropTargeted(false)
    }

    private func notchScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil }
    }

    private func updateMouse() {
        guard let screen = notchScreen(),
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else {
            collapse()
            return
        }
        let notchMinX = left.maxX
        let notchMaxX = right.minX
        let notchWidth = max(0, notchMaxX - notchMinX)
        let centerX = (notchMinX + notchMaxX) / 2
        let top = screen.frame.maxY
        let notchHeight = screen.safeAreaInsets.top
        let trigger = NSRect(x: notchMinX - 8, y: top - notchHeight - 18,
                             width: notchWidth + 16, height: notchHeight + 18)
        let width = max(340, notchWidth + 36)
        let playerHeight = playback.track == nil ? 0 : playerContentHeight
        let height = notchHeight + playerHeight + FileShelfView(shelf: shelf).height + shelfBottomPadding
        let frame = NSRect(x: centerX - width / 2, y: top - height, width: width, height: height)
        let mouse = NSEvent.mouseLocation
        let inside = trigger.contains(mouse) || (expanded && (currentFrame.contains(mouse) || frame.contains(mouse)))
        if inside {
            lastInside = Date()
            if !expanded {
                show(frame: frame, notchWidth: notchWidth, notchHeight: notchHeight, screen: screen)
            }
        } else if expanded && !playback.isScrubbing && Date().timeIntervalSince(lastInside) > 0.45 {
            collapse()
        }
        if expanded && frame != currentFrame {
            currentFrame = frame
            animatePanel(to: frame)
        }
    }

    private func show(frame: NSRect, notchWidth: CGFloat, notchHeight: CGFloat, screen: NSScreen) {
        expanded = true
        animationGeneration += 1
        currentCollapsedFrame = NSRect(x: frame.midX - notchWidth / 2, y: frame.maxY - notchHeight,
                                       width: notchWidth, height: notchHeight)
        let panel: NotchPanel
        if let existing = self.panel {
            panel = existing
        } else {
            self.panel?.orderOut(nil)
            panel = NotchPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false, screen: screen)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.animationBehavior = .none
            panel.acceptsMouseMovedEvents = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            let hostingView = NotchHostingView(rootView: NotchContentView(playback: playback, shelf: shelf, notchHeight: notchHeight))
            if #available(macOS 13.0, *) { hostingView.sizingOptions = [] }
            hostingView.registerForDraggedTypes([.fileURL])
            panel.contentView = hostingView
            panel.setFrame(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? frame : currentCollapsedFrame, display: true)
            panel.alphaValue = 0
            self.panel = panel
        }
        currentFrame = frame
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        animatePanel(to: frame)
    }

    private func animatePanel(to frame: NSRect) {
        guard let panel = panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.12 : 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func collapse() {
        guard expanded else { return }
        expanded = false
        playback.hoverStates.values.forEach { $0.hovering = false }
        shelf.setDropTargeted(false)
        guard let closingPanel = panel else { return }
        animationGeneration += 1
        let generation = animationGeneration
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        closingPanel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reducedMotion ? 0.12 : 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            if !reducedMotion {
                closingPanel.animator().setFrame(currentCollapsedFrame, display: true)
            }
            closingPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak closingPanel] in
            guard let self = self, self.animationGeneration == generation, !self.expanded else { return }
            closingPanel?.orderOut(nil)
        })
    }
}

@main
private enum NotchPlayer {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
