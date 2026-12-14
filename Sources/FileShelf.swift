import AppKit
import SwiftUI

final class FileShelf: NSObject, ObservableObject, NSSharingServiceDelegate {
    @Published private(set) var files: [URL] = []
    @Published private(set) var message: String?
    @Published private(set) var isDropTargeted = false
    private var airDropService: NSSharingService?

    @discardableResult
    func add(_ urls: [URL]) -> Bool {
        let incoming = urls.filter(\.isFileURL).map(\.standardizedFileURL)
        guard !incoming.isEmpty else { return false }
        var paths = Set(files.map(\.path))
        let additions = incoming.filter { paths.insert($0.path).inserted }
        if !additions.isEmpty { files.append(contentsOf: additions) }
        message = nil
        return true
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
        message = nil
    }

    func setDropTargeted(_ targeted: Bool) {
        if isDropTargeted != targeted { isDropTargeted = targeted }
    }

    func checkAvailable(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            message = "Файл недоступен. Проверь его в Finder."
            return false
        }
        return true
    }

    func sendViaAirDrop(_ urls: [URL]) {
        guard !urls.isEmpty, urls.allSatisfy(checkAvailable) else { return }
        let items = urls.map { $0 as NSURL }
        guard let service = airDropService ?? NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: items) else {
            message = "AirDrop сейчас недоступен."
            return
        }
        message = nil
        airDropService = service
        service.delegate = self
        service.perform(withItems: items)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        let error = error as NSError
        guard error.domain != NSCocoaErrorDomain || error.code != NSUserCancelledError else { return }
        message = "Не удалось отправить файлы через AirDrop."
    }
}

struct FileShelfView: View {
    @ObservedObject var shelf: FileShelf

    fileprivate static let rowHeight: CGFloat = 32
    private static let maxVisibleRows = 3

    private var rowsHeight: CGFloat {
        shelf.files.isEmpty ? 36 : CGFloat(min(Self.maxVisibleRows, shelf.files.count)) * Self.rowHeight
    }

    var height: CGFloat {
        20 + 24 + 6 + rowsHeight + (shelf.message == nil ? 0 : 22)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundColor(.white.opacity(0.65))
                    .accessibilityHidden(true)
                Text("Полка")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if !shelf.files.isEmpty {
                    Button { shelf.sendViaAirDrop(shelf.files) } label: {
                        Label("AirDrop", systemImage: "airdrop")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Отправить все файлы с полки через AirDrop")
                }
            }
            .frame(height: 24)
            if shelf.files.isEmpty {
                Label("Перетащи сюда файлы из Finder", systemImage: "arrow.down.to.line")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: shelf.files.count > Self.maxVisibleRows) {
                    VStack(spacing: 0) {
                        ForEach(shelf.files, id: \.self) { url in
                            HStack(spacing: 5) {
                                ShelfFileLabel(shelf: shelf, url: url)
                                    .frame(maxWidth: .infinity)
                                Button { shelf.remove(url) } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.65))
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Убрать с полки")
                                .accessibilityLabel(Text("Убрать с полки: \(url.lastPathComponent)"))
                            }
                            .padding(.horizontal, 5)
                            .frame(height: Self.rowHeight)
                        }
                    }
                }
            }
            if let message = shelf.message {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 16)
            }
        }
        .padding(10)
        .frame(height: height)
        .background(Color.white.opacity(shelf.isDropTargeted ? 0.16 : 0.06),
                    in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13)
                .strokeBorder(Color.white.opacity(shelf.isDropTargeted ? 0.75 : 0.13), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

private struct ShelfFileLabel: NSViewRepresentable {
    let shelf: FileShelf
    let url: URL

    func makeNSView(context: Context) -> ShelfDragView {
        ShelfDragView(shelf: shelf, url: url)
    }

    func updateNSView(_ view: ShelfDragView, context: Context) {}
}

private final class ShelfDragView: NSView, NSDraggingSource {
    private let shelf: FileShelf
    private let url: URL
    private let icon: NSImage
    private var mouseDownLocation: NSPoint?

    init(shelf: FileShelf, url: URL) {
        self.shelf = shelf
        self.url = url
        icon = NSWorkspace.shared.icon(forFile: url.path)
        super.init(frame: .zero)

        let image = NSImageView(image: icon)
        image.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: url.lastPathComponent)
        title.font = .systemFont(ofSize: 12)
        title.textColor = .white
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [image, title])
        stack.spacing = 6
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 20),
            image.heightAnchor.constraint(equalToConstant: 22)
        ])
        toolTip = "Перетащи файл из полки. Двойное нажатие показывает его в Finder."
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point).map { _ in self }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = event.locationInWindow
        if event.clickCount == 2 { revealInFinder() }
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownLocation = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownLocation,
              hypot(start.x - event.locationInWindow.x, start.y - event.locationInWindow.y) >= 4 else { return }
        mouseDownLocation = nil
        guard shelf.checkAvailable(url) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let cursor = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: cursor.x - 16, y: cursor.y - 16, width: 32, height: 32), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [
            ("Отправить через AirDrop", #selector(sendViaAirDrop)),
            ("Показать в Finder", #selector(revealInFinder))
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func sendViaAirDrop() {
        shelf.sendViaAirDrop([url])
    }

    @objc private func revealInFinder() {
        guard shelf.checkAvailable(url) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
