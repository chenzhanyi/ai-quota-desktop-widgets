import AppKit
import SwiftUI

enum HUDTheme {
    // 視窗與純色備用背景
    static let cardBackground = Color(hex: 0x16161A)
    static let elevatedBackground = Color(hex: 0x1F1F26)
    static let windowBackground = Color(hex: 0x101014)
    static let trackBackground = Color.white.opacity(0.12)
    static let hairlineBorder = Color.white.opacity(0.09)
    static let subtleDivider = Color.white.opacity(0.10)

    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.72)
    static let textMuted = Color.white.opacity(0.46)

    /// 額度 >= 85% 才變紅
    static let dangerRed = Color(hex: 0xEF4444)
    /// 對齊 macOS 系統桌面小工具的圓潤連續圓角（22pt）
    static let cardCornerRadius: CGFloat = 22

    static func progressColor(percent: Double, brand: Color) -> Color {
        percent >= 85.0 ? dangerRed : brand
    }
}

/// 統一的小工具卡片表面（實時桌面毛玻璃與最外緣 1px 玻璃框線皆由 AppKit 底層 NSVisualEffectView 直接提供）
struct HUDWidgetSurface: View {
    let material: WidgetMaterialStyle
    let isPreview: Bool
    let isEditMode: Bool
    var isOffscreenShot: Bool = false

    private var radius: CGFloat { HUDTheme.cardCornerRadius }

    var body: some View {
        ZStack {
            switch material {
            case .liquidGlass:
                if isPreview || isOffscreenShot {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color(hex: 0x1A1B20, opacity: 0.88))
                } else {
                    // 桌面實時模式：底層與 0.5pt 外框皆由 AppKit NSVisualEffectView.layer 負責，此處僅疊極薄柔暗層維持對比
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color(hex: 0x0A0A0E, opacity: 0.16))
                }
            case .solidDark:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(HUDTheme.cardBackground)
            }
        }
        .overlay(borderOverlay)
    }

    @ViewBuilder
    private var borderOverlay: some View {
        if isEditMode && !isPreview {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .inset(by: 0.65)
                .stroke(Color.white.opacity(0.45), lineWidth: 1.3)
        } else if material == .liquidGlass {
            if isPreview || isOffscreenShot {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .inset(by: 0.4)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
            } else {
                // 實時桌面模式邊框已由底層 visualEffectView.layer.borderWidth 精確貼邊繪製，不再重複疊加 SwiftUI 線框
                EmptyView()
            }
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .inset(by: 0.5)
                .stroke(HUDTheme.hairlineBorder, lineWidth: 1)
        }
    }
}

struct HUDProgressBar: View {
    let percent: Double
    let brandColor: Color
    var height: CGFloat = 6
    var useDangerThreshold: Bool = true

    private var clamped: Double {
        min(100.0, max(0.0, percent))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(HUDTheme.trackBackground)
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(useDangerThreshold ? HUDTheme.progressColor(percent: clamped, brand: brandColor) : brandColor)
                    .frame(width: max(clamped > 0 ? height : 0, geo.size.width * CGFloat(clamped / 100.0)))
            }
        }
        .frame(height: height)
    }
}

/// 分段方格進度條（對齊參考圖的 LED 格點風格：品牌色填充、>=85% 變紅、未填充為品牌微暗底）
struct HUDSegmentedProgressBar: View {
    let percent: Double
    let brandColor: Color
    var segments: Int = 28
    var height: CGFloat = 7
    var spacing: CGFloat = 3
    var useDangerThreshold: Bool = true

    private var clamped: Double {
        min(100.0, max(0.0, percent))
    }

    private var activeColor: Color {
        useDangerThreshold ? HUDTheme.progressColor(percent: clamped, brand: brandColor) : brandColor
    }

    private var filledCount: Int {
        guard clamped > 0 else { return 0 }
        let raw = Int(round((clamped / 100.0) * Double(segments)))
        return min(segments, max(1, raw))
    }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<segments, id: \.self) { idx in
                let isFilled = idx < filledCount
                RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                    .fill(isFilled ? activeColor : activeColor.opacity(0.16))
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
            }
        }
        .frame(height: height)
    }
}

