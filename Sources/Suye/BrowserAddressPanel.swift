import SwiftUI

private struct BrowserContactAddress: Codable, Identifiable {
    var id = UUID()
    var values: [String: String] = [:]
    var title: String { values["name"] ?? values["organization"] ?? values["address-line1"] ?? values["email"] ?? tr("联系地址") }

    static let file = "ContactAddresses.json"
    static let fields = [
        ("name", "姓名"), ("given-name", "名"), ("family-name", "姓"), ("organization", "单位"),
        ("address-line1", "地址第一行"), ("address-line2", "地址第二行"), ("address-level2", "城市"),
        ("address-level1", "省或州"), ("postal-code", "邮政编码"), ("country", "国家或地区代码"),
        ("email", "电子邮件"), ("tel", "电话号码")
    ]

    func cleaned() -> Self {
        var copy = self
        copy.values = [:]
        for (key, _) in Self.fields {
            if let raw = values[key] {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty, value.utf8.count <= 512, !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
                    copy.values[key] = key == "country" ? value.uppercased() : value
                }
            }
        }
        return copy
    }

    var formValues: [String: String] {
        var result = cleaned().values
        if let line = result["address-line1"] {
            result["street-address"] = [line, result["address-line2"]].compactMap { $0 }.joined(separator: "\n")
        }
        return result
    }
}

struct BrowserAddressPanel: View {
    var target: BrowserFormTarget? = nil
    var window: BrowserWindowState? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var addresses = LocalFiles.read([BrowserContactAddress].self, name: BrowserContactAddress.file) ?? []
    @State private var draft = BrowserContactAddress()
    @State private var selected: UUID?
    @State private var filling = false
    @State private var error: String?
    private var origin: String? { target.flatMap { WebsiteOrigin.parse($0.url) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr(target == nil ? "联系地址" : "填写联系地址…")).font(.headline)
            if let origin {
                Text(origin).font(.callout.monospaced()).textSelection(.enabled)
                Text(tr("选中的联系地址将填入此网站的空白字段。")).font(.caption).foregroundStyle(.secondary)
            }
            Picker(tr("联系地址"), selection: $selected) {
                Text(tr("新建联系地址")).tag(nil as UUID?)
                ForEach(addresses) { address in Text(address.title).tag(Optional(address.id)) }
            }.onChange(of: selected) { _, id in
                draft = addresses.first(where: { $0.id == id }) ?? BrowserContactAddress()
                error = nil
            }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                    ForEach(BrowserContactAddress.fields, id: \.0) { key, label in
                        GridRow {
                            Text(tr(label)).font(.subheadline)
                            TextField(tr(label), text: Binding(get: { draft.values[key] ?? "" }, set: { draft.values[key] = $0 }))
                                .labelsHidden().textFieldStyle(.roundedBorder).accessibilityLabel(tr(label))
                        }
                    }
                }.padding(3)
            }.frame(maxHeight: 290)
            if let error { Text(tr(error)).font(.caption).foregroundStyle(.red) }
            HStack {
                if let selected {
                    Button(tr("移除"), role: .destructive) {
                        if persist(addresses.filter { $0.id != selected }) { self.selected = nil }
                    }
                }
                Button(tr("保存"), action: save).disabled(draft.cleaned().values.isEmpty || addresses.count >= 50 && selected == nil)
                Spacer()
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
                if target != nil {
                    Button(tr("填写"), action: fill).keyboardShortcut(.defaultAction).disabled(draft.cleaned().values.isEmpty)
                }
            }
        }.disabled(filling).padding(18).frame(width: 460)
    }

    private func persist(_ next: [BrowserContactAddress]) -> Bool {
        do {
            try LocalFiles.write(next, name: BrowserContactAddress.file)
            addresses = next
            error = nil
            return true
        } catch {
            self.error = "无法保存联系地址"
            return false
        }
    }

    private func save() {
        let saved = draft.cleaned()
        guard !saved.values.isEmpty else { return }
        var next = addresses
        if let index = next.firstIndex(where: { $0.id == saved.id }) { next[index] = saved }
        else { next.append(saved) }
        if persist(next) { selected = saved.id }
    }

    private func fill() {
        guard let target, let window, target.canFill(in: window), let page = target.tab.web, let origin else {
            error = "网址已更改，请重新打开填写面板"
            return
        }
        filling = true
        page.fillAddress(origin: origin, values: draft.formValues) { filled in
            filling = false
            guard filled else { error = "此网页没有可填写的联系地址字段"; return }
            dismiss()
        }
    }
}
