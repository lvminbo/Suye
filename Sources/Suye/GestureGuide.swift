import SwiftUI

/// Local, disposable practice. No BrowserStore, Chromium instance, URL loading or native drag payload.
struct GestureGuide: View {
    let lesson: GestureLesson
    var onCompleted: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionReduced: Bool { reduceMotion || GestureGuideQA.minimumReducedMotion }
    @State private var dragging = false
    @State private var point = CGPoint.zero
    @State private var completed = false
    @State private var mergedIntoSidebar = false
    @State private var feedback: String?
    @State private var demoTask: Task<Void, Never>?
    @State private var demonstrating = false
    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? .white : Color(white: 0.16) }
    private var surface: Color { Color(nsColor: NSColor(suyeHex: dark ? "292D2D" : "FBFAF7")!) }
    private var sidebar: Color { Color(nsColor: NSColor(suyeHex: dark ? "353F3C" : "DFE8E1")!) }
    private var eligible: Bool { dragging && lesson.accepts(point) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("手势练习 · 示例网页")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Text("\(lesson.rawValue + 1) / 3").font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
            }
            Text(tr(lesson.instruction)).font(.system(size: 14)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            GeometryReader { geometry in
                let scale = min(geometry.size.width / 520, geometry.size.height / 350)
                canvas.scaleEffect(scale).position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }.frame(minHeight: 210, maxHeight: 350)
            Text(tr(feedback ?? "按住示例标签开始。也可以播放演示，或直接继续。"))
                .font(.system(size: 12)).foregroundStyle(completed ? Color.accentColor : .secondary)
                .frame(minHeight: 34, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("gesture-guide-feedback")
            HStack(spacing: 20) {
                Button(tr("播放演示"), action: demonstrate).disabled(demonstrating)
                Button(tr("重试"), action: reset)
            }.buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.accentColor)
        }.frame(maxWidth: 540).onDisappear { demoTask?.cancel() }
    }

    private var canvas: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 18).fill(sidebar.opacity(0.24))
            browser(rect: CGRect(x: 16, y: 34, width: 330, height: 286), secondaryWindow: false)
            if lesson == .detach && completed || lesson == .merge && !completed {
                browser(rect: CGRect(x: 355, y: 109, width: 155, height: 211), secondaryWindow: true)
            }
            if !completed {
                ForEach(Array(lesson.targets.enumerated()), id: \.offset) { _, target in
                    let active = dragging && target.contains(point)
                    RoundedRectangle(cornerRadius: 9)
                        .fill(Color.accentColor.opacity(active ? 0.23 : 0.05))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor.opacity(active ? 0.85 : 0.38), style: StrokeStyle(lineWidth: active ? 2 : 1, dash: active ? [] : [5, 4])))
                        .frame(width: target.width, height: target.height).position(x: target.midX, y: target.midY)
                        .allowsHitTesting(false)
                }
                if !dragging {
                    Image(systemName: lesson == .merge ? "arrow.left" : "arrow.right")
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(Color.accentColor)
                        .position(x: lesson == .merge ? 265 : 215, y: 191).allowsHitTesting(false)
                }
                source
                if dragging {
                    website(mdn: true).frame(width: 112, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.55)))
                        .shadow(color: .black.opacity(0.23), radius: 8, y: 4)
                        .position(x: point.x, y: point.y).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            if dragging {
                Text(tr(eligible ? "松手放到这里" : "继续拖到虚线区域"))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(ink)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(surface, in: Capsule())
                    .position(x: 260, y: 17).allowsHitTesting(false).accessibilityHidden(true)
            }
            Text(tr("示例")).font(.system(size: 10)).foregroundStyle(ink.opacity(0.6))
                .position(x: 482, y: 336).accessibilityHidden(true)
        }.frame(width: 520, height: 350).coordinateSpace(name: "gestureLesson")
    }

    private var source: some View {
        let rect = lesson.sourceRect
        return tab(mdn: true).frame(width: rect.width, height: rect.height)
            .opacity(dragging ? 0.35 : 1)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("gestureLesson"))
                .onChanged { value in
                    guard !demonstrating else { return }
                    dragging = true; point = value.location; feedback = nil
                }
                .onEnded { value in
                    guard !demonstrating else { return }
                    commit(at: value.location, demonstration: false)
                })
            .accessibilityElement(children: .ignore).accessibilityLabel(tr("可拖动的 MDN 示例标签"))
            .accessibilityHint(tr(lesson.instruction))
            .accessibilityAction(named: Text(tr("播放演示")), demonstrate)
            .position(x: rect.midX, y: rect.midY)
    }

    private func browser(rect: CGRect, secondaryWindow: Bool) -> some View {
        let sidebarWidth: CGFloat = secondaryWindow ? 62 : 104
        let split = !secondaryWindow && completed && (lesson == .split || lesson == .merge && !mergedIntoSidebar)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3) { _ in Circle().fill(ink.opacity(0.25)).frame(width: 5, height: 5) }
                Spacer()
                Image(systemName: "sidebar.left").font(.system(size: 8))
                Image(systemName: "arrow.left").font(.system(size: 8))
            }.padding(.horizontal, 10).frame(height: 28).foregroundStyle(ink.opacity(0.6))
                .background(sidebar)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(secondaryWindow ? "MDN" : "wikipedia.org").font(.system(size: 8)).lineLimit(1)
                        .padding(6).frame(maxWidth: .infinity, alignment: .leading).background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 5))
                    HStack(spacing: 5) {
                        Image(systemName: "star.fill"); Image(systemName: "globe"); Image(systemName: "leaf")
                    }.font(.system(size: 8)).foregroundStyle(ink.opacity(0.5)).padding(.vertical, 4)
                    Divider()
                    if !secondaryWindow {
                        tab(mdn: false).frame(height: 25)
                        if completed && lesson == .merge && mergedIntoSidebar { tab(mdn: true).frame(height: 25) }
                        if !completed && lesson != .merge { Color.clear.frame(height: 28) }
                    } else if completed {
                        tab(mdn: true).frame(height: 25)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 7).padding(.top, 7).frame(width: sidebarWidth).background(sidebar)
                HStack(spacing: 3) {
                    website(mdn: secondaryWindow)
                    if split { website(mdn: true) }
                }.padding(3).background(surface)
            }
        }.frame(width: rect.width, height: rect.height)
            .background(surface).clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ink.opacity(0.15)))
            .shadow(color: .black.opacity(0.09), radius: 7, y: 4)
            .position(x: rect.midX, y: rect.midY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr(secondaryWindow ? "独立窗口示意" : split ? "双页分屏示意" : "主窗口示意"))
    }

    private func tab(mdn: Bool) -> some View {
        HStack(spacing: 5) {
            Text(mdn ? "M" : "W").font(.system(size: 9, weight: .bold)).foregroundStyle(mdn ? Color.orange : ink)
            Text(mdn ? "MDN" : "Wikipedia").font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            Spacer(minLength: 0)
        }.foregroundStyle(ink).padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ink.opacity(mdn ? 0.12 : 0.055), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(mdn ? Color.accentColor.opacity(0.6) : .clear))
    }

    private func website(mdn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(mdn ? "mdn web docs" : "WIKIPEDIA").font(.system(size: 8, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Rectangle().fill(mdn ? Color.orange.opacity(0.8) : Color.blue.opacity(0.6)).frame(height: 2)
            Spacer(minLength: 0)
            Text(mdn ? "Build for\nthe web." : "The open\nweb.").font(.system(size: 17, weight: mdn ? .bold : .regular, design: mdn ? .default : .serif)).minimumScaleFactor(0.6)
            ForEach(0..<3) { index in Capsule().fill(ink.opacity(0.12)).frame(maxWidth: index == 2 ? 60 : .infinity).frame(height: 3) }
            Spacer(minLength: 0)
            Text(mdn ? "developer.mozilla.org" : "wikipedia.org").font(.system(size: 6)).lineLimit(1).minimumScaleFactor(0.5)
        }.padding(10).foregroundStyle(ink).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(mdn ? (dark ? Color(white: 0.16) : Color(white: 0.96)) : surface)
            .clipped().accessibilityHidden(true)
    }

    private func reset() {
        demoTask?.cancel(); demoTask = nil; demonstrating = false
        dragging = false; completed = false; mergedIntoSidebar = false; feedback = nil
    }
    private func commit(at location: CGPoint, demonstration: Bool) {
        guard lesson.accepts(location) else {
            dragging = false; feedback = "没有放到目标区域，示例已回到原位。再试一次。"; return
        }
        mergedIntoSidebar = lesson == .merge && lesson.targets[0].contains(location)
        withAnimation(motionReduced ? nil : .easeOut(duration: 0.22)) { dragging = false; completed = true }
        feedback = demonstration ? "演示完成。可以继续，也可以重试。" : "完成了！松手后才应用新布局。"
        onCompleted()
    }
    private func demonstrate() {
        reset()
        let source = lesson.sourceRect, target = lesson.targets[0]
        let destination = CGPoint(x: target.midX, y: target.midY)
        if motionReduced { commit(at: destination, demonstration: true); return }
        demonstrating = true; dragging = true; point = CGPoint(x: source.midX, y: source.midY)
        demoTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 200_000_000)
                withAnimation(.easeInOut(duration: 1.1)) { point = destination }
                try await Task.sleep(nanoseconds: 1_350_000_000)
                guard !Task.isCancelled else { return }
                commit(at: destination, demonstration: true); demonstrating = false; demoTask = nil
            } catch { /* Leaving or resetting the lesson cancels its one-shot demonstration. */ }
        }
    }
}