/// 統一額度條：根據使用者設定呈現「分段方格」或「連續條」
struct HUDQuotaBar: View {
    let percent: Double
    let brandColor: Color
    let style: QuotaBarStyle
    var segments: Int = 28
    var height: CGFloat = 7

    var body: some View {
        switch style {
        case .segmented:
            HUDSegmentedProgressBar(
                percent: percent,
                brandColor: brandColor,
                segments: segments,
                height: height,
                spacing: segments >= 24 ? 3 : 2.5,
                useDangerThreshold: true
            )
        case .continuous:
            HUDProgressBar(percent: percent, brandColor: brandColor, height: max(5, height - 1), useDangerThreshold: true)
        }
    }
}

/// 圓環佔比圖（用於 Token 用量總覽中號卡片，對齊參考圖右上角樣式）
struct HUDDonutRingChart: View {
    let segments: [(color: Color, value: Double)]
    let centerTitle: String
    let centerSubtitle: String
    var diameter: CGFloat = 86
    var lineWidth: CGFloat = 10

    private var slices: [(color: Color, start: Double, end: Double)] {
        let nonZero = segments.filter { $0.value > 0 }
        let total = nonZero.reduce(0.0) { $0 + $1.value }
        guard total > 0 else { return [] }
        let gapFraction = nonZero.count > 1 ? 0.012 : 0.0
        var cursor = 0.0
        var out: [(Color, Double, Double)] = []
        for item in nonZero {
            let frac = item.value / total
            let s = cursor + gapFraction / 2.0
            let e = cursor + frac - gapFraction / 2.0
            if e > s {
                out.append((item.color, s, e))
            }
            cursor += frac
        }
        return out
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(HUDTheme.trackBackground, lineWidth: lineWidth)

            ForEach(Array(slices.enumerated()), id: \.offset) { _, sl in
                Circle()
                    .trim(from: sl.start, to: sl.end)
                    .stroke(sl.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }

            VStack(spacing: 1) {
                Text(centerTitle)
                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundColor(HUDTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(centerSubtitle)
                    .font(.system(size: 9))
                    .foregroundColor(HUDTheme.textMuted)
            }
            .padding(.horizontal, lineWidth + 4)
        }
        .frame(width: diameter, height: diameter)
    }
}

/// 迷你圓環剩餘量指標（對齊 Antigravity 原生四項限額右側的圓環樣式）
struct HUDMiniRingGauge: View {
    let remainingPercent: Double
    var color: Color = Color(hex: 0x4ADE80)
    var diameter: CGFloat = 18
    var lineWidth: CGFloat = 2.6

    private var clamped: Double {
        min(100.0, max(0.0, remainingPercent))
    }

    private var strokeColor: Color {
        clamped <= 15.0 ? HUDTheme.dangerRed : color
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(clamped / 100.0))
                .stroke(strokeColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: diameter, height: diameter)
    }
}

struct HUDPlanBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16))
            .clipShape(Capsule())
    }
}

struct HUDMiniBarChart: View {
    let values: [Double]
    let labels: [String]
    let color: Color
    var height: CGFloat = 34
    var showLabels: Bool = false

    private var maxVal: Double {
        max(values.max() ?? 0, 1e-6)
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(values.enumerated()), id: \.offset) { idx, val in
                    let ratio = val > 0 ? max(0.08, val / maxVal) : 0.04
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(val > 0 ? color : HUDTheme.trackBackground)
                            .frame(height: max(2, (height - (showLabels ? 12 : 0)) * CGFloat(ratio)))
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(idx < labels.count ? labels[idx] : "")
                }
            }
            .frame(height: height - (showLabels ? 12 : 0))

            if showLabels && !labels.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { _, lbl in
                        Text(lbl)
                            .font(.system(size: 8, weight: .regular))
                            .foregroundColor(HUDTheme.textMuted)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(height: height)
    }
}

/// 多色分段方格佔比條（用於 Token 總覽小號卡片，與全套分段方格視覺語言統一）
struct HUDMultiSegmentedBar: View {
    let segments: [(color: Color, value: Double)]
    var totalCells: Int = 14
    var height: CGFloat = 6

