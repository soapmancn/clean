import CoreGraphics
import Foundation

public struct TreemapRect: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let size: Int64
    public let isDir: Bool
    public let rect: CGRect
    public let colorIndex: Int

    public init(id: String, name: String, path: String, size: Int64, isDir: Bool, rect: CGRect, colorIndex: Int) {
        self.id = id
        self.name = name
        self.path = path
        self.size = size
        self.isDir = isDir
        self.rect = rect
        self.colorIndex = colorIndex
    }
}

public enum SquarifiedTreemap {
    public static func layout(entries: [AnalyzeEntry], in bounds: CGRect, maxItems: Int = 32) -> [TreemapRect] {
        guard bounds.width > 1, bounds.height > 1 else { return [] }
        let positive = entries
            .filter { $0.size > 0 }
            .sorted { $0.size > $1.size }
        guard !positive.isEmpty else { return [] }

        let head = Array(positive.prefix(maxItems))
        let totalSize = head.reduce(0.0) { $0 + Double($1.size) }
        guard totalSize > 0 else { return [] }

        let totalArea = Double(bounds.width * bounds.height)
        var weightedItems = head.enumerated().map { idx, entry in
            (index: idx, entry: entry, area: (Double(entry.size) / totalSize) * totalArea)
        }

        var result: [TreemapRect] = []
        var remainingRect = bounds
        var currentRow: [(index: Int, entry: AnalyzeEntry, area: Double)] = []

        func shortSide(_ r: CGRect) -> Double {
            Double(min(r.width, r.height))
        }

        func worstAspect(row: [(index: Int, entry: AnalyzeEntry, area: Double)], width: Double) -> Double {
            guard !row.isEmpty, width > 0 else { return .infinity }
            let sum = row.reduce(0.0) { $0 + $1.area }
            guard sum > 0 else { return .infinity }
            let minA = row.map(\.area).min() ?? 1
            let maxA = row.map(\.area).max() ?? 1
            let w2 = width * width
            let s2 = sum * sum
            return max((w2 * maxA) / s2, s2 / (w2 * max(0.0001, minA)))
        }

        func commitRow(_ row: [(index: Int, entry: AnalyzeEntry, area: Double)]) {
            guard !row.isEmpty else { return }
            let sumArea = row.reduce(0.0) { $0 + $1.area }
            let horizontalSplit = remainingRect.width >= remainingRect.height

            if horizontalSplit {
                let sliceWidth = min(remainingRect.width, CGFloat(sumArea / Double(max(1, remainingRect.height))))
                var y = remainingRect.minY
                for item in row {
                    let h = sliceWidth > 0 ? CGFloat(item.area / Double(sliceWidth)) : 0
                    let r = CGRect(x: remainingRect.minX, y: y, width: sliceWidth, height: max(0, h))
                    result.append(TreemapRect(
                        id: item.entry.path,
                        name: item.entry.name,
                        path: item.entry.path,
                        size: item.entry.size,
                        isDir: item.entry.isDir,
                        rect: r,
                        colorIndex: item.index
                    ))
                    y += h
                }
                remainingRect = CGRect(
                    x: remainingRect.minX + sliceWidth,
                    y: remainingRect.minY,
                    width: max(0, remainingRect.width - sliceWidth),
                    height: remainingRect.height
                )
            } else {
                let sliceHeight = min(remainingRect.height, CGFloat(sumArea / Double(max(1, remainingRect.width))))
                var x = remainingRect.minX
                for item in row {
                    let w = sliceHeight > 0 ? CGFloat(item.area / Double(sliceHeight)) : 0
                    let r = CGRect(x: x, y: remainingRect.minY, width: max(0, w), height: sliceHeight)
                    result.append(TreemapRect(
                        id: item.entry.path,
                        name: item.entry.name,
                        path: item.entry.path,
                        size: item.entry.size,
                        isDir: item.entry.isDir,
                        rect: r,
                        colorIndex: item.index
                    ))
                    x += w
                }
                remainingRect = CGRect(
                    x: remainingRect.minX,
                    y: remainingRect.minY + sliceHeight,
                    width: remainingRect.width,
                    height: max(0, remainingRect.height - sliceHeight)
                )
            }
        }

        while !weightedItems.isEmpty {
            let next = weightedItems[0]
            let w = shortSide(remainingRect)
            if currentRow.isEmpty || worstAspect(row: currentRow + [next], width: w) <= worstAspect(row: currentRow, width: w) {
                currentRow.append(next)
                weightedItems.removeFirst()
            } else {
                commitRow(currentRow)
                currentRow.removeAll()
            }
        }
        commitRow(currentRow)

        return result
    }
}
