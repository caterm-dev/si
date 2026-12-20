import SwiftUI

struct NoteFileRow: View {
    let name: String
    var size: Int?

    private var symbol: String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": "doc.richtext.fill"
        case "png", "jpg", "jpeg", "tiff", "heic", "gif": "photo.fill"
        case "txt", "md", "rtf": "doc.text.fill"
        case "zip", "gz", "tar": "doc.zipper"
        default: "doc.fill"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(size == nil ? .body : .title2)
                .foregroundStyle(.tint)
                .frame(width: size == nil ? 26 : 32, height: size == nil ? 26 : 36)
                .background(.tint.opacity(0.1), in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                if let size {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .binary))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
