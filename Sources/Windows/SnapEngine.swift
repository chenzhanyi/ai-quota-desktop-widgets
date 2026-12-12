import AppKit
import CoreGraphics
import Foundation

struct SnapResult {
    var origin: CGPoint // AppKit 座標系（左下角原點）
    var snappedX: Bool
    var snappedY: Bool
}

enum SnapEngine {
    static let gap: CGFloat = 16.0
    static let screenMargin: CGFloat = 16.0
    static let threshold: CGFloat = 10.0

    /// 磁吸對齊：靠向其他小工具邊緣（對齊或留 16pt 縫）或當前螢幕邊緣（留 16pt 邊距），並允許跨螢幕自由拖曳
    static func snap(
        proposedOrigin: CGPoint,
        size: CGSize,
        otherFrames: [CGRect],
        screenFrame: CGRect,
        allScreens: [CGRect],
        disableSnapping: Bool
    ) -> SnapResult {
        if disableSnapping {
            return SnapResult(origin: clampToScreens(proposedOrigin, size: size, screens: allScreens, fallback: screenFrame), snappedX: false, snappedY: false)
        }

        var x = proposedOrigin.x
        var y = proposedOrigin.y
        var bestDX = threshold + 1
        var bestDY = threshold + 1
        var snapX = false
        var snapY = false

        var candidateXs: [CGFloat] = [
            screenFrame.minX + screenMargin,
            screenFrame.maxX - screenMargin - size.width
        ]
        var candidateYs: [CGFloat] = [
            screenFrame.minY + screenMargin,
            screenFrame.maxY - screenMargin - size.height
        ]

        for other in otherFrames {
            // 水平對齊：左邊齊、右邊齊、貼在右邊（+16縫）、貼在左邊（-16縫）
            candidateXs.append(other.minX)
            candidateXs.append(other.maxX - size.width)
            candidateXs.append(other.maxX + gap)
            candidateXs.append(other.minX - gap - size.width)

            // 垂直對齊：頂邊齊、底邊齊、貼在下方（-16縫）、貼在上方（+16縫）
            candidateYs.append(other.maxY - size.height)
            candidateYs.append(other.minY)
            candidateYs.append(other.minY - gap - size.height)
            candidateYs.append(other.maxY + gap)
        }

        for cx in candidateXs {
            let d = abs(proposedOrigin.x - cx)
            if d <= threshold && d < bestDX {
                bestDX = d
                x = cx
                snapX = true
            }
        }

        for cy in candidateYs {
            let d = abs(proposedOrigin.y - cy)
            if d <= threshold && d < bestDY {
                bestDY = d
                y = cy
                snapY = true
            }
        }

        let clamped = clampToScreens(CGPoint(x: x, y: y), size: size, screens: allScreens, fallback: screenFrame)
        return SnapResult(origin: clamped, snappedX: snapX, snappedY: snapY)
    }

