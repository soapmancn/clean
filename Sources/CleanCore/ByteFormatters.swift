import Foundation

// MARK: - Byte Parsing & Formatting

public enum ByteSizeParser {
    public static func parseToBytes(_ text: String) -> Int64 {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != "--", !cleaned.localizedCaseInsensitiveContains("unknown") else {
            return 0
        }

        let pattern = #"([0-9]+(?:\.[0-9]+)?)\s*(TB|TiB|GB|GiB|MB|MiB|KB|KiB|B)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: cleaned, options: [], range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)),
              let numberRange = Range(match.range(at: 1), in: cleaned),
              let unitRange = Range(match.range(at: 2), in: cleaned),
              let value = Double(cleaned[numberRange]) else {
            return 0
        }

        let unit = cleaned[unitRange].uppercased()
        let multiplier: Double
        switch unit {
        case "B": multiplier = 1
        case "KB": multiplier = 1_000
        case "KIB": multiplier = 1_024
        case "MB": multiplier = 1_000_000
        case "MIB": multiplier = 1_048_576
        case "GB": multiplier = 1_000_000_000
        case "GIB": multiplier = 1_073_741_824
        case "TB": multiplier = 1_000_000_000_000
        case "TIB": multiplier = 1_099_511_627_776
        default: multiplier = 1
        }
        return Int64((value * multiplier).rounded())
    }
}

public enum ByteFormatter {
    public static func format(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    public static func formatMemory(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    public static func formatCompactRate(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond < 1024 {
            return String(format: "%.0f B/s", max(0, bytesPerSecond))
        } else if bytesPerSecond < 1_000_000 {
            return String(format: "%.1f KB/s", bytesPerSecond / 1000.0)
        } else if bytesPerSecond < 1_000_000_000 {
            return String(format: "%.2f MB/s", bytesPerSecond / 1_000_000.0)
        } else {
            return String(format: "%.2f GB/s", bytesPerSecond / 1_000_000_000.0)
        }
    }

    public static func formatMenuBarRate(_ bytesPerSecond: Double) -> String {
        let rate = max(0, bytesPerSecond)
        if rate < 9_950 {
            return String(format: "%.1fK", rate / 1_000.0)
        } else if rate < 99_500 {
            return String(format: "%.0fK", rate / 1_000.0)
        } else if rate < 9_950_000 {
            return String(format: "%.1fM", rate / 1_000_000.0)
        } else if rate < 99_500_000 {
            return String(format: "%.0fM", rate / 1_000_000.0)
        } else {
            return String(format: "%.1fG", rate / 1_000_000_000.0)
        }
    }

    public static func formatUptime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 {
            return L10n.f("%@天 %@小时 %@分", "\(days)", "\(hours)", "\(minutes)")
        } else if hours > 0 {
            return L10n.f("%@小时 %@分", "\(hours)", "\(minutes)")
        } else {
            return L10n.f("%@分", "\(minutes)")
        }
    }
}
