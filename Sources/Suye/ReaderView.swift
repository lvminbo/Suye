import AVFoundation
import NaturalLanguage
import SwiftUI

struct ReaderView: View {
    let article: ReaderArticle
    let close: () -> Void
    @State private var size = 18.0
    @State private var width = 660.0
    @State private var tone = 0
    @State private var rate = AVSpeechUtteranceDefaultSpeechRate
    @State private var showsSummary = false
    @StateObject private var speech = ReaderSpeech()

    private var background: Color {
        switch tone {
        case 1: return Color(red: 0.98, green: 0.94, blue: 0.86)
        case 2: return Color(red: 0.13, green: 0.14, blue: 0.15)
        default: return Color(nsColor: .textBackgroundColor)
        }
    }
    private var foreground: Color { tone == 1 ? .black : tone == 2 ? .white : .primary }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(tr("返回原网页"), action: close)
                Spacer()
                Button {
                    speech.toggle(article, rate: rate)
                } label: {
                    Label(tr(speech.buttonTitle), systemImage: speech.playing ? "pause.fill" : "speaker.wave.2")
                }
                if speech.active {
                    Button {
                        speech.stop()
                    } label: {
                        Label(tr("停止朗读"), systemImage: "stop.fill").labelStyle(.iconOnly)
                    }.help(tr("停止朗读"))
                }
                if #available(macOS 26.0, *) {
                    Button(tr("网页摘要…")) { showsSummary = true }
                        .sheet(isPresented: $showsSummary) { ReaderSummary(article: article) }
                }
                Menu {
                    Button(tr("缩小字号")) { size -= 2 }.disabled(size <= 14)
                    Button(tr("增大字号")) { size += 2 }.disabled(size >= 32)
                    Picker(tr("行宽"), selection: $width) {
                        Text(tr("窄")).tag(510.0)
                        Text(tr("标准")).tag(660.0)
                        Text(tr("宽")).tag(810.0)
                    }
                    Picker(tr("背景"), selection: $tone) {
                        Text(tr("跟随系统")).tag(0)
                        Text(tr("纸色")).tag(1)
                        Text(tr("深色")).tag(2)
                    }
                    Picker(tr("朗读速度"), selection: $rate) {
                        Text(tr("慢速")).tag(AVSpeechUtteranceDefaultSpeechRate * 0.8)
                        Text(tr("标准")).tag(AVSpeechUtteranceDefaultSpeechRate)
                        Text(tr("快速")).tag(AVSpeechUtteranceDefaultSpeechRate * 1.2)
                    }.disabled(speech.active)
                } label: { Label(tr("阅读外观"), systemImage: "textformat.size") }
                    .fixedSize()
            }.padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: size * 0.8) {
                    Text(article.title).font(.system(size: size * 1.75, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(article.blocks.indices, id: \.self) { index in
                        let block = article.blocks[index]
                        if ["h2", "h3", "h4"].contains(block.tag) {
                            Text(block.text).font(.system(size: size * 1.25, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        } else {
                            Text(block.tag == "li" ? "• " + block.text : block.text)
                                .font(.system(size: size, design: block.tag == "pre" ? .monospaced : .default))
                                .lineSpacing(size * 0.32)
                        }
                    }
                }.textSelection(.enabled).frame(maxWidth: width, alignment: .leading).padding(24).frame(maxWidth: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(foreground).background(background)
            .onDisappear { speech.stop() }
    }
}

private final class ReaderSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var active = false
    @Published private(set) var playing = false
    private let synthesizer = AVSpeechSynthesizer()
    private var lastUtterance: AVSpeechUtterance?

    var buttonTitle: String {
        if playing { return "暂停朗读" }
        return active ? "继续朗读" : "朗读网页"
    }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(_ article: ReaderArticle, rate: Float) {
        if active {
            if playing { if synthesizer.pauseSpeaking(at: .word) { playing = false } }
            else if synthesizer.continueSpeaking() { playing = true }
            return
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(article.blocks.prefix(4).map(\.text).joined(separator: " "))
        let voice = recognizer.dominantLanguage.flatMap { AVSpeechSynthesisVoice(language: $0.rawValue) }
        let utterances = ([article.title] + article.blocks.map(\.text)).filter { !$0.isEmpty }.map { text in
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            utterance.rate = rate
            return utterance
        }
        guard let last = utterances.last else { return }
        lastUtterance = last
        active = true
        playing = true
        utterances.forEach(synthesizer.speak)
    }

    func stop() {
        lastUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        active = false
        playing = false
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.lastUtterance === utterance else { return }
            self.lastUtterance = nil
            self.active = false
            self.playing = false
        }
    }
}
