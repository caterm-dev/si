import SwiftUI

struct CandidateAppearancePreview: View {
    let appearance: CandidateAppearance

    var body: some View {
        let style = CandidateStyle(appearance: appearance)
        HStack(spacing: 16) {
            Text(verbatim: "1  你好")
                .foregroundStyle(Color(nsColor: style.selectionText))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color(nsColor: style.selection), in: .capsule)
            Text(verbatim: "2  Hello")
                .foregroundStyle(Color(nsColor: style.text))
            Spacer(minLength: 0)
        }
        .font(Font(style.font))
        .padding(6)
        .background(Color(nsColor: style.background), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: style.outline))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Candidate appearance preview"))
    }
}
