import NaturalLanguage
import SwiftUI
import Translation

struct PageTranslationRequest: Identifiable {
    let id: UUID
    let source: Locale.Language?
    let target: Locale.Language
    let strings: [String]
}

enum PageTranslationStage {
    case idle
    case collecting(UUID)
    case translating(PageTranslationRequest)
    case translated(UUID)
    case restoring(UUID)

    var id: UUID? {
        switch self {
        case .idle: return nil
        case .collecting(let id), .translated(let id), .restoring(let id): return id
        case .translating(let request): return request.id
        }
    }

    var buttonTitle: String? {
        switch self {
        case .idle: return "翻译此页"
        case .collecting, .translating: return "取消翻译"
        case .translated: return "显示原文"
        case .restoring: return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .collecting, .translating, .restoring: return true
        case .idle, .translated: return false
        }
    }
}

enum PageTranslationLanguage {
    static func group(_ language: Locale.Language) -> String? {
        guard let code = language.languageCode?.identifier, code != "und" else { return nil }
        return code == "zh" ? language.maximalIdentifier.components(separatedBy: "-").prefix(2).joined(separator: "-") : code
    }

    static func source(from snapshot: [AnyHashable: Any]) -> Locale.Language? {
        let language = snapshot["language"] as? String ?? ""
        let declared = language.range(of: #"^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8}){0,3}$"#, options: .regularExpression)
            .map { _ in Locale.Language(identifier: language) }
        let sample = snapshot["sample"] as? String ?? ""
        guard sample.unicodeScalars.lazy.filter({ CharacterSet.letters.contains($0) }).prefix(24).count == 24 else { return declared }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        if let (result, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.7 {
            return Locale.Language(identifier: result.rawValue)
        }
        return declared
    }

    static func addressWithoutFragment(_ address: String) -> String {
        guard var parts = URLComponents(string: address) else { return address }
        parts.fragment = nil
        return parts.string ?? address
    }
}

extension BrowserTab {
    var interfaceTranslationLanguage: Locale.Language {
        Locale.Language(identifier: store?.preferences.values.language == "zh-Hans" ? "zh-Hans" : "en")
    }

    var canTranslatePage: Bool {
        guard #available(macOS 15, *), web != nil, !loading, failure == nil else { return false }
        return WebsiteOrigin.parse(url) != nil
    }

    var offersPageTranslation: Bool {
        guard canTranslatePage else { return false }
        if pageTranslation.id != nil { return true }
        guard let source = pageTranslationSource.flatMap(PageTranslationLanguage.group), let store else { return false }
        let preferred = store.preferences.values.websites.resolvedLanguages
            .compactMap { PageTranslationLanguage.group(Locale.Language(identifier: $0)) }
        return !preferred.contains(source) && source != PageTranslationLanguage.group(interfaceTranslationLanguage)
    }

    func detectPageTranslationLanguage() {
        guard canTranslatePage, !pageTranslationProbePending, pageTranslationSource == nil, let web else { return }
        let document = pageTranslationDocument
        pageTranslationProbePending = true
        web.pageTranslation("sample", token: "", translations: []) { [weak self, weak web] result in
            guard let self, self.web === web, self.pageTranslationDocument == document else { return }
            if let result { self.pageTranslationSource = PageTranslationLanguage.source(from: result) }
            else { self.pageTranslationProbePending = false }
        }
    }

    func pageDocumentStarted(_ page: PBWebView) {
        guard page === web else { return }
        if showFind { stopFind() }
        resetPageTranslation(restore: false)
    }

    func translationMenuTitle(for page: PBWebView) -> String? {
        guard page === web, canTranslatePage, let title = pageTranslation.buttonTitle else { return nil }
        return tr(title)
    }

    func toggleTranslation(for page: PBWebView) {
        guard page === web else { return }
        togglePageTranslation()
    }

    func resetPageTranslation(restore: Bool) {
        if restore, let id = pageTranslation.id { web?.pageTranslation("restore", token: id.uuidString, translations: []) { _ in } }
        pageTranslationDocument = UUID()
        pageTranslationProbePending = false
        pageTranslationSource = nil
        if pageTranslation.id != nil { pageTranslation = .idle }
    }

    func togglePageTranslation() {
        guard canTranslatePage, let web else { return }
        switch pageTranslation {
        case .idle:
            let target = interfaceTranslationLanguage
            let source = pageTranslationSource.flatMap(PageTranslationLanguage.group)
            if source != nil && source == PageTranslationLanguage.group(target) {
                let otherLanguage = target.languageCode?.identifier == "en" ? "zh-Hans" : "en"
                startPageTranslation(to: Locale.Language(identifier: otherLanguage))
            } else {
                startPageTranslation(to: target)
            }
        case .collecting(let id):
            cancelPageTranslation(id)
        case .translating(let job):
            cancelPageTranslation(job.id)
        case .translated(let id):
            pageTranslation = .restoring(id)
            web.pageTranslation("restore", token: id.uuidString, translations: []) { [weak self, weak web] result in
                guard let self, self.web === web, case .restoring(id) = self.pageTranslation else { return }
                self.pageTranslation = result == nil ? .translated(id) : .idle
                if result == nil { self.translationNotice("无法显示网页原文，请重试") }
            }
        case .restoring: break
        }
    }

    func startPageTranslation(to target: Locale.Language) {
        guard canTranslatePage, case .idle = pageTranslation, let web else { return }
        let id = UUID()
        pageTranslation = .collecting(id)
        web.pageTranslation("collect", token: id.uuidString, translations: []) { [weak self, weak web] result in
            guard let self, self.web === web, case .collecting(id) = self.pageTranslation else { return }
            guard let result, let strings = result["strings"] as? [String], !strings.isEmpty else {
                self.pageTranslation = .idle
                let error = result?["tooLarge"] as? Bool == true ? "此网页文字过多，无法翻译" : "此网页没有可翻译的文字"
                self.translationNotice(result == nil ? "无法翻译此网页，请重试" : error)
                return
            }
            let source = PageTranslationLanguage.source(from: result)
            if let source { self.pageTranslationSource = source }
            if let source, PageTranslationLanguage.group(source) == PageTranslationLanguage.group(target) {
                self.cancelPageTranslation(id)
                self.translationNotice("此网页已是目标语言")
                return
            }
            self.pageTranslation = .translating(PageTranslationRequest(id: id, source: source, target: target, strings: strings))
        }
    }

    func cancelPageTranslation(_ id: UUID) {
        guard pageTranslation.id == id, pageTranslation.isBusy else { return }
        pageTranslation = .idle
        web?.pageTranslation("restore", token: id.uuidString, translations: []) { _ in }
    }

    @available(macOS 15, *)
    @MainActor func runPageTranslation(_ job: PageTranslationRequest, session: TranslationSession) async {
        guard pageTranslation.id == job.id, let web else { return }
        do {
            var seen = Set<String>()
            let unique = job.strings.filter { seen.insert($0).inserted }
            var translations: [String: String] = [:]
            for offset in stride(from: 0, to: unique.count, by: 48) {
                try Task.checkCancellation()
                guard pageTranslation.id == job.id, self.web === web else { return }
                let indices = offset..<min(unique.count, offset + 48)
                let requests = indices.map { TranslationSession.Request(sourceText: unique[$0], clientIdentifier: String($0)) }
                let responses = try await session.translations(from: requests)
                for response in responses {
                    guard let index = response.clientIdentifier.flatMap(Int.init), indices.contains(index) else { continue }
                    translations[unique[index]] = response.targetText
                }
            }
            try Task.checkCancellation()
            guard pageTranslation.id == job.id, self.web === web else { return }
            guard translations.count == unique.count else {
                cancelPageTranslation(job.id)
                translationNotice("无法翻译此网页，请重试")
                return
            }
            let result = await web.pageTranslation("apply", token: job.id.uuidString,
                                                   translations: job.strings.map { translations[$0] ?? "" })
            guard pageTranslation.id == job.id, self.web === web else { return }
            if let changed = result?["changed"] as? Int, changed > 0 {
                pageTranslation = .translated(job.id)
            } else {
                cancelPageTranslation(job.id)
                translationNotice(result == nil ? "网页已发生变化，请重新翻译" : "此网页没有可翻译的文字")
            }
        } catch {
            guard pageTranslation.id == job.id else { return }
            cancelPageTranslation(job.id)
            if !Task.isCancelled && (error as NSError).code != NSUserCancelledError {
                translationNotice("无法翻译此网页，请检查系统翻译语言")
            }
        }
    }

    private func translationNotice(_ text: String) {
        (store?.previewWindow(for: id) ?? store?.owner(of: id))?.showTransientNotice(tr(text))
    }
}

struct PageTranslationHost: ViewModifier {
    @ObservedObject var tab: BrowserTab

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if #available(macOS 15, *) { PageTranslationTask(tab: tab) }
        }
    }
}

@available(macOS 15, *)
private struct PageTranslationTask: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        if case .translating(let job) = tab.pageTranslation {
            Color.clear.frame(width: 1, height: 1)
                .allowsHitTesting(false).accessibilityHidden(true)
                .translationTask(TranslationSession.Configuration(source: job.source, target: job.target)) { session in
                    await tab.runPageTranslation(job, session: session)
                }
                .onDisappear { tab.cancelPageTranslation(job.id) }
                .id(job.id)
        }
    }
}
