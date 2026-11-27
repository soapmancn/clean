import AppKit
import MoleUICore

@MainActor
public enum MenuBarStatusRenderer {
    private static let font = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize,
        weight: .regular
    )
    private static let height: CGFloat = 22

    private static let cpuWidth = measureWidth("C99%")
    private static let memWidth = measureWidth("M99%")
    private static let diskWidth = measureWidth("D99%")
    private static let tempWidth = measureWidth("T99°C")
    private static let downWidth = measureWidth("↓1.2M")
    private static let upWidth = measureWidth("↑1.2M")
    private static let spaceWidth = measureWidth(" ")

    private static func measureWidth(_ text: String) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        return ceil((text as NSString).size(withAttributes: attrs).width)
    }

    private struct Slot {
        let text: String
        let width: CGFloat
    }

    public static func render(appState: AppState, snapshot: SystemMetricsSnapshot) -> NSImage {
        let ready = snapshot.memoryTotalBytes > 0
        var slots: [Slot] = []

        if appState.menuBarShowCPU {
            let text = ready ? String(format: "C%.0f%%", snapshot.cpuTotalPercent) : "C--%"
            slots.append(Slot(text: text, width: cpuWidth))
        }
        if appState.menuBarShowMemory {
            let text = ready ? String(format: "M%.0f%%", snapshot.memoryUsedPercent) : "M--%"
            slots.append(Slot(text: text, width: memWidth))
        }
        if appState.menuBarShowDisk {
            let text = ready ? String(format: "D%.0f%%", snapshot.diskUsedPercent) : "D--%"
            slots.append(Slot(text: text, width: diskWidth))
        }
        if appState.menuBarShowTemperature {
            let text: String
            if ready, let temp = snapshot.temperatureCelsius {
                text = String(format: "T%.0f°C", temp)
            } else {
                text = "T--"
            }
            slots.append(Slot(text: text, width: tempWidth))
        }
        if appState.menuBarShowNetwork {
            let down = ready ? "↓" + ByteFormatter.formatMenuBarRate(snapshot.networkRxBytesPerSec) : "↓0.0K"
            let up = ready ? "↑" + ByteFormatter.formatMenuBarRate(snapshot.networkTxBytesPerSec) : "↑0.0K"
            slots.append(Slot(text: down, width: downWidth))
            slots.append(Slot(text: up, width: upWidth))
        }

        guard !slots.isEmpty else {
            return NSImage(size: NSSize(width: 1, height: height))
        }

        let gaps = CGFloat(max(0, slots.count - 1)) * spaceWidth
        let totalWidth = ceil(slots.reduce(0) { $0 + $1.width } + gaps)
        let imageSize = NSSize(width: totalWidth, height: height)

        let image = NSImage(size: imageSize)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(totalWidth * 2),
            pixelsHigh: Int(height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = imageSize

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let sampleSize = ("C99%" as NSString).size(withAttributes: attrs)
        let yOffset = floor((height - sampleSize.height) / 2.0)

        var x: CGFloat = 0
        for (idx, slot) in slots.enumerated() {
            let nsText = slot.text as NSString
            let actualWidth = nsText.size(withAttributes: attrs).width
            if actualWidth > slot.width, let cg = NSGraphicsContext.current?.cgContext {
                cg.saveGState()
                cg.translateBy(x: x, y: yOffset)
                cg.scaleBy(x: slot.width / actualWidth, y: 1.0)
                nsText.draw(at: .zero, withAttributes: attrs)
                cg.restoreGState()
            } else {
                nsText.draw(at: NSPoint(x: x, y: yOffset), withAttributes: attrs)
            }
            x += slot.width + (idx == slots.count - 1 ? 0 : spaceWidth)
        }

        NSGraphicsContext.restoreGraphicsState()
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}
