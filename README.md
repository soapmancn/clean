# MoleUI

基于 Homebrew `mole` CLI（`mo`）开发的原生 macOS SwiftUI 桌面端图形界面与常驻菜单栏状态悬浮窗（HUD），采用黑白极简毛玻璃（Liquid Glass）视觉风格。

## 核心功能

- **深度清理**：调用 `mo clean --dry-run` 预览用户、浏览器与开发者缓存，支持一键加入 `~/.config/mole/whitelist` 白名单、外接磁盘扫描及管理员终端清理入口。
- **应用卸载**：基于 `mo uninstall --list` 与 `--dry-run` 检索应用本体及残留文件（支持 `--with-data` 与 `--permanent`），默认安全移至废纸篓。
- **系统优化**：集成 Mole 全部 19 项维护任务，并与 `~/.config/mole/whitelist_optimize` 双向同步开关状态。
- **空间分析**：基于 `mo analyze --json` 与矩形树图（Squarified Treemap）实现交互式磁盘空间可视化与逐层下钻。
- **系统状态与菜单栏 HUD**：原生 Darwin / IOKit 实时采样 CPU、内存、内置磁盘、上下行网速、电池与芯片温度，支持每 3 秒固定宽度菜单栏刷新，关闭窗口或 `⌘Q` 后自动后台常驻菜单栏。
- **进阶工具与清理记录**：支持项目构建产物清理（`purge`）、安装包清理（`installer`）、Apple Silicon 应用架构瘦身（`slim`）以及 `mo history --json` 审计记录查看。
- **黑白毛玻璃主题**：支持浅色玻璃、深色玻璃与跟随系统外观切换。

## 运行环境

- macOS 14.0+（Apple Silicon）
- 已通过 Homebrew 安装 Mole CLI：
  ```bash
  brew install mole
  ```
- Swift / Apple Command Line Tools（用于从源码编译打包）

## 编译与安装

```bash
./scripts/build-app.sh
```

打包完成后会生成 `build/MoleUI.app`，可安装到 `/Applications` 并刷新 Dock 图标缓存：

```bash
killall MoleUI 2>/dev/null || true
rm -rf /Applications/MoleUI.app && cp -R build/MoleUI.app /Applications/
touch /Applications/MoleUI.app
killall Dock
open /Applications/MoleUI.app
```
