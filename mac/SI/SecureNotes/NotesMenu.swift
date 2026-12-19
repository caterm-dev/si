import AppKit

@MainActor
final class NotesMenu {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 210, height: 76),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var dismissal: Task<Void, Never>?

    init() {
        guard let button = item.button else { return }
        button.image = NSImage(systemSymbolName: "lock.doc", accessibilityDescription: L10n.text("Secure Notes"))
        button.toolTip = L10n.text("Secure Notes")
        button.target = self
        button.action = #selector(openNotes)
        let target = DropTarget(frame: button.bounds)
        target.autoresizingMask = [.width, .height]
        target.menuOwner = self
        button.addSubview(target)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let area = DropTarget(frame: panel.contentView!.bounds)
        area.menuOwner = self
        area.wantsLayer = true
        area.layer?.cornerRadius = 14
        area.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        panel.contentView = area
    }

    @objc private func openNotes() { NotesWindow.shared.open() }

    func show() {
        dismissal?.cancel()
        guard let window = item.button?.window, let screen = window.screen else { return }
        let x = min(max(screen.frame.minX, window.frame.midX - panel.frame.width / 2),
                    screen.frame.maxX - panel.frame.width)
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: window.frame.minY))
        panel.orderFrontRegardless()
    }

    func hideSoon() {
        dismissal?.cancel()
        dismissal = Task {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            panel.orderOut(nil)
        }
    }
}

private final class DropTarget: NSView {
    weak var menuOwner: NotesMenu?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .rtf, .png, .init("public.jpeg"), .tiff, .pdf, .string, .URL])
    }

    required init?(coder: NSCoder) { nil }

    override func mouseDown(with event: NSEvent) { NotesWindow.shared.open() }

    override func draw(_ dirtyRect: NSRect) {
        guard !(superview is NSButton) else { return }
        let title = NSAttributedString(string: L10n.text("Drop text or files"),
            attributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.white])
        title.draw(at: NSPoint(x: bounds.midX - title.size().width / 2, y: bounds.midY - title.size().height / 2))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        menuOwner?.show()
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { menuOwner?.hideSoon() }
    override func draggingEnded(_ sender: NSDraggingInfo) { menuOwner?.hideSoon() }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        menuOwner?.hideSoon()
        let board = sender.draggingPasteboard
        if board.availableType(from: [.fileURL]) != nil {
            guard let urls = board.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL],
                !urls.isEmpty, urls.count == board.pasteboardItems?.count else { return false }
            let names = urls.map(\.lastPathComponent).joined(separator: "\n")
            Task { NotesWindow.shared.open(text: names, drop: .files(urls)) }
            return true
        }
        guard board.pasteboardItems?.count == 1 else { return false }
        let formats: [(NSPasteboard.PasteboardType, String)] = [
            (.rtf, "Text.rtf"), (.png, "Image.png"), (.init("public.jpeg"), "Image.jpg"),
            (.tiff, "Image.tiff"), (.pdf, "Document.pdf")
        ]
        for (type, name) in formats {
            if board.types?.contains(type) == true, let data = board.data(forType: type) {
                let label = type == .rtf ? board.string(forType: .string) ?? name : name
                Task { NotesWindow.shared.open(text: label, drop: .bytes(name, data)) }
                return true
            }
        }
        guard let text = board.string(forType: .string) ?? board.string(forType: .URL),
              !text.isEmpty else { return false }
        Task { NotesWindow.shared.open(text: text) }
        return true
    }
}
