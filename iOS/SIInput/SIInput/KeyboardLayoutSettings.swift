import SwiftUI

struct KeyboardLayoutSettings: View {
    @Binding var layout: KeyboardLayout
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let row = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            row {
                SettingsLabel("Keyboard layout", "keyboard", .orange)
                    .layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Picker("Keyboard layout", selection: $layout) {
                    ForEach(KeyboardLayout.allCases, id: \.self) { choice in
                        Text(LocalizedStringKey(choice.title)).tag(choice)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("Keyboard layout")
                .fixedSize()
                .tint(.secondary)
            }
            .frame(minHeight: 44)
            if layout == .grouped {
                Text("Experimental: grouped keys share their letters. Hold for an exact letter. AI ranking and personal dictionaries are not yet used for grouped candidates.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
