import SwiftUI

struct PersistentSplitView: View {
    var vertical: Bool
    @Binding var fraction: Double
    var firstMinimum: CGSize
    var secondMinimum: CGSize
    var first: AnyView
    var second: AnyView
    @State private var dragStart: Double?
    var body: some View {
        GeometryReader { geometry in
            let dividerThickness = vertical ? TabDropGeometry.stackedDividerHeight : 1
            let length = max(1, (vertical ? geometry.size.height : geometry.size.width) - dividerThickness)
            let minimum = vertical ? firstMinimum.height : firstMinimum.width
            let otherMinimum = vertical ? secondMinimum.height : secondMinimum.width
            let safe = SplitProportion.resolve(fraction, length: length, firstMinimum: minimum, secondMinimum: otherMinimum)
            Group {
                if vertical {
                    VStack(spacing: 0) {
                        first.frame(height: length * safe)
                        divider(length: length, safe: safe).frame(height: dividerThickness)
                        second.frame(height: length * (1 - safe))
                    }
                } else {
                    HStack(spacing: 0) {
                        first.frame(width: length * safe)
                        divider(length: length, safe: safe).frame(width: 1)
                        second.frame(width: length * (1 - safe))
                    }
                }
            }
        }
    }
    private func divider(length: Double, safe: Double) -> some View {
        Rectangle().fill(.primary.opacity(vertical ? 0.08 : 0.14)).overlay {
            Color.clear.frame(width: vertical ? nil : 8, height: vertical ? 8 : nil).contentShape(Rectangle())
                .onHover { inside in
                    if inside { (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set() }
                    else { NSCursor.arrow.set() }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                    if dragStart == nil { dragStart = safe }
                    let offset = vertical ? gesture.translation.height : gesture.translation.width
                    fraction = SplitProportion.resolve((dragStart ?? safe) + offset / length, length: length,
                        firstMinimum: vertical ? firstMinimum.height : firstMinimum.width,
                        secondMinimum: vertical ? secondMinimum.height : secondMinimum.width)
                }.onEnded { _ in dragStart = nil })
                .onTapGesture(count: 2) { fraction = 0.5 }
                .accessibilityElement().accessibilityLabel(tr("调整分屏比例"))
                .accessibilityValue("\(Int(safe * 100))%")
                .accessibilityAdjustableAction { direction in fraction = min(0.95, max(0.05, safe + (direction == .increment ? 0.05 : -0.05))) }
        }
    }
}
