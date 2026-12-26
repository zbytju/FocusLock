import Foundation
import CoreGraphics

public struct ScreenMetrics: Equatable, Sendable {
    public let frameAppKit: CGRect
    public let visibleFrameAppKit: CGRect

    public init(frameAppKit: CGRect, visibleFrameAppKit: CGRect) {
        self.frameAppKit = frameAppKit
        self.visibleFrameAppKit = visibleFrameAppKit
    }

    /// Top menu bar height in points on this display (0 if hidden or secondary without menu bar).
    public var menuBarHeight: CGFloat {
        max(0, frameAppKit.maxY - visibleFrameAppKit.maxY)
    }
}

public enum FocusGeometry {
    /// Converts an AppKit global rect (origin bottom-left of primary screen)
    /// into Quartz global coordinates (origin top-left of primary screen).
    public static func appKitToQuartz(rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Converts a Quartz global rect into AppKit global coordinates.
    public static func quartzToAppKit(rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Converts a Quartz global point into an AppKit global point.
    public static func quartzPointToAppKit(point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Converts an AppKit global point into a Quartz global point.
    public static func appKitPointToQuartz(point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Returns true when the Quartz cursor point lies inside any display's top menu bar strip.
    public static func isPointInMenuBar(
        quartzPoint: CGPoint,
        screens: [ScreenMetrics],
        primaryScreenHeight: CGFloat
    ) -> Bool {
        for screen in screens {
            let screenQuartz = appKitToQuartz(rect: screen.frameAppKit, primaryScreenHeight: primaryScreenHeight)
            guard quartzPoint.x >= screenQuartz.minX && quartzPoint.x <= screenQuartz.maxX else {
                continue
            }
            // Use actual visible menu bar height, with a minimum 24pt guard if menu bar is present.
            let barHeight = max(screen.menuBarHeight, 24)
            if quartzPoint.y >= screenQuartz.minY && quartzPoint.y <= screenQuartz.minY + barHeight {
                return true
            }
        }
        return false
    }

    /// Clamps a window origin so it remains fully inside the target visible frame.
    public static func clampedOrigin(
        origin: CGPoint,
        size: CGSize,
        within bounds: CGRect,
        margin: CGFloat = 8
    ) -> CGPoint {
        let minX = bounds.minX + margin
        let maxX = max(minX, bounds.maxX - size.width - margin)
        let minY = bounds.minY + margin
        let maxY = max(minY, bounds.maxY - size.height - margin)
        return CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }
}
