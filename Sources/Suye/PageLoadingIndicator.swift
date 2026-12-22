import SwiftUI

struct PageLoadingIndicator: View {
    let isLoading: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var startedAt: Date?

    static let trackHeight: CGFloat = 6
    private let trackWidth = 128.0
    private var ink: Color { scheme == .dark ? .white : .black }

    var body: some View {
        Color.clear
            .frame(width: trackWidth, height: PageLoadingIndicator.trackHeight)
            .overlay {
                if let startedAt {
                    Group {
                        if reduceMotion {
                            Capsule().fill(ink.opacity(0.88)).frame(width: 30, height: 3.5)
                        } else {
                            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !isLoading)) { time in
                                let elapsed = time.date.timeIntervalSince(startedAt)
                                Canvas { context, size in
                                    draw(in: context, size: size, elapsed: elapsed)
                                }
                            }
                        }
                    }.transition(.opacity)
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("正在加载网页"))
            .accessibilityHidden(startedAt == nil)
            .task(id: isLoading) {
                let start = Date()
                if isLoading {
                    do { try await Task.sleep(for: .milliseconds(120)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: isLoading ? 0.16 : 0.20)) {
                    startedAt = isLoading ? start : nil
                }
            }
            .onDisappear { startedAt = nil }
    }

    private func draw(in context: GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        let pulse = (1 - cos(2 * Double.pi * max(0, elapsed - 0.12) / 1.1)) / 2
        let transition = min(1, max(0, (elapsed - 2) / 0.28))
        let expansion = transition * transition * (3 - 2 * transition)
        let shortWidth = 30 + 18 * pulse
        let width = min(size.width, shortWidth * (1 - expansion) + trackWidth * expansion)
        let height = 3.5
        let rect = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
        let capsule = Capsule().path(in: rect)
        let track = scheme == .dark ? Color(white: 0.39) : Color.black.opacity(0.24)
        context.fill(capsule, with: .color(track.opacity(expansion)))
        context.fill(capsule, with: .color(ink.opacity((0.68 + 0.31 * pulse) * (1 - expansion))))

        guard expansion > 0 else { return }
        let phase = max(0, elapsed - 2.18).truncatingRemainder(dividingBy: 1.36)
        guard phase < 1.22 else { return }
        let tail = 82.0
        let head = rect.minX + (width + tail) * phase / 1.22
        let highlight = ink.opacity(0.94 * expansion)
        var clipped = context
        clipped.clip(to: capsule)
        clipped.fill(capsule, with: .linearGradient(Gradient(stops: [
            .init(color: highlight.opacity(0), location: 0),
            .init(color: highlight.opacity(0.22), location: 0.25),
            .init(color: highlight.opacity(0.89), location: 0.66),
            .init(color: highlight, location: 0.82),
            .init(color: highlight.opacity(0), location: 1)
        ]), startPoint: CGPoint(x: head - tail, y: rect.midY), endPoint: CGPoint(x: head, y: rect.midY)))
    }
}
