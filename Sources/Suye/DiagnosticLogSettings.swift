import SwiftUI
import UniformTypeIdentifiers

enum DiagnosticLogExport {
    @MainActor static func show() {
        let parent = NSApp.keyWindow
        let panel = NSSavePanel()
        if let format = UTType(filenameExtension: "jsonl") {
            panel.allowedContentTypes = [format]
            panel.nameFieldStringValue = "Suye-Diagnostics"
        } else {
            panel.nameFieldStringValue = "Suye-Diagnostics.jsonl"
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try DiagnosticLog.shared.export(to: url) }
        catch {
            DiagnosticLog.shared.record(.error, "diagnostics.export_failed", error: error)
            SuyeDialog.showNotice(title: tr("无法导出诊断日志"), symbol: "doc.badge.exclamationmark",
                                  detail: error.localizedDescription, on: parent?.isVisible == true ? parent : nil)
        }
    }
}

struct DiagnosticLogSettings: View {
    @State private var level = DiagnosticLog.shared.level

    var body: some View {
        VStack(spacing: 8) {
            Text(tr("诊断日志")).accessibilityAddTraits(.isHeader)
            Text(tr("仅保存在本机，导出为 JSONL。"))
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Picker(tr("日志级别"), selection: $level) {
                    ForEach(DiagnosticLevel.allCases, id: \.self) { level in
                        Text(tr(level.label)).tag(level)
                    }
                }.labelsHidden().fixedSize()
                    .accessibilityLabel(tr("日志级别"))
                Button(tr("导出诊断日志…"), action: DiagnosticLogExport.show)
            }
        }.onChange(of: level) { _, value in DiagnosticLog.shared.setLevel(value) }
    }
}
