import Foundation

// Palette metadata verified against the installed, signed Zen 1.24b package.
// Swatch paint and the color generated from picker coordinates differ in Zen;
// keep both so previews and selections follow that behavior.
struct ThemePreset {
    var x: Double
    var y: Double
    var lightness: Double
    var mode: String
    var swatches: [String]
    var points: [ThemeColorPoint] {
        let point = ThemeColorPoint(x: x, y: y, mode: mode, lightness: lightness)
        return swatches.count == 3
            ? ThemeColorMath.harmonized([point, point, point], algorithm: "analogous") : [point]
    }
    static let pageTitles = ["浅色单色", "浅色渐变", "深色单色", "深色渐变", "黑白灰"]
    static let pages: [[ThemePreset]] = {
        let all: [ThemePreset] = [
        ThemePreset(x: 0.6666666667, y: 0.6666666667, lightness: 0.90, mode: "explicit", swatches: ["F4EFDF"]),
        ThemePreset(x: 0.6472222222, y: 0.4361111111, lightness: 0.80, mode: "explicit", swatches: ["F0B8CD"]),
        ThemePreset(x: 0.6555555556, y: 0.3083333333, lightness: 0.80, mode: "explicit", swatches: ["E9C3E3"]),
        ThemePreset(x: 0.6500000000, y: 0.4805555556, lightness: 0.70, mode: "explicit", swatches: ["DA7682"]),
        ThemePreset(x: 0.6111111111, y: 0.5194444444, lightness: 0.70, mode: "explicit", swatches: ["EB8570"]),
        ThemePreset(x: 0.6250000000, y: 0.6583333333, lightness: 0.60, mode: "explicit", swatches: ["DCCE7F"]),
        ThemePreset(x: 0.4083333333, y: 0.5416666667, lightness: 0.60, mode: "explicit", swatches: ["5BECAD"]),
        ThemePreset(x: 0.2250000000, y: 0.2333333333, lightness: 0.50, mode: "explicit", swatches: ["919BB5"]),
        ThemePreset(x: 0.6666666667, y: 0.6666666667, lightness: 0.90, mode: "explicit", swatches: ["F5EDD6", "DDF3D8", "F3D8E1"]),
        ThemePreset(x: 0.6472222222, y: 0.4361111111, lightness: 0.85, mode: "explicit", swatches: ["F3BEDE", "F7DEBA", "DFC3EE"]),
        ThemePreset(x: 0.6555555556, y: 0.3083333333, lightness: 0.80, mode: "explicit", swatches: ["E5B3E4", "ECACB2", "C5B9DF"]),
        ThemePreset(x: 0.6500000000, y: 0.4805555556, lightness: 0.70, mode: "explicit", swatches: ["EB7A9F", "EFEF76", "D285E0"]),
        ThemePreset(x: 0.6111111111, y: 0.5194444444, lightness: 0.70, mode: "explicit", swatches: ["F2737B", "AFF273", "E67DE8"]),
        ThemePreset(x: 0.6250000000, y: 0.6583333333, lightness: 0.60, mode: "explicit", swatches: ["DDCD55", "61D45E", "D75B7C"]),
        ThemePreset(x: 0.4083333333, y: 0.5416666667, lightness: 0.60, mode: "explicit", swatches: ["4BE7D2", "54AFDE", "3EF470"]),
        ThemePreset(x: 0.2250000000, y: 0.2333333333, lightness: 0.55, mode: "explicit", swatches: ["7A849E", "8975A4", "74A2A4"]),
        ThemePreset(x: 0.4750000000, y: 0.2000000000, lightness: 0.10, mode: "explicit", swatches: ["5D566A"]),
        ThemePreset(x: 0.7361111111, y: 0.2194444444, lightness: 0.40, mode: "explicit", swatches: ["997096"]),
        ThemePreset(x: 0.8361111111, y: 0.4888888889, lightness: 0.35, mode: "explicit", swatches: ["956066"]),
        ThemePreset(x: 0.6583333333, y: 0.5833333333, lightness: 0.30, mode: "explicit", swatches: ["9C6645"]),
        ThemePreset(x: 0.2527777778, y: 0.6333333333, lightness: 0.30, mode: "explicit", swatches: ["517B6C"]),
        ThemePreset(x: 0.1861111111, y: 0.4416666667, lightness: 0.25, mode: "explicit", swatches: ["576E75"]),
        ThemePreset(x: 0.8722222222, y: 0.6527777778, lightness: 0.20, mode: "explicit", swatches: ["836D5F"]),
        ThemePreset(x: 0.3277777778, y: 0.5972222222, lightness: 0.20, mode: "explicit", swatches: ["447464"]),
        ThemePreset(x: 0.4750000000, y: 0.2000000000, lightness: 0.10, mode: "explicit", swatches: ["171122", "250E23", "121621"]),
        ThemePreset(x: 0.7361111111, y: 0.2194444444, lightness: 0.40, mode: "explicit", swatches: ["804C7C", "8D3F42", "615874"]),
        ThemePreset(x: 0.8361111111, y: 0.4888888889, lightness: 0.35, mode: "explicit", swatches: ["7A3840", "7E7934", "6F446E"]),
        ThemePreset(x: 0.6583333333, y: 0.5833333333, lightness: 0.30, mode: "explicit", swatches: ["834116", "408019", "7A1F5B"]),
        ThemePreset(x: 0.2527777778, y: 0.6333333333, lightness: 0.30, mode: "explicit", swatches: ["2D6C55", "345565", "347623"]),
        ThemePreset(x: 0.1861111111, y: 0.4416666667, lightness: 0.25, mode: "explicit", swatches: ["2D4A53", "2E3251", "265A41"]),
        ThemePreset(x: 0.8722222222, y: 0.6527777778, lightness: 0.20, mode: "explicit", swatches: ["402F26", "374026", "3B2B34"]),
        ThemePreset(x: 0.3277777778, y: 0.5972222222, lightness: 0.20, mode: "explicit", swatches: ["16503D", "1A3C4C", "1B570F"]),
        ThemePreset(x: 0.9444444444, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["E0E0E0"]),
        ThemePreset(x: 0.9375000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["E0E0E0"]),
        ThemePreset(x: 0.8750000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["C0C0C0"]),
        ThemePreset(x: 0.8125000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["A0A0A0"]),
        ThemePreset(x: 0.7500000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["808080"]),
        ThemePreset(x: 0.6875000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["606060"]),
        ThemePreset(x: 0.6250000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["404040"]),
        ThemePreset(x: 0.5625000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["202020"]),
        ThemePreset(x: 0.5000000000, y: 0.5000000000, lightness: 0.50, mode: "gray", swatches: ["000000"]),
        ]
        return [Array(all[0..<8]), Array(all[8..<16]), Array(all[16..<24]), Array(all[24..<32]), Array(all[32..<41])]
    }()
}
