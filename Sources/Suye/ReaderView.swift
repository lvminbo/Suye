import SwiftUI

struct ReaderView: View {
    let article: ReaderArticle
    let close: () -> Void
    @State private var size = 18.0
    @State private var width = 660.0
    @State private var tone = 0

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
    }
}
