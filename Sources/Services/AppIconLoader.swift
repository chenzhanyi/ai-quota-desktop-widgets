import AppKit
import SwiftUI

@MainActor
final class AppIconLoader {
    static let shared = AppIconLoader()
    private var cache: [ProviderKind: NSImage] = [:]
    private var desktopIcons: [String:NSImage] = [:]

    /// The combined ChatGPT client ships Codex's own Dock icon separately.
    func phoneIcon(for provider: ProviderKind, bundleID: String) -> String? {
        var image: NSImage?
        if provider == .codex, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let codex = NSImage(contentsOf: app.appendingPathComponent("Contents/Resources/icon-codex-light.png")) {
            image = rasterizeIfNonEmpty(codex, size: 64)
        }
        image = image ?? desktopIcon(bundleID: bundleID) ?? nsImage(for: provider)
        guard let rep = image?.representations.first as? NSBitmapImageRep,
              let png = rep.representation(using: .png, properties: [:]), png.count <= 9_000 else { return nil }
        return png.base64EncodedString()
    }

    /// Resolve the actual client, including ChatGPT.app hosting Codex and DeepSeek Harness.
    /// Keep only one 64-pixel raster per client, never a full-size application icon.
    func desktopIcon(bundleID:String) -> NSImage? {
        if let icon = desktopIcons[bundleID] { return icon }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier:bundleID)
        guard let url = running.first(where:{ $0.bundleURL != nil })?.bundleURL
                        ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundleID),
              let icon = loadAppIcon(paths:[url.path]) else { return nil }
        desktopIcons[bundleID] = icon
        return icon
    }

    func nsImage(for provider: ProviderKind) -> NSImage? {
        if let cached = cache[provider] {
            return cached
        }
        let img: NSImage?
        switch provider {
        case .antigravity:
            img = loadAppIcon(paths: [
                "/Applications/Antigravity.app",
                "\(NSHomeDirectory())/Applications/Antigravity.app"
            ])
        case .claude:
            img = loadAppIcon(paths: [
                "/Applications/Claude.app",
                "\(NSHomeDirectory())/Applications/Claude.app"
            ])
        case .codex:
            img = loadAppIcon(paths: [
                "/Applications/Codex.app",
                "\(NSHomeDirectory())/Applications/Codex.app",
                "/Applications/ChatGPT.app",
                "\(NSHomeDirectory())/Applications/ChatGPT.app"
            ])
        case .deepseek:
            img = loadAppIcon(paths: [
                "/Applications/DeepSeek.app",
                "\(NSHomeDirectory())/Applications/DeepSeek.app",
                "/Applications/DeepSeek Harness.app",
                "\(NSHomeDirectory())/Applications/DeepSeek Harness.app"
            ])
        case .grokbot:
            img = loadAppIcon(paths: [
                "/Applications/Grok Bot.app",
                "\(NSHomeDirectory())/Applications/Grok Bot.app"
            ])
        case .claudeReady, .traffic, .overview:
            img = nil
        }
        if let img {
            cache[provider] = img
        }
        return img
    }

    private func loadAppIcon(paths: [String]) -> NSImage? {
        let fm = FileManager.default
        for appPath in paths where fm.fileExists(atPath: appPath) {
            // 優先直接讀取 .app Bundle 內的真實 .icns / Assets 圖示（不依賴 IconServices XPC，離屏截圖也清晰）
            if let direct = loadDirectBundleIcon(appPath: appPath) {
                return direct
            }
            // 回退使用 NSWorkspace.icon 並立刻光柵化確認非空白
            let wsIcon = NSWorkspace.shared.icon(forFile: appPath)
            if let raster = rasterizeIfNonEmpty(wsIcon, size: 64) {
                return raster
            }
        }
        return nil
    }

    private func loadDirectBundleIcon(appPath: String) -> NSImage? {
        let bundleURL = URL(fileURLWithPath: appPath)
        let infoURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        let resDir = bundleURL.appendingPathComponent("Contents/Resources")

        var candidates: [String] = []
        if let dict = NSDictionary(contentsOf: infoURL) {
            if let iconFile = dict["CFBundleIconFile"] as? String, !iconFile.isEmpty {
                candidates.append(iconFile.hasSuffix(".icns") ? iconFile : "\(iconFile).icns")
            }
            if let iconName = dict["CFBundleIconName"] as? String, !iconName.isEmpty {
                candidates.append(iconName.hasSuffix(".icns") ? iconName : "\(iconName).icns")
            }
        }
        // 亦掃描 Resources 目錄下的 .icns 檔案
        if let files = try? FileManager.default.contentsOfDirectory(atPath: resDir.path) {
            for f in files where f.hasSuffix(".icns") && !candidates.contains(f) {
                candidates.append(f)
            }
        }

        for name in candidates {
            let icnsURL = resDir.appendingPathComponent(name)
            if let data = try? Data(contentsOf: icnsURL),
               let img = NSImage(data: data),
               let raster = rasterizeIfNonEmpty(img, size: 64) {
                return raster
            }
        }
        return nil
    }

    private func rasterizeIfNonEmpty(_ image: NSImage, size px: Int) -> NSImage? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()

        // 確認真的有非透明像素（避免空白 XPC 佔位圖）
        guard let bytes = rep.bitmapData else { return nil }
        let totalBytes = rep.bytesPerRow * px
        var nonZeroAlpha = 0
        var i = 3
        while i < totalBytes {
            if bytes[i] > 10 {
                nonZeroAlpha += 1
                if nonZeroAlpha > 16 { break }
            }
            i += 16
        }
        guard nonZeroAlpha > 16 else { return nil }

        let out = NSImage(size: NSSize(width: px, height: px))
        out.addRepresentation(rep)
        return out
    }
}

struct ProviderIconView: View {
    let provider: ProviderKind
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let nsImg = AppIconLoader.shared.nsImage(for: provider) {
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(provider.brandColor.opacity(0.18))
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: size * 0.56, weight: .semibold))
                        .foregroundColor(provider.brandColor)
                }
                .frame(width: size, height: size)
            }
        }
    }

    private var fallbackSymbol: String {
        switch provider {
        case .antigravity: return "sparkles"
        case .claude: return "sun.max.fill"
        case .claudeReady: return "checkmark.shield.fill"
        case .codex: return "terminal.fill"
        case .deepseek: return "water.waves"
        case .grokbot: return "bubble.left.and.text.bubble.right.fill"
        case .traffic: return "antenna.radiowaves.left.and.right"
        case .overview: return "chart.bar.xaxis"
        }
    }
}
