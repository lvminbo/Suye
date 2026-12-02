import Security
import SwiftUI
import UniformTypeIdentifiers

struct BrowserCredentialPanel: View {
    let store: BrowserPasswordStore
    var target: BrowserPasswordTarget?
    var window: BrowserWindowState?
    @Environment(\.dismiss) private var dismiss
    @State private var logins: [BrowserLogin] = []
    @State private var busy = false
    @State private var openingFile = false
    @State private var batch: PasswordImport?
    @State private var editor: LoginEditorRequest?
    @State private var removing: BrowserLogin?
    @State private var message: String?

    private var site: String? { target.flatMap { WebsiteOrigin.parse($0.url) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr(target == nil ? "网站密码" : "填写网站密码")).font(.headline)
            if let site {
                Text(site).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            if let batch {
                Text(String(format: tr("可导入 %lld 条密码，已跳过 %lld 行。现有密码会保留。"),
                            Int64(batch.items.count), Int64(batch.skipped)))
                HStack {
                    Button(tr("取消")) { self.batch = nil }.keyboardShortcut(.cancelAction)
                    Button(tr("确认导入"), action: importBatch).buttonStyle(.borderedProminent)
                }.disabled(busy)
            } else if logins.isEmpty && !busy && message == nil {
                Text(tr("没有已保存的密码。")).foregroundStyle(.secondary)
            } else if !logins.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(logins) { login in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(login.username).lineLimit(1)
                                    if site == nil { Text(login.origin).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                if target != nil {
                                    Button(tr("填写密码")) { fill(login) }
                                } else {
                                    Button(tr("更换密码…")) { editor = LoginEditorRequest(existing: login) }
                                    Button(tr("删除"), role: .destructive) { removing = login }
                                }
                            }
                        }
                    }
                }.frame(maxHeight: 260)
                    .disabled(busy)
            }
            HStack {
                if target == nil {
                    Button(tr("导入密码 CSV…")) { openingFile = true }
                } else {
                    Button(tr("从当前表单读取…"), action: readCurrentForm)
                }
                Button(tr("保存网站密码…")) { editor = LoginEditorRequest(website: site ?? "") }
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.disabled(busy || batch != nil)
        }
        .padding(22).frame(width: 520)
        .task { await refresh() }
        .sheet(item: $editor) { request in
            BrowserLoginEditor(request: request, store: store) {
                message = nil
                Task { await refresh() }
            }
        }
        .fileImporter(isPresented: $openingFile, allowedContentTypes: [.commaSeparatedText]) { result in
            if case .success(let url) = result { readFile(url) }
        }
        .sheet(isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        )) {
            if let login = removing {
                SuyeDialog(title: tr("删除已保存的密码？"),
                           message: tr("Suye 将从本机钥匙串移除此网站的登录密码。"),
                           symbol: "key", tone: .destructive, detail: login.origin + "\n" + login.username,
                           detailSymbol: "person.crop.circle", actionTitle: tr("删除密码"),
                           cancel: { removing = nil }) {
                    removing = nil
                    delete(login)
                }
            }
        }
    }

    @MainActor private func readCurrentForm() {
        guard let target, let window, let site, let page = target.tab.web, target.canFill(in: window) else { return }
        busy = true
        page.readLoginDraft(origin: site) { data in
            busy = false
            guard target.tab.web === page, target.canFill(in: window), data?["origin"] as? String == site,
                  let username = data?["username"] as? String, let password = data?["password"] as? String,
                  let login = BrowserLogin(website: site, username: username), PasswordImport.acceptsPassword(password) else {
                message = tr("未找到可保存的同站登录表单。")
                return
            }
            editor = LoginEditorRequest(website: site, existing: logins.first { $0 == login }, username: login.username, password: password)
        }
    }

    @MainActor private func refresh() async {
        busy = true
        let store = store, site = site
        defer { busy = false }
        do {
            logins = try await Task.detached(priority: .userInitiated) { try store.logins() }.value
                .filter { site == nil || $0.origin == site }
        } catch {
            message = tr("无法读取钥匙串中的密码。")
        }
    }

    @MainActor private func readFile(_ url: URL) {
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let preview = try await Task.detached(priority: .userInitiated) {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    return try PasswordImport.read(url)
                }.value
                if preview.items.isEmpty { message = tr("CSV 中没有可导入的 HTTPS 网站密码。") }
                else { batch = preview }
            } catch PasswordImport.InvalidFile.tooLarge {
                message = tr("密码 CSV 超过 10 MB。")
            } catch {
                message = tr("无法读取密码 CSV。需要 URL、username 和 password 列。")
            }
        }
    }

    @MainActor private func importBatch() {
        guard let batch else { return }
        self.batch = nil
        busy = true
        let store = store
        Task {
            let result = await Task.detached(priority: .userInitiated) { store.importPasswords(batch) }.value
            message = String(format: tr("已导入 %lld 条，保留 %lld 条现有密码，%lld 条未能写入钥匙串。"),
                             Int64(result.imported), Int64(result.retained), Int64(result.failed))
            await refresh()
        }
    }

    @MainActor private func delete(_ login: BrowserLogin) {
        busy = true
        let store = store
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try store.delete(login) }.value
                message = nil
                await refresh()
            } catch {
                message = tr("无法删除钥匙串中的密码。")
                busy = false
            }
        }
    }

    @MainActor private func fill(_ login: BrowserLogin) {
        guard let target, let window, let web = target.tab.web,
              target.canFill(in: window), login.origin == site else { return }
        busy = true
        let store = store
        Task {
            do {
                let password = try await Task.detached(priority: .userInitiated) { try store.password(for: login) }.value
                guard !Task.isCancelled, target.tab.web === web, target.canFill(in: window) else {
                    busy = false
                    message = tr("网页已变化，请重新打开密码面板。")
                    return
                }
                let filled = await web.fillLogin(origin: login.origin, username: login.username, password: password)
                busy = false
                if filled { dismiss() }
                else { message = tr("未找到可填写的同站登录表单。") }
            } catch {
                message = tr("无法读取钥匙串中的密码。")
                busy = false
            }
        }
    }
}

