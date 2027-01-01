import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans
    case en

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: return L10n.t("跟随系统")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

public enum L10n {
    public static let defaultsKey = "clean_ui_language"

    private static let lock = NSLock()
    private static var _overrideLanguage: AppLanguage?

    public static var currentLanguage: AppLanguage {
        get {
            lock.lock()
            defer { lock.unlock() }
            if let override = _overrideLanguage {
                return override
            }
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let lang = AppLanguage(rawValue: raw) {
                _overrideLanguage = lang
                return lang
            }
            _overrideLanguage = .system
            return .system
        }
        set {
            lock.lock()
            _overrideLanguage = newValue
            lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    public static var isEnglish: Bool {
        switch currentLanguage {
        case .en:
            return true
        case .zhHans:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
            return !preferred.hasPrefix("zh")
        }
    }

    public static func t(_ zh: String) -> String {
        guard isEnglish else { return zh }
        return enTable[zh] ?? zh
    }

    public static func f(_ zhFormat: String, _ args: String...) -> String {
        var result = t(zhFormat)
        for arg in args {
            if let range = result.range(of: "%@") {
                result.replaceSubrange(range, with: arg)
            }
        }
        return result
    }

    private static let enTable: [String: String] = [
        // Navigation & Sections
        "核心功能": "Core",
        "深度清理": "Deep Clean",
        "应用卸载": "Uninstall",
        "系统状态": "Status",
        "深度清理缓存与残留垃圾": "Deep clean caches and residual junk",
        "彻底卸载应用与相关残留": "Remove apps and all related leftovers",
        "实时硬件与系统遥测监控": "Live hardware & system telemetry",
        "macOS 原生引擎": "Native macOS Engine",
        "设置与白名单": "Settings & Whitelist",
        "设置与白名单...": "Settings & Whitelist...",

        // Themes & Languages
        "深色玻璃": "Dark Glass",
        "浅色玻璃": "Light Glass",
        "跟随系统": "System",

        // Safety & Kinds
        "安全": "Safe",
        "建议核对": "Review",
        "开发缓存": "Dev Cache",
        "应用本体": "App Bundle",
        "残留文件": "Leftover",
        "系统文件": "System",
        "需核对": "Review",
        "个人数据": "User Data",
        "运行中": "Running",

        // Time / Uptime
        "%@天 %@小时 %@分": "%@d %@h %@m",
        "%@小时 %@分": "%@h %@m",
        "%@分": "%@m",

        // Clean categories & engine logs
        "浏览器缓存": "Browser Caches",
        "开发者与构建缓存": "Developer & Build Caches",
        "用户应用缓存": "User App Caches",
        "系统与应用日志": "System & App Logs",
        "应用容器缓存与旧状态": "Container Caches & Saved States",
        "下载目录安装包": "Download Installers",
        "废纸篓": "Trash",
        "外接磁盘废纸篓": "External Volume Trash",
        "外接磁盘索引与残留文件": "External Volume Metadata & Clutter",
        "Safari 网页缓存": "Safari Web Cache",
        "Safari WebKit 缓存": "Safari WebKit Cache",
        "Google Chrome 缓存": "Google Chrome Cache",
        "Microsoft Edge 缓存": "Microsoft Edge Cache",
        "Arc 浏览器缓存": "Arc Browser Cache",
        "Brave 浏览器缓存": "Brave Browser Cache",
        "Firefox 浏览器缓存": "Firefox Browser Cache",
        "Vivaldi 浏览器缓存": "Vivaldi Browser Cache",
        "Opera 浏览器缓存": "Opera Browser Cache",
        "Xcode CoreSimulator 缓存": "Xcode CoreSimulator Cache",
        "Homebrew 下载包缓存": "Homebrew Download Cache",
        "npm 依赖缓存": "npm Package Cache",
        "pnpm 包存储缓存": "pnpm Store Cache",
        "Yarn 包缓存": "Yarn Cache",
        "pip Python 缓存": "pip Python Cache",
        "uv Python 缓存": "uv Python Cache",
        "Cargo 注册表缓存": "Cargo Registry Cache",
        "Gradle 构建缓存": "Gradle Build Cache",
        "CocoaPods 依赖缓存": "CocoaPods Cache",
        "Swift Package Manager 缓存": "SwiftPM Cache",
        "Playwright 浏览器缓存": "Playwright Browser Cache",
        "Docker BuildX 构建缓存": "Docker BuildX Cache",
        "模拟器缓存": "Simulator Cache",
        "安装包缓存": "Package Cache",
        "自动化测试": "Automation",
        "沙盒容器缓存": "Sandbox Container Cache",
        "旧窗口保存状态": "Saved Window State",
        "旧安装包（.dmg/.pkg）": "Installer (.dmg/.pkg)",
        "将永久清空": "Permanently emptied",
        "应用运行中，默认不勾选": "App running — unchecked by default",
        "清空外接卷废纸篓": "Empty external volume trash",
        "Apple 元数据残留": "Apple metadata clutter",
        "受系统安全规则保护，已阻止删除": "Blocked by system safety rules",
        "管理员权限验证已取消或失败": "Administrator authentication cancelled or failed",
        "正在扫描浏览器缓存...": "Scanning browser caches...",
        "正在扫描开发者与构建缓存...": "Scanning developer & build caches...",
        "正在扫描用户应用缓存...": "Scanning user app caches...",
        "正在扫描日志与崩溃报告...": "Scanning logs & crash reports...",
        "正在扫描容器缓存与旧窗口状态...": "Scanning container caches & saved states...",
        "正在扫描下载目录安装包...": "Scanning installers in Downloads...",
        "正在扫描废纸篓...": "Scanning Trash...",
        "正在扫描外接磁盘 %@...": "Scanning external volume %@...",
        "扫描完成：共 %@ 个分类，%@ 项，可释放 %@": "Scan complete: %@ categories, %@ items, %@ reclaimable",
        "外接磁盘扫描完成：%@ 项，可释放 %@": "External scan complete: %@ items, %@ reclaimable",
        "清理结束：废纸篓 %@ 项，直接删除 %@ 项，跳过 %@ 项，失败 %@ 项，释放约 %@": "Done: %@ trashed, %@ deleted, %@ skipped, %@ failed, ~%@ freed",
        "应用正在运行，执行卸载时将先自动结束该应用进程。": "This app is currently running and will be closed before removal.",
        "检测到系统级支持文件或守护进程，删除时可能会弹出 macOS 管理员授权窗口。": "System-level files detected; macOS may prompt for administrator authorization.",
        "卸载完成：废纸篓 %@ 项，直接删除 %@ 项，跳过 %@ 项，失败 %@ 项，释放约 %@": "Uninstall complete: %@ trashed, %@ deleted, %@ skipped, %@ failed, ~%@ freed",

        // CleanView
        "智能深度清理": "Smart Deep Clean",
        "准备就绪，可扫描系统缓存、日志与无主残留文件。": "Ready to scan caches, logs, and residual files.",
        "正在扫描用户与开发者缓存...": "Scanning user & developer caches...",
        "正在扫描外接存储卷...": "Scanning external volume...",
        "你的 Mac 非常干净，暂无需要清理的垃圾！": "Your Mac is spotless — nothing to clean!",
        "在 %@ 个分类中共发现 %@ 可释放空间。": "Found %@ reclaimable across %@ categories.",
        "已选择 %@ 项（%@）": "%@ items selected (%@)",
        "正在将选中缓存与残留移至废纸篓...": "Moving selected items to Trash...",
        "正在直接删除选中缓存与残留...": "Permanently deleting selected items...",
        "已取消扫描。": "Scan cancelled.",
        "已取消清理。": "Cleanup cancelled.",
        "已取消当前操作。": "Operation cancelled.",
        "未能清理任何项目": "No items could be cleaned.",
        "清理完成": "Cleanup complete",
        "已清理 %@ 项，释放约 %@": "Cleaned %@ items, freed ~%@",
        "已清理 %@ 项（%@ 项未移除），释放约 %@": "Cleaned %@ items (%@ failed), freed ~%@",
        "已将「%@」加入 Clean 保护白名单": "Added \"%@\" to Clean whitelist",
        "更新白名单失败：%@": "Failed to update whitelist: %@",
        "所有项目均已在白名单保护中。": "All items are protected by the whitelist.",
        "确认清理 Mac 缓存与残留垃圾？": "Clean selected caches & residual files?",
        "移至废纸篓": "Move to Trash",
        "立即永久删除": "Delete Permanently",
        "取消": "Cancel",
        "Clean 将%@共 %@ 项，预计释放约 %@。白名单保护路径不会被删除。": "Clean will %@ %@ items (~%@). Whitelisted paths are skipped.",
        "注意：包含废纸篓中的文件，这些项目将被永久清空且无法恢复！": "Warning: selected Trash items will be permanently emptied and cannot be recovered!",
        "移至废纸篓（可恢复）": "Move to Trash (recoverable)",
        "直接删除": "permanently delete",
        "外接磁盘...": "External...",
        "扫描 Mac": "Scan Mac",
        "扫描中...": "Scanning...",
        "立即清理": "Clean Now",
        "清理日志输出": "Cleanup Log",
        "%@ 个分类": "%@ categories",
        "%@ 项": "%@ items",
        "正在分析应用缓存、浏览器残留与构建产物...": "Analyzing app caches, browsers, and build artifacts...",
        "正在安全清理选中项目...": "Cleaning selected items safely...",
        "Clean 会先完成完整预览扫描再展示结果，确保删除前每一项路径都清晰可核对。": "Clean previews every path before removing anything so you stay in full control.",
        "未检测到可清理垃圾": "No cleanable junk found",
        "已扫描路径均已保持整洁或处于白名单保护中。": "All scanned paths are clean or protected by your whitelist.",
        "Mac 深度清理完成": "Deep Clean Complete",
        "用户缓存与临时文件已清理完成。": "User caches and temporary files have been cleaned.",
        "重新扫描": "Rescan",
        "清理过程遇到问题": "Cleanup encountered an issue",
        "先预览、再清理": "Preview First",
        "原生安全扫描会先检测缓存、日志与浏览器残留并生成可核对清单，默认移至废纸篓，确认后再清理。": "Native scanning inspects caches, logs, and leftovers first, moving items to Trash by default.",
        "开发者缓存识别": "Developer Caches",
        "智能识别 Xcode DerivedData、Homebrew、npm、pnpm、Cargo、uv 及 Docker 构建缓存。": "Detects Xcode DerivedData, Homebrew, npm, pnpm, Cargo, uv, and Docker caches.",
        "原生白名单保护": "Native Whitelist",
        "任意项目均可一键加入保护白名单，保存在本地应用支持目录中，后续扫描自动跳过。": "Protect any item with one click; rules are stored locally and skipped on future scans.",
        "加入 Clean 保护白名单": "Add to Clean whitelist",
        "扫描此卷": "Scan Volume",
        "累计已释放 %@": "Total freed %@",
        "上次清理 %@": "Last cleaned %@",
        "全选 / 取消全选": "Toggle all",
        "勾选或取消勾选此项": "Toggle item selection",
        "勾选或取消勾选此分类": "Toggle category selection",

        // UninstallView
        "全部": "All",
        "常规应用": "Apps",
        "按体积": "By Size",
        "按名称": "By Name",
        "已安装应用": "Installed Apps",
        "搜索应用名称或 Bundle ID...": "Search app name or Bundle ID...",
        "正在扫描已安装应用...": "Scanning installed apps...",
        "本地应用": "Local App",
        "在访达中显示": "Show in Finder",
        "包含个人数据": "Include User Data",
        "同时检索偏好设置、Application Support 与沙盒容器数据": "Also scan Preferences, Application Support & Containers",
        "彻底删除": "Permanent Delete",
        "跳过废纸篓直接从磁盘移除": "Skip Trash and delete permanently",
        "卸载应用": "Uninstall App",
        "卸载中...": "Uninstalling...",
        "卸载日志": "Uninstall Log",
        "已检测到的应用本体与关联残留": "Detected App Bundle & Leftovers",
        "未检测到额外关联残留。": "No additional leftovers detected.",
        "正在原生检索缓存、偏好设置、沙盒容器与 LaunchAgents...": "Scanning caches, preferences, containers & LaunchAgents...",
        "选择要卸载的应用": "Select an app to uninstall",
        "Clean 会原生扫描 macOS 系统目录，自动定位缓存、配置、容器和后台启动项残留。": "Clean scans macOS directories natively to locate caches, prefs, containers, and launch agents.",
        "确认卸载「%@」？": "Uninstall \"%@\"?",
        "彻底删除（不经过废纸篓）": "Delete Permanently (skip Trash)",
        "将应用与残留移至废纸篓": "Move App & Leftovers to Trash",
        "此操作将跳过废纸篓并直接永久删除应用本体与残留文件。": "This skips Trash and permanently deletes selected files.",
        "应用本体及相关缓存残留将被移至 macOS 废纸篓，随时可恢复。": "Selected items will be moved to Trash and can be restored.",
        "已卸载 %@，释放约 %@": "Uninstalled %@, freed ~%@",
        "已取消卸载 %@": "Cancelled uninstall of %@",
        "部分项目未能删除（%@ 项），请查看日志": "Some items could not be removed (%@ failed). Check the log.",
        "刷新应用列表": "Refresh app list",

        // StatusView
        "系统健康与实时监控": "System Health & Monitor",
        "平均负载 %.2f · %.2f · %.2f  |  已运行 %@  |  %d 个逻辑核心  |  每 %d 秒刷新": "Load %.2f · %.2f · %.2f  |  Uptime %@  |  %d cores  |  Every %ds",
        "继续监控": "Resume",
        "暂停监控": "Pause",
        "处理器 CPU": "CPU",
        "用户 %.0f%% · 系统 %.0f%%": "User %.0f%% · Sys %.0f%%",
        "内存占用": "Memory",
        "启动磁盘": "Startup Disk",
        "可用 %@": "%@ free",
        "电池与温度": "Battery & Temp",
        "温度与电源": "Temp & Power",
        "充电中": "Charging",
        "电池供电": "On Battery",
        "交流电源 · %@": "AC Power · %@",
        "CPU 负载趋势": "CPU Trend",
        "每 %@ 秒采样": "Every %@s",
        "内存压力趋势": "Memory Trend",
        "联动内存 %@": "Wired %@",
        "网络实时下载": "Network Down",
        "上传 ↑ %@": "Up ↑ %@",
        "各核心实时负载": "Per-Core Load",
        "共 %@ 个逻辑核心": "%@ logical cores",
        "核心 %@": "Core %@",
        "高占用活跃进程": "Top Active Processes",
        "按 CPU": "By CPU",
        "按内存": "By Memory",
        "温度正常": "Normal",
        "微温": "Warm",
        "偏热": "Hot",
        "过热降频": "Critical",
        "正常": "Normal",

        // MenuBarHUDView
        "实时状态": "Live Status",
        "系统负载": "System Load",
        "轻载": "Light",
        "中等": "Moderate",
        "较高": "High",
        "满载": "Heavy",
        "CPU": "CPU",
        "内存": "Memory",
        "磁盘": "Disk",
        "下行": "Down",
        "上行": "Up",
        "内置磁盘剩余": "Disk Free",
        "最高占用进程": "Top Process",
        "电池与运行时间": "Battery & Uptime",
        "系统运行时间": "Uptime",
        "打开": "Open",
        "彻底退出": "Quit",
        "系统磁盘": "System Disk",

        // SettingsView
        "Clean 设置与白名单": "Clean Settings",
        "完成": "Done",
        "常规设置": "General",
        "清理白名单": "Whitelist",
        "清理记录": "History",
        "外观、菜单栏与常驻行为": "Appearance, Menu Bar & Startup",
        "界面主题": "Theme",
        "界面语言": "Language",
        "监控刷新频率": "Refresh Interval",
        "1 秒": "1 sec",
        "2 秒": "2 sec",
        "3 秒（默认）": "3 sec (Default)",
        "5 秒": "5 sec",
        "开机自动启动": "Launch at Login",
        "关闭窗口或 ⌘Q 退出后继续常驻菜单栏": "Keep running in menu bar on close or ⌘Q",
        "在顶部菜单栏显示实时监控数据": "Show live stats in menu bar",
        "菜单栏显示项目": "Menu Bar Items",
        "内置磁盘": "Disk",
        "上下行网速": "Network",
        "温度": "Temp",
        "隐私与高级扫描": "Privacy & Advanced Scan",
        "扫描其他应用沙盒容器缓存": "Scan sandbox container caches",
        "开启后可能触发 macOS 访问权限提示；建议先授予「完全磁盘访问权限」。": "Enabling this may trigger macOS permission prompts unless Full Disk Access is granted.",
        "完全磁盘访问权限：": "Full Disk Access:",
        "已授权": "Granted",
        "未授权": "Not Granted",
        "打开系统设置": "Open Settings",
        "原生引擎与版本": "Engine & Updates",
        "macOS 原生模式 · 无需第三方 CLI · 当前版本 v%@": "Native macOS mode · Zero CLI deps · v%@",
        "打开白名单目录": "Open Data Folder",
        "检查更新": "Check Updates",
        "检查中...": "Checking...",
        "已是最新版本（v%@）": "Up to date (v%@)",
        "发现新版本 v%@": "Update available: v%@",
        "前往下载": "Download",
        "检查更新失败：%@": "Update check failed: %@",
        "受保护路径（Clean 白名单）": "Protected Paths (Whitelist)",
        "添加路径或通配符（例如 $HOME/Library/Caches/com.example/*）": "Add path or glob (e.g. $HOME/Library/Caches/com.example/*)",
        "添加": "Add",
        "当前使用 Clean 内置默认保护规则；添加任意自定义规则后将生成专属白名单文件。": "Using built-in safety rules. Add custom rules to persist your whitelist.",
        "一键保护常见开发与浏览器缓存": "Quick-Protect Common Caches",
        "累计释放空间": "Total Reclaimed",
        "共 %@ 条记录": "%@ records",
        "清空记录": "Clear History",
        "暂无清理或卸载记录。": "No cleanup or uninstall history yet.",
        "移除规则": "Remove pattern",

        // Console Drawer
        "复制": "Copy",
        "清空": "Clear",
        "暂无输出内容。": "No output yet.",
        "（%@ 行）": "(%@ lines)",

        // Whitelist presets
        "系统": "System",
        "包管理": "Packages",
        "编译器": "Compiler",
        "浏览器": "Browser",
        "容器": "Container",
        "AI/模型": "AI / Models",
        "Apple 邮件缓存": "Apple Mail Cache",
        "Xcode DerivedData 编译缓存": "Xcode DerivedData",
        "Xcode 内部缓存": "Xcode Cache",
        "JetBrains 系列 IDE 缓存": "JetBrains IDE Cache",
        "VS Code 运行时缓存": "VS Code Cache",
        "Cursor 编辑器缓存": "Cursor Cache",
        "npm 依赖包缓存": "npm Cache",
        "pnpm 包存储": "pnpm Store",
        "pip Python 包缓存": "pip Cache",
        "uv Python 包缓存": "uv Cache",
        "Rust Cargo 注册表缓存": "Cargo Registry Cache",
        "Safari 浏览器缓存": "Safari Cache",
        "Chrome 浏览器缓存": "Chrome Cache",
        "LM Studio 应用缓存": "LM Studio Cache",
        "Playwright 浏览器二进制缓存": "Playwright Browsers"
    ]
}