    private var cellColors: [Color] {
        let nonZero = segments.filter { $0.value > 0 }
        let sum = nonZero.reduce(0.0) { $0 + $1.value }
        guard sum > 0 else {
            return Array(repeating: HUDTheme.trackBackground, count: totalCells)
        }
        var counts = nonZero.map { max(1, Int(round(($0.value / sum) * Double(totalCells)))) }
        while counts.reduce(0, +) > totalCells {
            if let maxIdx = counts.indices.max(by: { counts[$0] < counts[$1] }), counts[maxIdx] > 1 {
                counts[maxIdx] -= 1
            } else { break }
        }
        while counts.reduce(0, +) < totalCells, !counts.isEmpty {
            if let maxIdx = counts.indices.max(by: { counts[$0] < counts[$1] }) {
                counts[maxIdx] += 1
            } else { break }
        }
        var out: [Color] = []
        for (idx, item) in nonZero.enumerated() where idx < counts.count {
            out.append(contentsOf: Array(repeating: item.color, count: counts[idx]))
        }
        if out.count < totalCells {
            out.append(contentsOf: Array(repeating: HUDTheme.trackBackground, count: totalCells - out.count))
        }
        return Array(out.prefix(totalCells))
    }

    var body: some View {
        let colors = cellColors
        HStack(spacing: 2.5) {
            ForEach(0..<totalCells, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 2.0, style: .continuous)
                    .fill(colors[idx])
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
            }
        }
        .frame(height: height)
    }
}

/// DeepSeek 雙色分段餘額水位條（充值餘額＝品牌靛藍 #4D6BFE、贈送餘額＝天青 #38BDF8，低餘額時轉警示紅）
struct HUDDualTankSegmentedBar: View {
    let toppedUpPercent: Double
    let grantedPercent: Double
    let isDanger: Bool
    var style: QuotaBarStyle = .segmented
    var segments: Int = 16
    var height: CGFloat = 6.5

    private let toppedColor = Color(hex: 0x4D6BFE)
    private let grantedColor = Color(hex: 0x38BDF8)

    private var totalClamped: Double {
        min(100.0, max(0.0, toppedUpPercent + grantedPercent))
    }

    var body: some View {
        switch style {
        case .segmented:
            let totalFilled = totalClamped > 0 ? min(segments, max(1, Int(round((totalClamped / 100.0) * Double(segments))))) : 0
            let grantedFilled: Int = {
                guard totalFilled > 0, grantedPercent > 0, totalClamped > 0 else { return 0 }
                let raw = Int(round((grantedPercent / totalClamped) * Double(totalFilled)))
                return min(totalFilled, max(1, raw))
            }()
            let toppedFilled = max(0, totalFilled - grantedFilled)

            HStack(spacing: segments >= 24 ? 3.0 : 2.4) {
                ForEach(0..<segments, id: \.self) { idx in
                    let cellColor: Color = {
                        if idx < toppedFilled {
                            return isDanger ? HUDTheme.dangerRed : toppedColor
                        } else if idx < toppedFilled + grantedFilled {
                            return isDanger ? HUDTheme.dangerRed.opacity(0.8) : grantedColor
                        } else {
                            return (isDanger ? HUDTheme.dangerRed : toppedColor).opacity(0.16)
                        }
                    }()
                    RoundedRectangle(cornerRadius: 2.1, style: .continuous)
                        .fill(cellColor)
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                }
            }
            .frame(height: height)

        case .continuous:
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(HUDTheme.trackBackground)
                    HStack(spacing: 1) {
                        if toppedUpPercent > 0 {
                            Rectangle()
                                .fill(isDanger ? HUDTheme.dangerRed : toppedColor)
                                .frame(width: geo.size.width * CGFloat(min(100, toppedUpPercent) / 100.0))
                        }
                        if grantedPercent > 0 {
                            Rectangle()
                                .fill(isDanger ? HUDTheme.dangerRed.opacity(0.8) : grantedColor)
                                .frame(width: geo.size.width * CGFloat(min(100 - min(100, toppedUpPercent), grantedPercent) / 100.0))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
                }
            }
            .frame(height: height)
        }
    }
}

/// DeepSeek 近 30 天每日花費柱狀趨勢圖（大號卡片支援點擊單日查看花費明細）
struct HUDDeepSeek30DayChart: View {
    let points: [DeepSeekDailySpendPoint]
    var height: CGFloat = 44
    var interactive: Bool = false
    var selectedDateKey: String? = nil
    var onSelectDay: ((String?) -> Void)? = nil

