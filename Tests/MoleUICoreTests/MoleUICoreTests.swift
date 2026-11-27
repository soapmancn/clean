import CoreGraphics
import Foundation
import Testing
@testable import MoleUICore

@Suite("MoleUICore Tests")
struct MoleUICoreTests {
    @Test("ANSI stripper and byte size parser")
    func ansiStripperAndByteSizeParser() {
        let raw = "\u{1B}[35mClean Your Mac\u{1B}[0m\r\n✓ Cache · 1.05GB"
        let stripped = ANSIStripper.strip(raw)
        #expect(!stripped.contains("\u{1B}"))
        #expect(stripped.contains("Clean Your Mac"))

        #expect(ByteSizeParser.parseToBytes("53.1MB") == 53_100_000)
        #expect(ByteSizeParser.parseToBytes("1.05GB") == 1_050_000_000)
        #expect(ByteSizeParser.parseToBytes("--") == 0)
        #expect(ByteSizeParser.parseToBytes("size unknown") == 0)
    }

    @Test("Clean preview file parser avoids ancestor double counting")
    func cleanPreviewParserWithFileFixture() {
        let fixture = """
        # Mole Cleanup Preview - 2026-11-27 18:00:00

        === User app caches ===
        /Users/test/Library/Caches/com.example.app  # 120.5MB, 3 items
        /Users/test/Library/Caches/com.example.app/sub  # 20.0MB, counted under /Users/test/Library/Caches/com.example.app

        === Developer caches ===
        /Users/test/Library/Developer/Xcode/DerivedData  # 2.50GB
        """

        let result = CleanPreviewParser.parse(previewFileContent: fixture)
        #expect(result.categories.count == 2)
        #expect(result.categories[0].name == "User app caches")
        #expect(result.categories[0].totalBytes == 120_500_000)
        #expect(result.categories[1].safetyLevel == .devCache)
        #expect(result.totalBytes == 120_500_000 + 2_500_000_000)
        #expect(result.totalItems == 4)
    }

    @Test("Clean preview stdout fallback parser")
    func cleanPreviewStdoutFallbackParser() {
        let stdout = """
        ➤ User app caches
        ○ Safari cache 42.0MB
        ➤ Browser logs
        • Chrome crashpad 10.5MB
        """
        let result = CleanPreviewParser.parse(stdout: stdout)
        #expect(result.categories.count == 2)
        #expect(result.totalBytes == 52_500_000)
    }

    @Test("JSON parsers match Mole 1.74.0 formats")
    func jsonParsersMatchMole174Formats() throws {
        let uninstallJSON = """
        [
          {"name": "Visual Studio Code", "bundle_id": "com.microsoft.VSCode", "source": "App", "uninstall_name": "Visual Studio Code", "path": "/Applications/Visual Studio Code.app", "size": "1.05GB"},
          {"name": "LibreOffice", "bundle_id": "org.libreoffice.script", "source": "Homebrew", "uninstall_name": "libreoffice", "path": "/Applications/LibreOffice.app", "size": "832.2MB"}
        ]
        """
        let apps = try MoleJSONParser.parseInstalledApps(uninstallJSON)
        #expect(apps.count == 2)
        #expect(!apps[0].isHomebrew)
        #expect(apps[1].isHomebrew)
        #expect(apps[0].sizeBytes == 1_050_000_000)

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
        #expect(analyze.entries.count == 2)
        #expect(analyze.entries[0].isDir)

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
        #expect(history.sessions.count == 1)
        #expect(history.deletions.first?.sizeBytes == 1_048_576)
    }

    @Test("Optimize output parser maps status lines to catalog")
    func optimizeOutputParser() {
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
        #expect(tasks.first(where: { $0.id == "cache_refresh" })?.status == .applied)
        #expect(tasks.first(where: { $0.id == "network_stack_optimize" })?.status == .skipped)
        #expect(tasks.first(where: { $0.id == "disk_verify" })?.status == .unchanged)
    }

    @Test("ConfigStore round-trips files in temp directory")
    func configStoreRoundTripInTempDirectory() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MoleUITest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ConfigStore(configDirectory: tempDir)
        try store.addCleanWhitelistPattern("$HOME/Library/Caches/Test/*")
        try store.addCleanWhitelistPattern("$HOME/Library/Caches/Test/*")
        #expect(store.loadCleanWhitelist() == ["$HOME/Library/Caches/Test/*"])

        try store.saveOptimizeWhitelist(["network_stack_optimize", "spotlight_index_optimize"])
        #expect(store.loadOptimizeWhitelist() == ["network_stack_optimize", "spotlight_index_optimize"])

        try store.savePurgePaths(["/Users/test/Code"])
        #expect(store.loadPurgePaths() == ["/Users/test/Code"])
    }

    @Test("Squarified treemap stays within bounds")
    func squarifiedTreemapStaysWithinBounds() {
        let entries = [
            AnalyzeEntry(name: "A", path: "/A", size: 500, isDir: true),
            AnalyzeEntry(name: "B", path: "/B", size: 300, isDir: true),
            AnalyzeEntry(name: "C", path: "/C", size: 200, isDir: false),
            AnalyzeEntry(name: "Zero", path: "/Z", size: 0, isDir: false)
        ]
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        let rects = SquarifiedTreemap.layout(entries: entries, in: bounds)
        #expect(rects.count == 3)
        for tile in rects {
            #expect(tile.rect.width > 0)
            #expect(tile.rect.height > 0)
            #expect(tile.rect.minX >= -0.5)
            #expect(tile.rect.minY >= -0.5)
            #expect(tile.rect.maxX <= bounds.maxX + 0.5)
            #expect(tile.rect.maxY <= bounds.maxY + 0.5)
        }
    }

    @Test("Native system metrics collector gathers valid snapshot")
    func nativeSystemMetricsCollector() {
        let collector = NativeSystemMetricsCollector()
        let snap = collector.collectSnapshot(includeProcesses: false)
        #expect(snap.memoryTotalBytes > 0)
        #expect(snap.diskTotalBytes > 0)
        #expect(snap.uptimeSeconds > 0)
    }
}
