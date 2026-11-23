import SwiftUI

enum SuyeVersion {
    static let display: String = {
        let bundleVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.16.0"
        let version = bundleVersion.hasSuffix(".0") ? String(bundleVersion.dropLast(2)) : bundleVersion
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return "\(version)\(build.map { " (\($0))" } ?? "")"
    }()
}

struct AboutView: View {
    @ObservedObject var updates: ApplicationUpdates
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 5) {
                Image(nsImage: ApplicationIcon.image(for: preferences.selectedAppIcon) ?? NSApp.applicationIconImage)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 80, height: 80)
                    .accessibilityHidden(true)
                Text("Suye").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(String(format: tr("版本 %@"), SuyeVersion.display))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            VStack(spacing: 6) {
                Text("Chromium \(PBEngine.version())").textSelection(.enabled)
                if updates.available {
                    Button(tr("检查更新…"), action: updates.check).disabled(!updates.canCheck)
                } else {
                    Text(tr("当前使用手动更新。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(spacing: 8) {
                Text(tr("开源许可")).font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    licenseButton("Suye (MPL 2.0)", resource: "SUYE-LICENSE")
                    licenseButton("CEF", resource: "CEF-LICENSE")
                    licenseButton("Sparkle", resource: "Sparkle-LICENSE")
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func licenseButton(_ title: String, resource: String) -> some View {
        Button(title) {
            if let url = Bundle.main.url(forResource: resource, withExtension: "txt") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
