import AppKit

/// Computes the bar and collapsed notch frames in global display coordinates.
struct DisplayGeometry {
    let bar: NSRect
    let notch: NSRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    init(screen: NSRect, barHeight: CGFloat, horizontalCut: CGFloat, verticalCut: CGFloat,
         physicalNotchWidth: CGFloat?, physicalNotchHeight: CGFloat?) {
        bar = NSRect(x: screen.minX + horizontalCut, y: screen.maxY - barHeight - verticalCut,
                     width: max(1, screen.width - horizontalCut * 2), height: max(1, barHeight - verticalCut))
        notchWidth = max(120, physicalNotchWidth ?? 0)
        notchHeight = max(8, physicalNotchHeight ?? 0)
        notch = NSRect(x: screen.midX - notchWidth / 2 + 5, y: screen.maxY - notchHeight + 5,
                       width: notchWidth - 10, height: max(3, notchHeight - 5))
    }
}

