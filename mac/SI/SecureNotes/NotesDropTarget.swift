import SwiftUI

struct NotesDropTarget: View {
    let receive: (String, NoteDrop?) -> Void

    var body: some View {
        VStack(spacing: 5) {
            DropFolder()
                .padding(.bottom, 5)
                .accessibilityHidden(true)
            Text(L10n.text("Drop text or files"))
                .font(.title3.weight(.semibold))
            Text(L10n.text("Images, PDFs and multiple files are supported."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(.tint.opacity(0.055), in: .rect(cornerRadius: NotesStyle.radius))
        .overlay { DragReceiver(receive: receive).accessibilityHidden(true) }
    }
}

private struct DropFolder: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 7)
                .fill(NotesStyle.teal)
                .frame(width: 64, height: 40)
            Image(systemName: "text.alignleft")
                .font(.headline)
                .foregroundStyle(NotesStyle.teal)
                .frame(width: 32, height: 36)
                .background(.white, in: .rect(cornerRadius: 5))
                .rotationEffect(.degrees(-12))
                .offset(x: -12, y: -17)
            Image(systemName: "photo.fill")
                .font(.title2)
                .foregroundStyle(.indigo)
                .frame(width: 34, height: 34)
                .background(Color(red: 0.92, green: 0.93, blue: 1), in: .rect(cornerRadius: 5))
                .rotationEffect(.degrees(12))
                .offset(x: 13, y: -15)
            RoundedRectangle(cornerRadius: 7)
                .fill(LinearGradient(colors: [NotesStyle.mint, NotesStyle.teal],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 68, height: 32)
                .overlay {
                    Image(systemName: "arrow.down").font(.title2.bold()).foregroundStyle(.white)
                }
        }
        .frame(width: 80, height: 58, alignment: .bottom)
        .shadow(color: NotesStyle.teal.opacity(0.18), radius: 4, y: 3)
    }
}

private struct DragReceiver: NSViewRepresentable {
    let receive: (String, NoteDrop?) -> Void

    func makeNSView(context: Context) -> DropView { DropView(frame: .zero) }

    func updateNSView(_ view: DropView, context: Context) {
        view.receive = context.environment.isEnabled ? receive : nil
    }

    final class DropView: NSView {
        var receive: ((String, NoteDrop?) -> Void)?
        private var isTargeted = false {
            didSet { needsDisplay = true }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            registerForDraggedTypes([.fileURL, .rtf, .png, .init("public.jpeg"), .tiff, .pdf, .string, .URL])
        }

        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: NotesStyle.radius, yRadius: NotesStyle.radius)
            border.lineWidth = isTargeted ? 2 : 1
            if !isTargeted { border.setLineDash([6, 4], count: 2, phase: 0) }
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let accent = NSColor(NotesStyle.accent(dark ? .dark : .light))
            if isTargeted {
                accent.withAlphaComponent(0.1).setFill()
                border.fill()
            }
            accent.withAlphaComponent(isTargeted ? 1 : 0.55).setStroke()
            border.stroke()
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            isTargeted = receive != nil && sender.draggingSourceOperationMask.contains(.copy)
            return isTargeted ? .copy : []
        }

        override func draggingExited(_ sender: NSDraggingInfo?) { isTargeted = false }
        override func draggingEnded(_ sender: NSDraggingInfo) { isTargeted = false }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            isTargeted = false
            guard let receive else { return false }
            let board = sender.draggingPasteboard
            if board.availableType(from: [.fileURL]) != nil {
                guard let urls = board.readObjects(forClasses: [NSURL.self],
                    options: [.urlReadingFileURLsOnly: true]) as? [URL],
                    !urls.isEmpty, urls.count == board.pasteboardItems?.count else { return false }
                let names = urls.map(\.lastPathComponent).joined(separator: "\n")
                receive(names, .files(urls))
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
                    receive(label, .bytes(name, data))
                    return true
                }
            }
            guard let text = board.string(forType: .string) ?? board.string(forType: .URL),
                  !text.isEmpty else { return false }
            receive(text, nil)
            return true
        }
    }
}