private struct LoginEditorRequest: Identifiable {
    let id = UUID()
    var website = ""
    var existing: BrowserLogin?
    var username = ""
    var password = ""
}

private struct BrowserLoginEditor: View {
    let request: LoginEditorRequest
    let store: BrowserPasswordStore
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var site = ""
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var message: String?
    private var login: BrowserLogin? { request.existing ?? BrowserLogin(website: site, username: username) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr(request.existing == nil ? "保存网站密码" : "更换密码")).font(.headline)
            TextField(tr("HTTPS 网站"), text: $site).disabled(request.existing != nil || !request.website.isEmpty)
            TextField(tr("用户名"), text: $username).disabled(request.existing != nil)
            HStack {
                SecureField(tr("密码"), text: $password)
                Button(tr("生成强密码")) { password = BrowserPasswordStore.generatePassword() }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("保存"), action: save).keyboardShortcut(.defaultAction)
                    .disabled(login == nil || !PasswordImport.acceptsPassword(password))
            }
        }
        .padding(22).frame(width: 390).disabled(busy)
        .onAppear {
            site = request.existing?.origin ?? request.website
            username = request.existing?.username ?? request.username
            password = request.password
        }
    }

    @MainActor private func save() {
        guard let login, PasswordImport.acceptsPassword(password), !busy else { return }
        busy = true
        let item = PasswordImport.Item(login: login, password: password)
        let store = store, replacing = request.existing != nil
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority: .userInitiated) { try store.save(item, replacing: replacing) }.value
                password = ""
                saved()
                dismiss()
            } catch let error as BrowserPasswordStore.Failure where error.status == errSecDuplicateItem {
                message = tr("此网站和用户名已有密码。请在设置中选择更换密码。")
            } catch {
                message = tr("无法将密码存入钥匙串。")
            }
        }
    }
}
