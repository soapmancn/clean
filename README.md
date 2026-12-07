# Clean

纯原生 macOS SwiftUI 系统清理与状态监控工具，采用黑白极简毛玻璃（Liquid Glass）视觉风格，零第三方 CLI 依赖。

## 核心模块

- **深度清理**：原生安全扫描浏览器缓存、用户应用缓存、系统与应用日志、开发者构建缓存（Xcode DerivedData、Homebrew、npm、pnpm、Cargo、uv、Gradle、Docker 等）、应用容器缓存、废纸篓及外接磁盘残留，默认安全移至废纸篓，并支持本地白名单一键保护。
- **应用卸载**：极速原生检索 `/Applications`、`~/Applications` 与 Homebrew Cask 应用并异步计算体积；全面定位缓存、日志、偏好设置、沙盒容器、启动代理及安装收据残留，支持个人数据开关与 macOS 原生管理员权限删除。
- **系统状态与菜单栏 HUD**：原生 Darwin / IOKit 实时采样 CPU、内存、内置磁盘、上下行网速、电池与芯片温度，支持每 3 秒固定宽度菜单栏刷新，关闭窗口或 `⌘Q` 后自动后台常驻菜单栏。
- **黑白毛玻璃主题**：支持深色玻璃、浅色玻璃与跟随系统外观切换。

---

## 界面预览与功能说明

### 1. 深度清理（Smart Deep Clean）

- 顶部状态卡片显示可释放空间总量、分类数、项目数与当前进度，右侧提供 **外接磁盘...**、**扫描 Mac**、**立即清理** 以及默认开启的 **移至废纸篓（可恢复）** 安全选项。
- 扫描结果按分类（用户应用缓存、浏览器缓存、开发者与构建缓存、系统与应用日志等）折叠展示，标注安全级别与准确体积；每一行右侧点击盾牌图标即可一键加入清理白名单。
- 底部附带可折叠 **清理日志输出** 抽屉，支持一键复制与清空。

![深度清理界面](docs/screenshots/clean.jpg)

---

### 2. 应用卸载（App Uninstaller）

- 采用经典主从分栏布局：左侧支持按 **全部 / 常规应用 / Brew** 筛选、按名称或 Bundle ID 搜索，并支持按 **体积 / 名称** 排序；右侧实时展示应用本体、总占用体积及 **在访达中显示** 快捷入口。
- 提供 **包含个人数据** 与 **彻底删除** 独立开关，自动检索并分类列出 **应用本体** 与 **残留文件**（如 `~/Library/Caches`、`~/Library/HTTPStorages`、`LaunchAgents` 等）；若应用正在运行，会发出提示并在卸载前自动结束进程。

![应用卸载界面](docs/screenshots/uninstall.jpg)

---

### 3. 系统状态与实时监控（System Status）

- 顶部展示平均负载（Load Averages）、系统运行时间、逻辑核心数、采样间隔及 **暂停/继续监控** 开关。
- 核心环形仪表盘实时呈现 **处理器 CPU**（用户/系统占比）、**内存占用**、**启动磁盘** 与 **温度与电源**。
- 中部提供 **CPU 负载趋势**、**内存压力趋势** 与 **网络实时下载/上传** 波形曲线图，以及 **各核心实时负载** 网格。
- 底部 **高占用活跃进程** 列表支持按 **CPU / 内存** 一键切换排序，便于快速排查性能消耗来源。

![系统状态与实时监控界面](docs/screenshots/status.jpg)

---

### 4. 菜单栏实时状态与 HUD 悬浮窗（Menu Bar HUD）

- 顶部菜单栏支持常驻固定宽度文字监控：`C`（CPU）、`M`（内存）、`D`（磁盘）、`T`（芯片温度）、`↓` / `↑`（实时下行/上行网速），不占用过多宽度且无数字抖动。
- 点击菜单栏状态栏展开透明毛玻璃 **实时状态 HUD**：集成温度与负载状态条、5 项关键指标卡片、内置磁盘剩余空间、最高占用进程、系统运行时间，以及直达 **深度清理 / 应用卸载 / 系统状态** 的快捷按钮；支持底部一键 **打开** 主窗口或 **彻底退出** 后台常驻。

<img src="docs/screenshots/menubar-hud.jpg" alt="菜单栏实时状态与 HUD 悬浮窗" width="380" />

---

### 5. 设置与清理白名单（Settings & Whitelist）

- **常规设置**：支持切换 **深色玻璃 / 浅色玻璃 / 跟随系统** 主题、设置 **1 秒 / 2 秒 / 3 秒（默认）/ 5 秒** 刷新频率、控制关闭窗口或 `⌘Q` 退出后是否常驻菜单栏，以及自由勾选菜单栏显示项目；底部可直接 **打开白名单目录**。

![常规设置界面](docs/screenshots/settings-general.jpg)

- **清理白名单**：支持手动添加自定义路径或通配符规则（如 `$HOME/Library/Caches/com.example/*`），下方内置 20+ 常见开发、IDE、包管理、容器与浏览器缓存 **一键保护开关**，保护规则持久化保存在本地应用支持目录中。

![清理白名单界面](docs/screenshots/settings-whitelist.jpg)

---

## 运行环境

- macOS 14.0+（Apple Silicon）
- Swift / Apple Command Line Tools（用于从源码编译打包）

## 编译与安装

```bash
git clone https://github.com/soapmancn/clean.git
cd clean
./scripts/build-app.sh
```

打包完成后会生成 `build/Clean.app`，可安装到 `/Applications` 并启动：

```bash
killall Clean 2>/dev/null || true
rm -rf /Applications/Clean.app && cp -R build/Clean.app /Applications/
touch /Applications/Clean.app
killall Dock
open /Applications/Clean.app
```
