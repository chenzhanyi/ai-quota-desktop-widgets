import AppKit
import SwiftUI

struct WidgetGalleryView: View {
    @ObservedObject var state: AppState
    @State private var selectedProvider: ProviderKind = .claude
    @State private var targetScreenIndex: Int = 0
    @State private var toastMessage: String?
    @State private var toastToken: UUID = UUID()

    private var availableScreens: [(index: Int, label: String)] {
        let screens = NSScreen.screens
        if screens.isEmpty {
            return [(0, "主螢幕")]
        }
        return screens.enumerated().map { idx, scr in
            let name = scr.localizedName.isEmpty ? "螢幕 \(idx + 1)" : scr.localizedName
            let tag = idx == 0 ? "\(name)（主）" : name
            return (idx, tag)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // 左側選擇哪一家
            VStack(alignment: .leading, spacing: 6) {
                Text("添加小工具")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(HUDTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.top, 16)
                    .padding(.bottom, 6)

                ForEach(ProviderKind.allCases) { prov in
                    let isSelected = prov == selectedProvider
                    Button(action: { selectedProvider = prov }) {
                        HStack(spacing: 10) {
                            ProviderIconView(provider: prov, size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(prov.displayName)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundColor(HUDTheme.textPrimary)
                                Text(prov.shortName)
                                    .font(.system(size: 10))
                                    .foregroundColor(HUDTheme.textMuted)
                            }
                            Spacer()
                            Circle()
                                .fill(prov.brandColor)
                                .frame(width: 6, height: 6)
                                .opacity(isSelected ? 1.0 : 0.45)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isSelected ? HUDTheme.elevatedBackground : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                VStack(alignment: .leading, spacing: 4) {
                    Text("提示")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(HUDTheme.textSecondary)
                    Text("點一下右側任一實樣即可放到指定螢幕桌面上，自動避開現有與系統小工具。同一家可放多個，並可跨螢幕直接拖曳。")
                        .font(.system(size: 10))
                        .foregroundColor(HUDTheme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(HUDTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 12)
            .frame(width: 220)
            .background(Color(hex: 0x121217))

            Divider().background(HUDTheme.subtleDivider)

            // 右側三種尺寸實樣（真實資料）
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 10) {
                            ProviderIconView(provider: selectedProvider, size: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selectedProvider.displayName)
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundColor(HUDTheme.textPrimary)
                                Text(selectedProvider.subtitle)
                                    .font(.system(size: 12))
                                    .foregroundColor(HUDTheme.textSecondary)
                            }
                            Spacer()

                            // 多螢幕時明確指定要放到哪一個螢幕
                            let screens = availableScreens
                            if screens.count > 1 {
                                HStack(spacing: 6) {
                                    Text("放到螢幕")
                                        .font(.system(size: 11))
                                        .foregroundColor(HUDTheme.textMuted)
                                    Picker("", selection: $targetScreenIndex) {
                                        ForEach(screens, id: \.index) { scr in
                                            Text(scr.label).tag(scr.index)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                    .frame(maxWidth: 180)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(HUDTheme.cardBackground)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(HUDTheme.hairlineBorder, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }

                        // 小 + 中 並排預覽
                        HStack(alignment: .top, spacing: 20) {
                            previewTile(size: .small, subtitle: "164×164")
                            previewTile(size: .medium, subtitle: "344 × 164")
                        }

                        // 大號預覽
                        previewTile(size: .large, subtitle: "344 × 自適應高度")
                    }
                    .padding(24)
                }

                if let toast = toastMessage {
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(hex: 0x24242E))
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                        .clipShape(Capsule())
                        .padding(.bottom, 16)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HUDTheme.windowBackground)
        }
        .frame(minWidth: 790, minHeight: 560)
        .preferredColorScheme(.dark)
        .onAppear {
            let count = NSScreen.screens.count
            if targetScreenIndex >= count { targetScreenIndex = 0 }
        }
    }

    private func previewTile(size: WidgetSize, subtitle: String) -> some View {
        let placeAction: () -> Void = {
            let idx = min(targetScreenIndex, max(0, NSScreen.screens.count - 1))
            let screenName = availableScreens.first(where: { $0.index == idx })?.label ?? "桌面"
            state.addWidget(provider: selectedProvider, size: size, targetScreenIndex: idx)
            let token = UUID()
            toastToken = token
            withAnimation(.easeInOut(duration: 0.18)) {
                toastMessage = "已將「\(selectedProvider.displayName)（\(size.label)號）」放到 \(screenName)"
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                if toastToken == token {
                    withAnimation { toastMessage = nil }
                }
            }
        }

        return Button(action: placeAction) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Text("\(size.label)號")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(HUDTheme.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(subtitle)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundColor(HUDTheme.textMuted)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(size == .small ? "+ 放置" : "+ 點擊放置")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(selectedProvider.brandColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(selectedProvider.brandColor.opacity(0.14))
                        .clipShape(Capsule())
                }
                .frame(width: size.fixedWidth, height: 22)

                WidgetCardView(
                    state: state,
                    instance: WidgetInstance(provider: selectedProvider, size: size),
                    isPreview: true
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
