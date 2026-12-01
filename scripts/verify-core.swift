import CoreGraphics
import Foundation
import MoleUICore

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

// 1. ANSIStripper & ByteSizeParser
do {
    let raw = "\u{1B}[35mClean Your Mac\u{1B}[0m\r\n✓ Cache · 1.05GB"
    let stripped = ANSIStripper.strip(raw)
    check(!stripped.contains("\u{1B}"), "ANSI codes stripped")
    check(stripped.contains("Clean Your Mac"), "Text preserved")
    check(ByteSizeParser.parseToBytes("53.1MB") == 53_100_000, "53.1MB")
    check(ByteSizeParser.parseToBytes("1.05GB") == 1_050_000_000, "1.05GB")
    check(ByteSizeParser.parseToBytes("--") == 0, "-- is 0")
    check(ByteSizeParser.parseToBytes("size unknown") == 0, "unknown is 0")
    check(ByteFormatter.formatMenuBarRate(0) == "0.0K", "0 -> 0.0K")
    check(ByteFormatter.formatMenuBarRate(1_000) == "1.0K", "1000 -> 1.0K")
    check(ByteFormatter.formatMenuBarRate(25_000) == "25K", "25K")
    check(ByteFormatter.formatMenuBarRate(99_000) == "99K", "99K")
    check(ByteFormatter.formatMenuBarRate(100_000) == "0.1M", "100KB/s -> 0.1M")
    check(ByteFormatter.formatMenuBarRate(1_500_000) == "1.5M", "1.5M")
    check(ByteFormatter.formatMenuBarRate(48_000_000) == "48M", "48M")
    print("PASS: ANSIStripper & ByteSizeParser")
}

// 2. CleanPreviewParser file fixture
do {
    let fixture = """
    # Mole Cleanup Preview - 2026-11-27 18:00:00

    === User app caches ===
    /Users/test/Library/Caches/com.example.app  # 120.5MB, 3 items
    /Users/test/Library/Caches/com.example.app/sub  # 20.0MB, counted under /Users/test/Library/Caches/com.example.app

    === Developer caches ===
    /Users/test/Library/Developer/Xcode/DerivedData  # 2.50GB
    """
    let result = CleanPreviewParser.parse(previewFileContent: fixture)
    check(result.categories.count == 2, "2 categories")
    check(result.categories[0].totalBytes == 120_500_000, "No ancestor double counting")
    check(result.categories[1].safetyLevel == .devCache, "Dev cache classification")
    check(result.totalBytes == 120_500_000 + 2_500_000_000, "Total bytes")
    check(result.totalItems == 4, "Total items")
    print("PASS: CleanPreviewParser (file fixture)")
}

// 3. CleanPreviewParser stdout fallback
do {
    let stdout = """
    ➤ User app caches
    ○ Safari cache 42.0MB
    ➤ Browser logs
    • Chrome crashpad 10.5MB
    """
    let result = CleanPreviewParser.parse(stdout: stdout)
    check(result.categories.count == 2, "2 stdout categories")
    check(result.totalBytes == 52_500_000, "Stdout total bytes")
    print("PASS: CleanPreviewParser (stdout fallback)")
}

// 4. JSON parsers against Mole 1.74.0 schemas
do {
    let uninstallJSON = """
    [
      {"name": "Visual Studio Code", "bundle_id": "com.microsoft.VSCode", "source": "App", "uninstall_name": "Visual Studio Code", "path": "/Applications/Visual Studio Code.app", "size": "1.05GB"},
      {"name": "LibreOffice", "bundle_id": "org.libreoffice.script", "source": "Homebrew", "uninstall_name": "libreoffice", "path": "/Applications/LibreOffice.app", "size": "832.2MB"}
    ]
    """
    let apps = try MoleJSONParser.parseInstalledApps(uninstallJSON)
    check(apps.count == 2 && !apps[0].isHomebrew && apps[1].isHomebrew, "InstalledApp decoding")

    let analyzeJSON = """
    {
      "scan_status": "complete",
      "path": "/Users/test",
      "overview": false,
      "entries": [
        {"scan_status": "complete", "name": "Library", "path": "/Users/test/Library", "size": 5000000, "is_dir": true, "last_access": "2026-11-26T18:00:00Z"},
        {"scan_status": "complete", "name": "notes.txt", "path": "/Users/test/notes.txt", "size": 1024, "is_dir": false}
      ]
    }
    """
    let analyze = try MoleJSONParser.parseAnalyzeResponse(analyzeJSON)
    check(analyze.entries.count == 2 && analyze.entries[0].isDir, "AnalyzeResponse decoding")

    let historyJSON = """
    {
      "logs": {"operations": "/tmp/op.log", "deletions": "/tmp/del.log"},
      "limit": 5,
      "sessions": [
        {
          "command": "slim",
          "run_id": "123",
          "attribution": "run",
          "started_at": "2026-11-27 02:54:07",
          "ended_at": "2026-11-27 02:54:18",
          "items": 1,
          "size": "310.8MB",
          "operation_count": 2,
          "failed_tasks": 0,
          "actions": {"removed": 0, "trashed": 1, "skipped": 0, "failed": 0, "rebuilt": 1, "other": 0}
        }
      ],
      "deletions": [
        {"timestamp": "2026-11-27T02:54:18+0800", "mode": "trash", "status": "ok", "size_kb": 1024, "path": "/Applications/Test.app"}
      ]
    }
    """
    let history = try MoleJSONParser.parseHistoryResponse(historyJSON)
    check(history.sessions.count == 1 && history.deletions.first?.sizeBytes == 1_048_576, "HistoryResponse decoding")

    let uninstallPreviewText = """
    ○ DRY RUN MODE, No app files or settings will be modified
    ◎ Matched 1 app(s):
    1. Parsec  6.7MB  |  Last: Today
    Files to be removed:
    ◎ Parsec · 6.9MB
      ✓ /Applications/Parsec.app · 6.7MB
      ✓ ~/Library/Caches/tv.parsec.www · 217KB
      ◎ Review only: /private/var/db/receipts/tv.parsec.www.bom · 61KB
    ➤ Remove 1 app, 6.9MB
    """
    let preview = UninstallPreviewParser.parse(appName: "Parsec", output: uninstallPreviewText)
    check(preview.items.count == 3, "Only real filesystem paths parsed (\(preview.items.count))")
    check(preview.warnings.isEmpty, "No false banner warnings")
    print("PASS: MoleJSONParser & UninstallPreviewParser")
}

