import Foundation

enum GestureGuideQA {
    static let minimumReducedMotion = Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true
        && (ProcessInfo.processInfo.environment["SUYE_QA_ONBOARDING"] ?? ProcessInfo.processInfo.environment["PACE_QA_ONBOARDING"]) == "minimum-reduced-motion"
}

/// Coordinates belong only to the illustrated practice canvas, never a browser window.
enum GestureLesson: Int, CaseIterable, Identifiable {
    case split, detach, merge
    var id: Int { rawValue }
    var previous: Self? { Self(rawValue: rawValue - 1) }
    var next: Self? { Self(rawValue: rawValue + 1) }
    var title: String { ["拖动分屏", "拖出窗口", "拖回合并"][rawValue] }
    var symbol: String { ["rectangle.split.2x1", "macwindow.on.rectangle", "arrow.down.left.square"][rawValue] }
    var instruction: String {
        ["按住左侧 MDN 标签，拖到网页右边缘。看到落点后松手。",
         "按住左侧 MDN 标签，拖到右侧窗口外的虚线区域，再松手。",
         "把右侧窗口的 MDN 标签拖回左侧栏，或拖到网页右边缘形成分屏。"][rawValue]
    }
    var sourceRect: CGRect {
        self == .merge ? CGRect(x: 361, y: 201, width: 52, height: 28) : CGRect(x: 23, y: 177, width: 90, height: 28)
    }
    var targets: [CGRect] {
        switch self {
        case .split: return [CGRect(x: 282, y: 70, width: 62, height: 244)]
        case .detach: return [CGRect(x: 355, y: 75, width: 155, height: 245)]
        case .merge: return [CGRect(x: 22, y: 145, width: 92, height: 78), CGRect(x: 282, y: 70, width: 62, height: 244)]
        }
    }
    func accepts(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite && targets.contains { $0.contains(point) }
    }
}
