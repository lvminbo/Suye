import Security
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

struct BrowserCredentialPanel: View {
    let store: BrowserPasswordStore
    var target: BrowserFormTarget?
    var window: BrowserWindowState?
    @Environment(\.dismiss) private var dismiss
    @State private var logins: [BrowserLogin] = []
    @State private var busy = false
    @State private var openingFile = false
    @State private var confirmingExport = false
    @State private var confirmingBreachCheck = false
    @State private var batch: PasswordImport?
    @State private var editor: LoginEditorRequest?
    @State private var removing: BrowserLogin?
    @State private var message: String?
    @State private var passwordRisks: [BrowserLogin: BrowserPasswordStore.Risk]?
    @State private var breachReport: PasswordBreachCheck.Report?
    @State private var breachTask: Task<Void, Never>?

    private var site: String? { target.flatMap { WebsiteOrigin.parse($0.url) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr(target == nil ? "网站密码" : "填写网站密码")).font(.headline)
            if let site {
                Text(site).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            if let risks = passwordRisks {
                Text(risks.isEmpty ? tr("未发现偏短或重复使用的密码。") : tr("下列密码可能需要更换。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let report = breachReport {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: tr("发现 %lld 条已出现在泄露记录中的密码。"), Int64(report.exposed.count)))
                    if report.unchecked > 0 {
                        Text(String(format: tr("有 %lld 条密码未能完成在线检查。"), Int64(report.unchecked)))
                    }
                    Link("Have I Been Pwned", destination: URL(string: "https://haveibeenpwned.com/Passwords")!)
                }.font(.caption)
            }
            if let breachTask { Button(tr("停止检查")) { breachTask.cancel() } }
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
                                    if let risk = passwordRisks?[login] {
                                        if risk.contains(.short) { Text(tr("偏短或重复字符过多")).font(.caption).foregroundStyle(.orange) }
                                        if risk.contains(.reused) { Text(tr("在多个登录中重复使用")).font(.caption).foregroundStyle(.orange) }
                                    }
                                    if breachReport?.exposed.contains(login) == true {
                                        Text(tr("出现在已知泄露记录中")).font(.caption).foregroundStyle(.red)
                                    }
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
                    Button(tr("导出密码 CSV…")) { confirmingExport = true }.disabled(logins.isEmpty)
                    Menu(tr("检查密码…")) {
                        Button(tr("检查较弱或重复密码"), action: checkPasswords)
                        Button(tr("在线检查已泄露密码…")) { confirmingBreachCheck = true }
                    }.disabled(logins.isEmpty)
                } else {
                    Button(tr("从当前表单读取…"), action: readCurrentForm)
                }
                Button(tr("保存网站密码…")) { editor = LoginEditorRequest(website: site ?? "") }
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.disabled(busy || batch != nil)
        }
        .padding(22).frame(width: target == nil ? 610 : 520)
        .task { await refresh() }
        .onDisappear { breachTask?.cancel() }
        .alert(tr("导出密码 CSV？"), isPresented: $confirmingExport) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("继续"), action: chooseExport)
        } message: {
            Text(tr("CSV 会以明文保存密码。请将文件保存到只有你能访问的位置。"))
        }
        .alert(tr("在线检查已泄露密码…"), isPresented: $confirmingBreachCheck) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("继续"), action: checkBreaches)
        } message: {
            Text(tr("Suye 会向 Have I Been Pwned 发送密码哈希的前五个字符，其余部分在本机比对。"))
        }
        .sheet(item: $editor) { request in
            BrowserLoginEditor(request: request, store: store) {
                message = nil
                passwordRisks = nil
                breachReport = nil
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

    @MainActor private func chooseExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Suye Passwords.csv"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                let context = LAContext()
                busy = true
                defer { busy = false }
                do {
                    let reason = tr("验证身份以导出已保存的密码")
                    guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { return }
                    let credentialStore = store
                    try await Task.detached(priority: .userInitiated) { try credentialStore.exportPasswords(to: url) }.value
                    message = tr("已导出密码 CSV。")
                } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
                    return
                } catch {
                    message = tr("无法导出密码。请验证身份并检查保存位置。")
                }
            }
        }
    }

    @MainActor private func checkPasswords() {
        Task { @MainActor in
            busy = true
            defer { busy = false }
            do {
                let reason = tr("验证身份以在本机检查已保存的密码")
                guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { return }
                let credentialStore = store
                passwordRisks = try await Task.detached(priority: .userInitiated) { try credentialStore.checkPasswords() }.value
                message = nil
            } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
                return
            } catch { message = tr("无法检查已保存的密码。") }
        }
    }

    @MainActor private func checkBreaches() {
        guard breachTask == nil else { return }
        busy = true
        breachReport = nil
        message = nil
        breachTask = Task { @MainActor in
            defer { busy = false; breachTask = nil }
            do {
                let reason = tr("验证身份以检查密码是否出现在泄露记录中")
                guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { return }
                breachReport = try await PasswordBreachCheck.scan(store)
            } catch is CancellationError {
                return
            } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
                return
            } catch { message = tr("无法检查已保存的密码。") }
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
            passwordRisks = nil
            breachReport = nil
            message = String(format: tr("已导入 %lld 条，保留 %lld 条现有密码，%lld 条未能写入钥匙串。"),
                             Int64(result.imported), Int64(result.retained), Int64(result.failed))
            await refresh()
        }
    }

    @MainActor private func delete(_ login: BrowserLogin) {
        passwordRisks = nil
        breachReport = nil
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