    static func clampToScreen(_ origin: CGPoint, size: CGSize, screen: CGRect) -> CGPoint {
        let minX = screen.minX + 4
        let maxX = max(minX, screen.maxX - size.width - 4)
        let minY = screen.minY + 4
        let maxY = max(minY, screen.maxY - size.height - 4)
        return CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    /// 跨多螢幕拖曳時不卡死在螢幕邊界；只在拖出所有螢幕聯集外時才限位
    static func clampToScreens(_ origin: CGPoint, size: CGSize, screens: [CGRect], fallback: CGRect) -> CGPoint {
        let list = screens.isEmpty ? [fallback] : screens
        let center = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        if let containing = list.first(where: { $0.contains(center) }) {
            // 僅限制不超出當前螢幕的上下邊界（保留選單列與底部邊界），左右若相鄰其他螢幕則允許自由穿越
            let hasLeftNeighbor = list.contains { $0 != containing && abs($0.maxX - containing.minX) < 30 }
            let hasRightNeighbor = list.contains { $0 != containing && abs($0.minX - containing.maxX) < 30 }
            let hasTopNeighbor = list.contains { $0 != containing && abs($0.minY - containing.maxY) < 30 }
            let hasBottomNeighbor = list.contains { $0 != containing && abs($0.maxY - containing.minY) < 30 }

            var x = origin.x
            var y = origin.y
            if !hasLeftNeighbor { x = max(x, containing.minX + 4) }
            if !hasRightNeighbor { x = min(x, containing.maxX - size.width - 4) }
            if !hasBottomNeighbor { y = max(y, containing.minY + 4) }
            if !hasTopNeighbor { y = min(y, containing.maxY - size.height - 4) }
            return CGPoint(x: x, y: y)
        }
        // 找不到包含中心點的螢幕時，夾回最近螢幕
        let nearest = list.min(by: { distanceSquared(from: center, to: $0) < distanceSquared(from: center, to: $1) }) ?? fallback
        return clampToScreen(origin, size: size, screen: nearest)
    }

    private static func distanceSquared(from pt: CGPoint, to rect: CGRect) -> CGFloat {
        let cx = min(max(pt.x, rect.minX), rect.maxX)
        let cy = min(max(pt.y, rect.minY), rect.maxY)
        let dx = pt.x - cx
        let dy = pt.y - cy
        return dx * dx + dy * dy
    }

    /// 尋找指定座標與實際尺寸對應的螢幕（以最大交集面積判定，中／大號跨螢幕重啟不再誤判至另一側）
    static func screenForSavedPoint(_ point: CGPoint, size: CGSize, screens: [NSScreen]) -> CGRect {
        let frames = screens.map(\.frame)
        let visibles = screens.map(\.visibleFrame)
        let fallback = (screens.first ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        return targetVisibleFrame(forSavedTopLeft: point, size: size, screenFrames: frames, visibleFrames: visibles, fallback: fallback)
    }

    static func targetVisibleFrame(
        forSavedTopLeft point: CGPoint,
        size: CGSize,
        screenFrames: [CGRect],
        visibleFrames: [CGRect],
        fallback: CGRect
    ) -> CGRect {
        guard !screenFrames.isEmpty, screenFrames.count == visibleFrames.count else { return fallback }
        let widgetRect = CGRect(x: point.x, y: point.y - size.height, width: size.width, height: size.height)

        // 1. 優先選擇與實際小工具矩形交集面積最大的螢幕
        var bestIdx: Int? = nil
        var bestArea: CGFloat = 0
        for (idx, sf) in screenFrames.enumerated() {
            let inter = widgetRect.intersection(sf)
            if !inter.isNull && !inter.isEmpty {
                let area = inter.width * inter.height
                if area > bestArea {
                    bestArea = area
                    bestIdx = idx
                }
            }
        }
        if let bestIdx {
            return visibleFrames[bestIdx]
        }

        // 2. 拔除副螢幕導致完全不在任一螢幕內時，選距離實際中心點最近的螢幕
        let center = CGPoint(x: widgetRect.midX, y: widgetRect.midY)
        if let nearestIdx = screenFrames.indices.min(by: { distanceSquared(from: center, to: screenFrames[$0]) < distanceSquared(from: center, to: screenFrames[$1]) }) {
            return visibleFrames[nearestIdx]
        }
        return fallback
    }

    /// 自動擺放：從左上角開始找空位，避開既有小工具與系統原生桌面小工具
    static func findAutoOrigin(
        for size: CGSize,
        occupiedFrames: [CGRect],
        screenFrame: CGRect
    ) -> CGPoint {
        let systemWidgetFrames = detectSystemDesktopWidgetFrames()
        let allOccupied = (occupiedFrames + systemWidgetFrames).map { $0.insetBy(dx: -gap + 2, dy: -gap + 2) }

        let startX = screenFrame.minX + screenMargin
        let startTopY = screenFrame.maxY - screenMargin
        let stepX: CGFloat = 180.0 // 164 + 16
        let stepY: CGFloat = 180.0

        // 先試整齊網格（由上到下、由左到右，優先左側欄排列）
        var colX = startX
        while colX + size.width <= screenFrame.maxX - screenMargin + 1 {
            var topY = startTopY
            while topY - size.height >= screenFrame.minY + screenMargin - 1 {
                let candidate = CGRect(x: colX, y: topY - size.height, width: size.width, height: size.height)
                if !allOccupied.contains(where: { $0.intersects(candidate) }) {
                    return candidate.origin
                }
                topY -= stepY
            }
            colX += stepX
        }

        // 較精細步距回退掃描
        var fineX = startX
        while fineX + size.width <= screenFrame.maxX - screenMargin {
            var fineTopY = startTopY
            while fineTopY - size.height >= screenFrame.minY + screenMargin {
                let candidate = CGRect(x: fineX, y: fineTopY - size.height, width: size.width, height: size.height)
                if !allOccupied.contains(where: { $0.intersects(candidate) }) {
                    return candidate.origin
                }
                fineTopY -= 44
            }
            fineX += 44
        }

        return CGPoint(x: startX, y: startTopY - size.height)
    }

    /// 偵測 macOS 系統內建桌面 WidgetKit 小工具佔用區域（AppKit 座標系）
    static func detectSystemDesktopWidgetFrames() -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]],
              let mainHeight = NSScreen.screens.first?.frame.height else {
            return []
        }

        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        var rects: [CGRect] = []

        for info in list {
            guard let owner = info[kCGWindowOwnerName as String] as? String,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any] else {
                continue
            }

            let isSystemWidgetOwner = owner == "Notification Center" || owner == "NotificationCenter" || owner.contains("Widget")
            let isNearDesktopLayer = layer >= desktopLevel - 5 && layer <= desktopLevel + 10
            guard isSystemWidgetOwner && isNearDesktopLayer else { continue }

            var cgRect = CGRect.zero
            if CGRectMakeWithDictionaryRepresentation(boundsDict as CFDictionary, &cgRect) {
                guard cgRect.width >= 100, cgRect.height >= 100, cgRect.width < 900 else { continue }
                // CGWindow 座標原點在主螢幕左上角，轉為 AppKit 左下角座標
                let appKitY = mainHeight - cgRect.origin.y - cgRect.height
                rects.append(CGRect(x: cgRect.origin.x, y: appKitY, width: cgRect.width, height: cgRect.height))
            }
        }
        return rects
    }

    /// 左上角座標（用於持久化）轉 AppKit 左下角座標
    static func topLeftToAppKitOrigin(_ topLeft: CGPoint, height: CGFloat, screen: CGRect) -> CGPoint {
        CGPoint(x: topLeft.x, y: screen.maxY - topLeft.y - height)
    }

    /// AppKit 左下角座標轉左上角座標（用於持久化）
    static func appKitOriginToTopLeft(_ origin: CGPoint, height: CGFloat, screen: CGRect) -> CGPoint {
        CGPoint(x: origin.x, y: screen.maxY - origin.y - height)
    }
}
