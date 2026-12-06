import SwiftUI

struct BrowserTaskPanel: View {
    private struct Process: Identifiable {
        let id: Int64
        let title: String
        let kind: String
        let cpu: Double
        let memory: Int64
        let killable: Bool

        static func kindName(_ type: Int) -> String {
            switch type {
            case 1: return "浏览器进程"
            case 2: return "图形进程"
            case 4: return "实用工具进程"
            case 5: return "网页进程"
            case 6: return "扩展进程"
            case 10...12: return "网页 Worker"
            default: return "其他浏览器任务"
            }
        }
    }

    let store: BrowserStore
    @State private var processes: [Process] = []
    @State private var selected: Int64?
    @State private var pending: Process?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            Table(processes, selection: $selected) {
                TableColumn(tr("任务")) { process in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(process.title).lineLimit(1)
                        if process.title != process.kind {
                            Text(process.kind).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.width(min: 170, ideal: 320)
                TableColumn("CPU") { process in
                    Text(process.cpu.isFinite && process.cpu >= 0 ? (process.cpu / 100).formatted(.percent.precision(.fractionLength(1))) : "–")
                }.width(min: 65, ideal: 85)
                TableColumn(tr("内存")) { process in
                    Text(process.memory > 0 ? ByteCountFormatter.string(fromByteCount: process.memory, countStyle: .memory) : "–")
                }.width(min: 75, ideal: 95)
            }
            Divider()
            HStack {
                if failed { Text(tr("无法结束所选任务")).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button(tr("结束任务…"), role: .destructive) {
                    pending = processes.first { $0.id == selected && $0.killable }
                }.disabled(!processes.contains { $0.id == selected && $0.killable })
            }.padding(12)
        }
        .alert(tr("结束浏览器任务？"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { process in
            Button(tr("取消"), role: .cancel) { pending = nil }
            Button(tr("结束任务"), role: .destructive) {
                failed = !PBEngine.endBrowserTask(process.id)
                pending = nil
            }
        } message: { _ in
            Text(tr("使用此进程的网页可能会关闭，未保存的更改可能丢失。"))
        }
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func refresh() {
        var titles: [Int64: String] = [:]
        for window in store.windows where !window.closing {
            for id in window.ids {
                guard let tab = store.tabs[id], let identifier = tab.web?.browserTaskIdentifier, identifier >= 0 else { continue }
                titles[identifier] = tab.displayTitle
            }
        }
        processes = PBEngine.browserTasks().compactMap { row in
            guard let identifier = row["id"]?.int64Value, let type = row["type"]?.intValue else { return nil }
            let kind = tr(Process.kindName(type))
            return Process(id: identifier, title: titles[identifier] ?? kind, kind: kind, cpu: row["cpu"]?.doubleValue ?? -1,
                           memory: row["memory"]?.int64Value ?? -1, killable: row["killable"]?.boolValue == true)
        }
    }
}
