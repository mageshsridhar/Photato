import CoreGraphics
import Foundation

/// Proportional mat geometry for the locked 3:4 even thin mat + vertically centered bottom Ribbon.
public struct FrameLayout: Equatable, Sendable {
    public let canvasSize: CGSize
    public let outerInset: CGFloat
    public let ribbonBandHeight: CGFloat
    public let photoRect: CGRect
    public let ribbonRect: CGRect

    /// Reference ratios on the canonical 1080 × 1440 export canvas:
    /// top = left = right = 38px; bottom Ribbon band = 102px (vertically centered).
    private static let insetRatio: CGFloat = 38.0 / 1080.0
    private static let ribbonBandRatio: CGFloat = 102.0 / 1080.0

    public static func make(canvasSize: CGSize) -> FrameLayout {
        let inset = canvasSize.width * insetRatio
        let bandHeight = canvasSize.width * ribbonBandRatio
        let photoWidth = max(0, canvasSize.width - inset * 2)
        let photoHeight = max(0, canvasSize.height - inset - bandHeight)

        let photoRect = CGRect(x: inset, y: inset, width: photoWidth, height: photoHeight)
        let ribbonRect = CGRect(x: inset, y: photoRect.maxY, width: photoWidth, height: bandHeight)

        return FrameLayout(
            canvasSize: canvasSize,
            outerInset: inset,
            ribbonBandHeight: bandHeight,
            photoRect: photoRect,
            ribbonRect: ribbonRect
        )
    }
}

/// Pure horizontal layout solver for the locked two-group Ribbon (gear left, exposure right).
public struct RibbonLayout: Equatable, Sendable {
    public let scale: CGFloat
    public let leftPositions: [CGFloat]
    public let rightPositions: [CGFloat]

    public static func resolve(
        availableWidth: CGFloat,
        leftItemWidths: [CGFloat],
        rightItemWidths: [CGFloat],
        baseGroupGap: CGFloat,
        minCenterGap: CGFloat
    ) -> RibbonLayout {
        let leftTotal = groupTotalWidth(leftItemWidths, gap: baseGroupGap)
        let rightTotal = groupTotalWidth(rightItemWidths, gap: baseGroupGap)
        let hasBothGroups = !leftItemWidths.isEmpty && !rightItemWidths.isEmpty
        let needed = leftTotal + rightTotal + (hasBothGroups ? minCenterGap : 0)

        let scale: CGFloat
        if needed > availableWidth, needed > 0 {
            scale = availableWidth / needed
        } else {
            scale = 1.0
        }

        let scaledGap = baseGroupGap * scale

        var leftPositions: [CGFloat] = []
        var lx: CGFloat = 0
        for width in leftItemWidths {
            leftPositions.append(lx)
            lx += width * scale + scaledGap
        }

        let scaledRightTotal = groupTotalWidth(rightItemWidths.map { $0 * scale }, gap: scaledGap)
        var rightPositions: [CGFloat] = []
        var rx = availableWidth - scaledRightTotal
        for width in rightItemWidths {
            rightPositions.append(rx)
            rx += width * scale + scaledGap
        }

        return RibbonLayout(
            scale: scale,
            leftPositions: leftPositions,
            rightPositions: rightPositions
        )
    }

    private static func groupTotalWidth(_ widths: [CGFloat], gap: CGFloat) -> CGFloat {
        guard !widths.isEmpty else { return 0 }
        return widths.reduce(0, +) + gap * CGFloat(widths.count - 1)
    }
}
