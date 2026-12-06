import SwiftUI

struct SiteStylesheetEditor: View {
    let origin: String
    @State var stylesheet: String
    let save: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let cleaned = stylesheet.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = SiteAppearance.isValidStylesheet(cleaned)
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("站点 CSS")).font(.headline)
            Text(origin).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            TextEditor(text: $stylesheet).font(.system(.body, design: .monospaced))
                .frame(width: 495, height: 240).accessibilityLabel(tr("站点 CSS"))
            if !valid {
                Text(tr("CSS 不可超过 12 KB，也不可引用外部资源或使用转义字符。"))
                    .font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("应用")) { save(cleaned.isEmpty ? nil : cleaned); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(17)
    }
}