// 5. OptimizeOutputParser
do {
    var tasks = OptimizeTask.defaultCatalog
    let output = """
    ➤ Finder Cache Refresh
    ✓ QuickLook thumbnails refreshed
    ➤ Network Stack Refresh
    ◎ Skipped due to active VPN
    ➤ Disk Health
    ✓ Filesystem already healthy
    """
    OptimizeOutputParser.apply(output: output, to: &tasks)
    check(tasks.first(where: { $0.id == "cache_refresh" })?.status == .applied, "Applied status")
    check(tasks.first(where: { $0.id == "network_stack_optimize" })?.status == .skipped, "Skipped status")
    check(tasks.first(where: { $0.id == "disk_verify" })?.status == .unchanged, "Unchanged status")
    print("PASS: OptimizeOutputParser")
}

// 6. ConfigStore round-trip
do {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MoleUITest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let store = ConfigStore(configDirectory: tempDir)
    try store.addCleanWhitelistPattern("$HOME/Library/Caches/Test/*")
    try store.addCleanWhitelistPattern("$HOME/Library/Caches/Test/*")
    check(store.loadCleanWhitelist() == ["$HOME/Library/Caches/Test/*"], "Clean whitelist deduplication")
    try store.saveOptimizeWhitelist(["network_stack_optimize", "spotlight_index_optimize"])
    check(store.loadOptimizeWhitelist() == ["network_stack_optimize", "spotlight_index_optimize"], "Optimize whitelist")
    try store.savePurgePaths(["/Users/test/Code"])
    check(store.loadPurgePaths() == ["/Users/test/Code"], "Purge paths")
    print("PASS: ConfigStore")
}

// 7. SquarifiedTreemap
do {
    let entries = [
        AnalyzeEntry(name: "A", path: "/A", size: 500, isDir: true),
        AnalyzeEntry(name: "B", path: "/B", size: 300, isDir: true),
        AnalyzeEntry(name: "C", path: "/C", size: 200, isDir: false),
        AnalyzeEntry(name: "Zero", path: "/Z", size: 0, isDir: false)
    ]
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
    let rects = SquarifiedTreemap.layout(entries: entries, in: bounds)
    check(rects.count == 3, "3 positive rects")
    for tile in rects {
        check(tile.rect.width > 0 && tile.rect.height > 0, "Positive dimensions")
        check(tile.rect.minX >= -0.5 && tile.rect.minY >= -0.5, "Within min bounds")
        check(tile.rect.maxX <= bounds.maxX + 0.5 && tile.rect.maxY <= bounds.maxY + 0.5, "Within max bounds")
    }
    print("PASS: SquarifiedTreemap")
}

// 8. NativeSystemMetricsCollector
do {
    let collector = NativeSystemMetricsCollector()
    let snap = collector.collectSnapshot(includeProcesses: false)
    check(snap.memoryTotalBytes > 0 && snap.diskTotalBytes > 0 && snap.diskFreeBytes > 0 && snap.uptimeSeconds > 0, "Valid system snapshot")
    let tempStr = snap.temperatureCelsius.map { String(format: "%.1f°C", $0) } ?? "N/A"
    print("PASS: NativeSystemMetricsCollector (RAM: \(ByteFormatter.formatMemory(snap.memoryTotalBytes)), Disk Free: \(ByteFormatter.format(snap.diskFreeBytes)), Temp: \(tempStr))")
}

// 9. Live integration with local `mo` CLI
let sema = DispatchSemaphore(value: 0)
Task {
    let runner = MoleCLIRunner.shared
    let ver = await runner.detectVersion()
    check(ver != nil, "mo binary detected")
    let listRes = try await runner.run(arguments: ["uninstall", "--list"])
    let apps = try MoleJSONParser.parseInstalledApps(listRes.stdout)
    check(!apps.isEmpty, "mo uninstall --list parsed \(apps.count) apps")
    let analyzeRes = try await runner.run(arguments: ["analyze", "--json", "/opt/homebrew/Cellar/mole/1.74.0"])
    let analyze = try MoleJSONParser.parseAnalyzeResponse(analyzeRes.stdout)
    check(!analyze.entries.isEmpty, "mo analyze --json parsed \(analyze.entries.count) entries")
    let histRes = try await runner.run(arguments: ["history", "--json", "--limit", "5"])
    let hist = try MoleJSONParser.parseHistoryResponse(histRes.stdout)
    check(!hist.sessions.isEmpty, "mo history --json parsed \(hist.sessions.count) sessions")
    print("PASS: Live Mole CLI integration (v\(ver?.version ?? "?"), \(apps.count) apps, \(analyze.entries.count) analyze entries, \(hist.sessions.count) history sessions)")
    sema.signal()
}
sema.wait()
print("ALL 9 VERIFICATION SUITES PASSED!")
