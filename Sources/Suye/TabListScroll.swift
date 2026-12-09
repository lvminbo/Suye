import SwiftUI

private struct ActiveTabAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

extension View {
    func tabRevealAnchor(_ active: Bool) -> some View {
        anchorPreference(key: ActiveTabAnchor.self, value: .bounds) { active ? $0 : nil }
    }
}

struct TabListScroll<ID: Hashable, Content: View>: View {
    var axis: Axis = .vertical
    var indicators: ScrollIndicatorVisibility = .automatic
    var target: ID?
    var active: UUID?
    var request: UInt64
    var dragging: Bool
    @ViewBuilder var content: (CGSize, ScrollViewProxy) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Selection: Equatable {
        let active: UUID?
        let request: UInt64
    }

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView(axis == .vertical ? .vertical : .horizontal) {
                    content(viewport.size, proxy)
                }
                .scrollIndicators(indicators)
                .onChange(of: Selection(active: active, request: request), initial: true) { _, _ in
                    guard let target, !dragging else { return }
                    scrollToTab(target, with: proxy)
                }
                .overlayPreferenceValue(ActiveTabAnchor.self) { anchor in
                    GeometryReader { geometry in
                        if !dragging, let target, let anchor,
                           let edge = overflowEdge(geometry[anchor], in: geometry.size) {
                            Button { scrollToTab(target, with: proxy) } label: {
                                Image(systemName: edge.symbol)
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: axis == .vertical ? 30 : 19, height: axis == .vertical ? 19 : 26)
                                    .background(.regularMaterial, in: Capsule())
                            }
                            .buttonStyle(ChromeIconButtonStyle())
                            .help(tr(BrowserCommand.revealTab.titleKey))
                            .accessibilityLabel(tr(BrowserCommand.revealTab.titleKey))
                            .accessibilityIdentifier("reveal-active-tab")
                            .padding(2)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)
                        }
                    }
                }
            }
        }
    }

    private func scrollToTab(_ target: ID, with proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            proxy.scrollTo(target)
        }
    }

    private func overflowEdge(_ row: CGRect, in viewport: CGSize) -> Edge? {
        if axis == .vertical, row.height <= viewport.height {
            if row.minY < -1 { return Edge(symbol: "chevron.up", alignment: .top) }
            if row.maxY > viewport.height + 1 { return Edge(symbol: "chevron.down", alignment: .bottom) }
        }
        if axis == .horizontal, row.width <= viewport.width {
            if row.minX < -1 { return Edge(symbol: "chevron.left", alignment: .leading) }
            if row.maxX > viewport.width + 1 { return Edge(symbol: "chevron.right", alignment: .trailing) }
        }
        return nil
    }

    private struct Edge {
        let symbol: String
        let alignment: Alignment
    }
}