    private let baseColor = Color(hex: 0x4D6BFE)
    private let peakColor = Color(hex: 0x38BDF8)

    private var maxSpend: Double {
        max(points.map(\.spend).max() ?? 0.0, 0.01)
    }

    var body: some View {
        let displayPoints = points.isEmpty
            ? (0..<30).map { DeepSeekDailySpendPoint(dateKey: "d\($0)", shortLabel: "", spend: 0, closingBalance: nil) }
            : Array(points.suffix(30))
        let peakVal = displayPoints.map(\.spend).max() ?? 0

        HStack(alignment: .bottom, spacing: 2.2) {
            ForEach(displayPoints) { pt in
                let isSelected = (selectedDateKey == pt.dateKey)
                let isPeak = pt.spend > 0 && abs(pt.spend - peakVal) < 0.0001
                let ratio = pt.spend > 0 ? max(0.12, pt.spend / maxSpend) : 0.0
                let barH = pt.spend > 0 ? max(3.5, height * CGFloat(ratio)) : 2.0
                let barFill: Color = {
                    if isSelected { return .white }
                    if pt.spend <= 0 { return Color.white.opacity(0.09) }
                    return isPeak ? peakColor : baseColor
                }()

                Group {
                    if interactive {
                        Button(action: {
                            onSelectDay?(isSelected ? nil : pt.dateKey)
                        }) {
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                                    .fill(barFill)
                                    .frame(height: barH)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 1.8, style: .continuous)
                                .fill(barFill)
                                .frame(height: barH)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .frame(height: height)
    }
}

struct HUDStackedRatioBar: View {
    let segments: [(color: Color, value: Double)]
    var height: CGFloat = 6

    private var total: Double {
        max(segments.reduce(0) { $0 + max(0, $1.value) }, 1e-6)
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                let nonZero = segments.filter { $0.value > 0 }
                if nonZero.isEmpty {
                    RoundedRectangle(cornerRadius: height / 2)
                        .fill(HUDTheme.trackBackground)
                } else {
                    let gapTotal = CGFloat(max(0, nonZero.count - 1)) * 1.5
                    let availW = max(0, geo.size.width - gapTotal)
                    ForEach(Array(nonZero.enumerated()), id: \.offset) { _, seg in
                        let w = max(3, availW * CGFloat(seg.value / total))
                        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                            .fill(seg.color)
                            .frame(width: w)
                    }
                }
            }
        }
        .frame(height: height)
    }
}

struct HUDStackedMiniBarChart: View {
    let series: [(dateKey: String, date: Date, byProvider: [ProviderKind: Int64])]
    var height: CGFloat = 44
    var showLabels: Bool = false

    private var maxTotal: Double {
        let m = series.map { item in
            ProviderKind.aiProviders.reduce(Int64(0)) { $0 + (item.byProvider[$1] ?? 0) }
        }.max() ?? 0
        return max(Double(m), 1.0)
    }

    var body: some View {
        let barAreaH = height - (showLabels ? 12 : 0)
        VStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(series.enumerated()), id: \.offset) { _, item in
                    let total = ProviderKind.aiProviders.reduce(Int64(0)) { $0 + (item.byProvider[$1] ?? 0) }
                    VStack(spacing: 1) {
                        Spacer(minLength: 0)
                        if total == 0 {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(HUDTheme.trackBackground)
                                .frame(height: 2)
                        } else {
                            let stackH = max(4, barAreaH * CGFloat(Double(total) / maxTotal))
                            VStack(spacing: 0.5) {
                                ForEach(ProviderKind.aiProviders.reversed()) { prov in
                                    let v = Double(item.byProvider[prov] ?? 0)
                                    if v > 0 {
                                        Rectangle()
                                            .fill(prov.brandColor)
                                            .frame(height: max(1.5, stackH * CGFloat(v / Double(total))))
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: barAreaH)

            if showLabels {
                HStack(spacing: 4) {
                    ForEach(Array(series.enumerated()), id: \.offset) { _, item in
                        Text(Formatters.shortDateFormatter.string(from: item.date).suffix(2))
                            .font(.system(size: 8))
                            .foregroundColor(HUDTheme.textMuted)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(height: height)
    }
}
