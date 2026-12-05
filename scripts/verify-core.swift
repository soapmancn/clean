import CleanCore
import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

// 1. ByteSizeParser & ByteFormatter
do {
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
    print("PASS: 1. ByteSizeParser & ByteFormatter")
}

// 2. ConfigStore whitelist & glob matching
do {
    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("CleanConfigTest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempRoot) }
    let fakeHome = tempRoot.appendingPathComponent("Home")
    let configDir = tempRoot.appendingPathComponent("Config")
    let store = ConfigStore(configDirectory: configDir, homeDirectory: fakeHome)

    try store.addCleanWhitelistPattern("$HOME/Library/Caches/com.protected/*")
    try store.addCleanWhitelistPattern("$HOME/Library/Caches/com.protected/*")
    check(store.loadCleanWhitelist() == ["$HOME/Library/Caches/com.protected/*"], "Whitelist deduplication")
    check(store.isWhitelisted(path: fakeHome.appendingPathComponent("Library/Caches/com.protected/data.bin").path), "Glob prefix match")
    check(!store.isWhitelisted(path: fakeHome.appendingPathComponent("Library/Caches/com.other/data.bin").path), "Non-matching path")
    print("PASS: 2. ConfigStore & isWhitelisted")
}

// 3. NativeFileSystemHelpers safety guards
do {
    let fakeHome = "/Users/clean_test_user"
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "/", homePath: fakeHome), "Root forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "/System/Library/Caches", homePath: fakeHome), "/System forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: fakeHome, homePath: fakeHome), "Home root forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/Library/Caches", homePath: fakeHome), "Caches root forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/.Trash", homePath: fakeHome), "Trash root forbidden")
    check(NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/Library/Caches/com.example.app", homePath: fakeHome), "Cache subdir allowed")
    check(NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/.Trash/old_file.zip", homePath: fakeHome), "Trash child allowed")
    print("PASS: 3. NativeFileSystemHelpers.isSafeToDelete")
}

let sema = DispatchSemaphore(value: 0)
Task {
    let fm = FileManager.default

    // 4. NativeCleanerEngine scan & clean on isolated fixture
    do {
        let fixtureRoot = fm.temporaryDirectory.appendingPathComponent("CleanEngineFixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fixtureRoot) }
        let fakeHome = fixtureRoot.appendingPathComponent("Home")
        let configDir = fixtureRoot.appendingPathComponent("Config")
        let store = ConfigStore(configDirectory: configDir, homeDirectory: fakeHome)

        let cleanableCache = fakeHome.appendingPathComponent("Library/Caches/com.example.junk/blob.bin")
        let protectedCache = fakeHome.appendingPathComponent("Library/Caches/com.protected.app/keep.bin")
        let chromeCache = fakeHome.appendingPathComponent("Library/Caches/Google/Chrome/cache.bin")
        try fm.createDirectory(at: cleanableCache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: protectedCache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: chromeCache.deletingLastPathComponent(), withIntermediateDirectories: true)

        try Data(repeating: 0xAA, count: 4096).write(to: cleanableCache)
        try Data(repeating: 0xBB, count: 4096).write(to: protectedCache)
        try Data(repeating: 0xCC, count: 4096).write(to: chromeCache)
        try store.addCleanWhitelistPattern("$HOME/Library/Caches/com.protected.app/*")

        let preview = try await NativeCleanerEngine.shared.scan(homeDirectory: fakeHome, configStore: store)
        let allItems = preview.categories.flatMap(\.items)
        check(allItems.contains { $0.path.contains("com.example.junk") }, "Junk cache scanned")
        check(allItems.contains { $0.path.contains("Google/Chrome") }, "Browser cache scanned")
        check(!allItems.contains { $0.path.contains("com.protected.app") }, "Whitelisted item skipped")
        check(preview.totalBytes == 8192, "Exact allocated total bytes (8192, got \(preview.totalBytes))")

        let cleanResult = await NativeCleanerEngine.shared.clean(
            items: allItems,
            moveToTrash: false,
            configStore: store,
            homeDirectory: fakeHome
        )
        check(cleanResult.removedCount == 2 && cleanResult.failedItems.isEmpty, "Cleaned 2 items safely")
        check(!fm.fileExists(atPath: cleanableCache.path), "Junk deleted")
        check(fm.fileExists(atPath: protectedCache.path), "Protected cache untouched")
        print("PASS: 4. NativeCleanerEngine (scan + whitelist + clean)")
    }

    // 5. NativeUninstallerEngine (live /Applications + leftover fixture)
    do {
        let installed = NativeUninstallerEngine.shared.quickScanInstalledApps()
        check(!installed.isEmpty, "Quick scanned \(installed.count) installed apps")

        let fixtureRoot = fm.temporaryDirectory.appendingPathComponent("CleanUninstallFixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fixtureRoot) }
        let fakeHome = fixtureRoot.appendingPathComponent("Home")
        let fakeSysLib = fixtureRoot.appendingPathComponent("SysLib")
        let fakeReceipts = fixtureRoot.appendingPathComponent("Receipts")
        let fakeAppPath = fixtureRoot.appendingPathComponent("TestSample.app")

        try fm.createDirectory(at: fakeAppPath.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data(repeating: 0x11, count: 2048).write(to: fakeAppPath.appendingPathComponent("Contents/PkgInfo"))

        let cacheMatch = fakeHome.appendingPathComponent("Library/Caches/com.example.TestSample/data.cache")
        let prefMatch = fakeHome.appendingPathComponent("Library/Preferences/com.example.TestSample.plist")
        let unrelated = fakeHome.appendingPathComponent("Library/Caches/com.apple.TestOther/keep.dat")
        try fm.createDirectory(at: cacheMatch.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: prefMatch.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: unrelated.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x22, count: 1024).write(to: cacheMatch)
        try Data(repeating: 0x33, count: 512).write(to: prefMatch)
        try Data(repeating: 0x44, count: 1024).write(to: unrelated)

        let fakeApp = InstalledApp(
            name: "TestSample",
            bundleId: "com.example.TestSample",
            source: "App",
            uninstallName: "TestSample",
            path: fakeAppPath.path,
            size: "2 KB",
            sizeBytesValue: 2048
        )

        let withoutPersonal = await NativeUninstallerEngine.shared.scanLeftovers(
            for: fakeApp,
            includePersonalData: false,
            homeDirectory: fakeHome,
            systemLibraryDirectory: fakeSysLib,
            receiptsDirectory: fakeReceipts
        )
        check(withoutPersonal.items.contains { $0.kind == .appBundle }, "App bundle included")
        check(withoutPersonal.items.contains { $0.kind == .leftover && $0.path.contains("com.example.TestSample") }, "Leftover cache matched")
        check(!withoutPersonal.items.contains { $0.kind == .personalData }, "Personal data excluded when toggle off")
        check(!withoutPersonal.items.contains { $0.path.contains("TestOther") }, "Unrelated path excluded")

        let withPersonal = await NativeUninstallerEngine.shared.scanLeftovers(
            for: fakeApp,
            includePersonalData: true,
            homeDirectory: fakeHome,
            systemLibraryDirectory: fakeSysLib,
            receiptsDirectory: fakeReceipts
        )
        check(withPersonal.items.contains { $0.kind == .personalData && $0.path.contains("com.example.TestSample.plist") }, "Personal data included when toggle on")

        // Verify anti-false-positive short-name guard (3 chars like "App")
        let shortApp = InstalledApp(name: "App", bundleId: "com.unique.ShortApp999", source: "App", uninstallName: "App", path: fakeAppPath.path, size: "2 KB")
        let shortScan = await NativeUninstallerEngine.shared.scanLeftovers(
            for: shortApp,
            includePersonalData: true,
            homeDirectory: fakeHome,
            systemLibraryDirectory: fakeSysLib,
            receiptsDirectory: fakeReceipts
        )
        check(shortScan.items.count == 1 && shortScan.items[0].kind == .appBundle, "Short name guard prevents false positives")
        print("PASS: 5. NativeUninstallerEngine (\(installed.count) live apps + fixture leftover scans)")
    }

    // 6. NativeSystemMetricsCollector
    do {
        let collector = NativeSystemMetricsCollector()
        let snap = collector.collectSnapshot(includeProcesses: false)
        check(snap.memoryTotalBytes > 0 && snap.diskTotalBytes > 0 && snap.diskFreeBytes > 0 && snap.uptimeSeconds > 0, "Valid system snapshot")
        let tempStr = snap.temperatureCelsius.map { String(format: "%.1f°C", $0) } ?? "N/A"
        print("PASS: 6. NativeSystemMetricsCollector (RAM: \(ByteFormatter.formatMemory(snap.memoryTotalBytes)), Disk Free: \(ByteFormatter.format(snap.diskFreeBytes)), Temp: \(tempStr))")
    }

    sema.signal()
}

sema.wait()
print("ALL 6 VERIFICATION SUITES PASSED!")
