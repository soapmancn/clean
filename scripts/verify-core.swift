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

// 2. Localization (L10n) & UpdateChecker semver
do {
    let original = L10n.currentLanguage
    defer { L10n.currentLanguage = original }
    L10n.currentLanguage = .zhHans
    check(L10n.t("深度清理") == "深度清理", "zh-Hans identity")
    L10n.currentLanguage = .en
    check(L10n.t("深度清理") == "Deep Clean", "en translation")
    check(L10n.f("已清理 %@ 项，释放约 %@", "3", "1 GB") == "Cleaned 3 items, freed ~1 GB", "en format")
    L10n.currentLanguage = .zhHans

    check(UpdateChecker.compareSemver("1.2.0", isGreaterThan: "1.1.0"), "1.2.0 > 1.1.0")
    check(UpdateChecker.compareSemver("v1.1.1", isGreaterThan: "1.1.0"), "v1.1.1 > 1.1.0")
    check(!UpdateChecker.compareSemver("1.1.0", isGreaterThan: "1.1.0"), "1.1.0 == 1.1.0")
    check(!UpdateChecker.compareSemver("1.0.9", isGreaterThan: "1.1.0"), "1.0.9 < 1.1.0")
    print("PASS: 2. L10n & UpdateChecker semver")
}

// 3. ConfigStore whitelist, history & legacy Mole migration
do {
    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("CleanConfigTest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempRoot) }
    let fakeHome = tempRoot.appendingPathComponent("Home")
    let configDir = tempRoot.appendingPathComponent("Config")
    let legacyFile = fakeHome.appendingPathComponent(".config/mole/whitelist")
    try FileManager.default.createDirectory(at: legacyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "# legacy\n$HOME/Library/Caches/com.legacy/*\n".write(to: legacyFile, atomically: true, encoding: .utf8)

    let store = ConfigStore(configDirectory: configDir, homeDirectory: fakeHome)
    let migrated = store.migrateLegacyMoleWhitelistIfNeeded()
    check(migrated, "Legacy Mole whitelist migrated")
    check(store.loadCleanWhitelist() == ["$HOME/Library/Caches/com.legacy/*"], "Migrated line preserved")

    try store.addCleanWhitelistPattern("$HOME/Library/Caches/com.protected/*")
    try store.addCleanWhitelistPattern("$HOME/Library/Caches/com.protected/*")
    check(store.loadCleanWhitelist().count == 2, "Whitelist deduplication")
    check(store.isWhitelisted(path: fakeHome.appendingPathComponent("Library/Caches/com.protected/data.bin").path), "Glob prefix match")
    check(!store.isWhitelisted(path: fakeHome.appendingPathComponent("Library/Caches/com.other/data.bin").path), "Non-matching path")

    store.appendHistory(CleanHistoryRecord(kind: .clean, title: "Test Clean", freedBytes: 10_240, itemCount: 2))
    store.appendHistory(CleanHistoryRecord(kind: .uninstall, title: "Test App", freedBytes: 20_480, itemCount: 3))
    check(store.loadHistory().count == 2, "History saved")
    check(store.totalFreedBytes() == 30_720, "Total freed aggregated")
    store.clearHistory()
    check(store.loadHistory().isEmpty, "History cleared")
    print("PASS: 3. ConfigStore (whitelist + migration + history)")
}

// 4. NativeFileSystemHelpers safety guards
do {
    let fakeHome = "/Users/clean_test_user"
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "/", homePath: fakeHome), "Root forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "/System/Library/Caches", homePath: fakeHome), "/System forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: fakeHome, homePath: fakeHome), "Home root forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/Library/Caches", homePath: fakeHome), "Caches root forbidden")
    check(!NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/.Trash", homePath: fakeHome), "Trash root forbidden")
    check(NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/Library/Caches/com.example.app", homePath: fakeHome), "Cache subdir allowed")
    check(NativeFileSystemHelpers.isSafeToDelete(path: "\(fakeHome)/.Trash/old_file.zip", homePath: fakeHome), "Trash child allowed")
    print("PASS: 4. NativeFileSystemHelpers.isSafeToDelete")
}

let sema = DispatchSemaphore(value: 0)
Task {
    let fm = FileManager.default

    // 5. NativeCleanerEngine (parallel scan + in-use + review defaults + whitelist + clean)
    do {
        let fixtureRoot = fm.temporaryDirectory.appendingPathComponent("CleanEngineFixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fixtureRoot) }
        let fakeHome = fixtureRoot.appendingPathComponent("Home")
        let configDir = fixtureRoot.appendingPathComponent("Config")
        let store = ConfigStore(configDirectory: configDir, homeDirectory: fakeHome)

        let cleanableCache = fakeHome.appendingPathComponent("Library/Caches/com.example.junk/blob.bin")
        let runningCache = fakeHome.appendingPathComponent("Library/Caches/com.example.running/live.bin")
        let protectedCache = fakeHome.appendingPathComponent("Library/Caches/com.protected.app/keep.bin")
        let chromeCache = fakeHome.appendingPathComponent("Library/Caches/Google/Chrome/cache.bin")
        let dmgFile = fakeHome.appendingPathComponent("Downloads/installer.dmg")
        let trashFile = fakeHome.appendingPathComponent(".Trash/deleted.zip")
        for url in [cleanableCache, runningCache, protectedCache, chromeCache, dmgFile, trashFile] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0xAA, count: 4096).write(to: url)
        }
        try store.addCleanWhitelistPattern("$HOME/Library/Caches/com.protected.app/*")

        let preview = try await NativeCleanerEngine.shared.scan(
            homeDirectory: fakeHome,
            configStore: store,
            includeSandboxContainers: false,
            runningBundleIDsOverride: ["com.example.running"],
            runningAppNamesOverride: []
        )
        let allItems = preview.categories.flatMap(\.items)
        check(allItems.contains { $0.path.contains("com.example.junk") }, "Junk cache scanned")
        check(allItems.contains { $0.path.contains("Google/Chrome") }, "Browser cache scanned")
        check(!allItems.contains { $0.path.contains("com.protected.app") }, "Whitelisted item skipped")

        let runningItem = allItems.first { $0.path.contains("com.example.running") }
        check(runningItem?.isInUse == true && runningItem?.isSelectedByDefault == false, "Running app cache marked in-use and unchecked")

        let dmgItem = allItems.first { $0.path.contains("installer.dmg") }
        check(dmgItem?.safetyLevel == .review && dmgItem?.isSelectedByDefault == false, "Downloads DMG is review-only and unchecked")

        let trashItem = allItems.first { $0.path.contains("deleted.zip") }
        check(trashItem?.safetyLevel == .review && trashItem?.isSelectedByDefault == false, "Trash is review-only and unchecked")

        let defaultSelected = allItems.filter(\.isSelectedByDefault)
        check(defaultSelected.count == 2, "Only safe idle items selected by default (got \(defaultSelected.count))")

        let cleanResult = await NativeCleanerEngine.shared.clean(
            items: defaultSelected,
            moveToTrash: false,
            configStore: store,
            homeDirectory: fakeHome
        )
        check(cleanResult.removedCount == 2 && cleanResult.failedItems.isEmpty && !cleanResult.wasCancelled, "Cleaned 2 safe items")
        check(!fm.fileExists(atPath: cleanableCache.path), "Junk deleted")
        check(fm.fileExists(atPath: protectedCache.path), "Protected cache untouched")
        check(fm.fileExists(atPath: runningCache.path), "Running cache untouched")
        check(fm.fileExists(atPath: trashFile.path), "Trash untouched")
        print("PASS: 5. NativeCleanerEngine (parallel + in-use + review defaults + whitelist + clean)")
    }

    // 6. NativeUninstallerEngine (Apple system/Safari filtering + size cache + leftover fixture)
    do {
        let installed = NativeUninstallerEngine.shared.quickScanInstalledApps()
        check(!installed.contains { $0.bundleId.lowercased().hasPrefix("com.apple.") }, "Apple system apps filtered")
        check(!installed.contains { $0.name.lowercased() == "safari" }, "Safari symlink filtered")

        let fixtureRoot = fm.temporaryDirectory.appendingPathComponent("CleanUninstallFixture-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: fixtureRoot) }
        let fakeHome = fixtureRoot.appendingPathComponent("Home")
        let fakeSysLib = fixtureRoot.appendingPathComponent("SysLib")
        let fakeReceipts = fixtureRoot.appendingPathComponent("Receipts")
        let fakeAppPath = fixtureRoot.appendingPathComponent("TestSample.app")
        try fm.createDirectory(at: fakeAppPath.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data(repeating: 0x11, count: 4096).write(to: fakeAppPath.appendingPathComponent("Contents/PkgInfo"))

        let fakeApp = InstalledApp(
            name: "TestSample",
            bundleId: "com.example.TestSample",
            source: "App",
            uninstallName: "TestSample",
            path: fakeAppPath.path,
            size: "--"
        )
        let sizedFirst = await NativeUninstallerEngine.shared.populateSizes(for: [fakeApp])
        let sizedSecond = await NativeUninstallerEngine.shared.populateSizes(for: sizedFirst)
        check(sizedFirst[0].sizeBytes == 4096 && sizedSecond[0].sizeBytes == 4096, "Size computed and cached")

        let cacheMatch = fakeHome.appendingPathComponent("Library/Caches/com.example.TestSample/data.cache")
        let prefMatch = fakeHome.appendingPathComponent("Library/Preferences/com.example.TestSample.plist")
        try fm.createDirectory(at: cacheMatch.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: prefMatch.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x22, count: 1024).write(to: cacheMatch)
        try Data(repeating: 0x33, count: 512).write(to: prefMatch)

        let withoutPersonal = await NativeUninstallerEngine.shared.scanLeftovers(
            for: sizedFirst[0],
            includePersonalData: false,
            homeDirectory: fakeHome,
            systemLibraryDirectory: fakeSysLib,
            receiptsDirectory: fakeReceipts
        )
        check(withoutPersonal.items.contains { $0.kind == .appBundle }, "App bundle included")
        check(withoutPersonal.items.contains { $0.kind == .leftover }, "Leftover cache matched")
        check(!withoutPersonal.items.contains { $0.kind == .personalData }, "Personal data excluded")

        let withPersonal = await NativeUninstallerEngine.shared.scanLeftovers(
            for: sizedFirst[0],
            includePersonalData: true,
            homeDirectory: fakeHome,
            systemLibraryDirectory: fakeSysLib,
            receiptsDirectory: fakeReceipts
        )
        check(withPersonal.items.contains { $0.kind == .personalData }, "Personal data included")
        print("PASS: 6. NativeUninstallerEngine (\(installed.count) third-party apps + size cache + leftover scan)")
    }

    // 7. NativeSystemMetricsCollector (100% native libproc + cached IOHID reader)
    do {
        let collector = NativeSystemMetricsCollector()
        let snap1 = collector.collectSnapshot(includeProcesses: true)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let snap2 = collector.collectSnapshot(includeProcesses: true)
        check(snap1.memoryTotalBytes > 0 && snap1.diskTotalBytes > 0 && snap1.diskFreeBytes > 0, "Valid system snapshot")
        check(!snap2.topCPUProcesses.isEmpty && !snap2.topMemoryProcesses.isEmpty, "Native libproc process list populated")
        let tempStr = snap2.temperatureCelsius.map { String(format: "%.1f°C", $0) } ?? "N/A"
        print("PASS: 7. NativeSystemMetricsCollector (RAM: \(ByteFormatter.formatMemory(snap2.memoryTotalBytes)), Procs: \(snap2.topCPUProcesses.count), Temp: \(tempStr))")
    }

    sema.signal()
}

sema.wait()
print("ALL 7 VERIFICATION SUITES PASSED!")
