# Clean

纯原生 macOS SwiftUI 系统清理与状态监控工具，采用黑白极简毛玻璃（Liquid Glass）视觉风格，零第三方 CLI 依赖。

## 核心模块

- **深度清理**：原生安全扫描浏览器缓存、用户应用缓存、系统与应用日志、开发者构建缓存（Xcode DerivedData、Homebrew、npm、pnpm、Cargo、uv、Gradle、Docker 等）、应用容器缓存、废纸篓及外接磁盘残留，默认安全移至废纸篓，并支持本地白名单一键保护。
- **应用卸载**：极速原生检索 `/Applications`、`/Users/*/Applications` 与 Homebrew Cask 应用并异步计算体积；全面定位缓存、日志、偏好设置、沙盒容器、启动代理及安装收据残留，支持个人数据开关与 macOS 原生管理员权限删除。
- **系统状态与菜单栏 HUD**：原生 Darwin / IOKit 实时采样 CPU、内存、内置磁盘、上下行网速、电池与芯片温度，支持每 3 秒固定宽度菜单栏刷新，关闭窗口或 `⌘Q` 后自动后台常驻菜单栏。
- **黑白毛玻璃主题**：支持深色玻璃、浅色玻璃与跟随系统外观切换。

## 运行环境

- macOS 14.0+（Apple Silicon）
- Swift / Apple Command Line Tools（用于从源码编译打包）

## 编译与安装

```bash
./scripts/build-app.sh
```

打包完成后会生成 `build/Clean.app`，可安装到 `/Applications` 并启动：

```bash
killall Clean MoleUI 2>/dev/null || true
rm -rf /Applications/MoleUI.app /Applications/Clean.app && cp -R build/Clean.app /Applications/
touch /Applications/Clean.app
killall Dock
open /Applications/Clean.app
```
