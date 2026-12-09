# Capsomnia 定制版迭代进度（PROGRESS）

> 用于多设备间通过 GitHub 接力同步开发状态。  
> 仓库：`Richany/Capsomnia`（Fork 自 `fuji-mak/Capsomnia`，MIT License）

## 分支策略
- `main`：保持与上游 `fuji-mak/Capsomnia` 100% 一致，由 GitHub Actions 每日自动 fast-forward 同步。
- `custom/menu-bar-only`（默认分支）：全部个人定制改动与自动构建/上游检查工作流所在分支。

## 自动化工作流
- `.github/workflows/custom-build.yml`：推送至 `custom/**` 时在 `macos-15` 自动运行 `swift test`、构建 `Capsomnia.app` 并上传 `Capsomnia-custom-macos.zip` 产物。
- `.github/workflows/sync-upstream.yml`：每日 UTC 02:00（北京时间 10:00）自动同步 `origin/main`；仅当 macOS App 核心路径（`Sources/ Tests/ Vendor/ Package.swift resources/ scripts/`）有上游更新时才自动创建/更新提醒 Issue。

## 变更记录

### 2026-12-09 — 修复每日上游同步工作流权限报错
- **问题**：上游 `fuji-mak/Capsomnia` 合并 Dependabot 提交 `0674930`（仅修改 `.github/workflows/*`），导致 `sync-upstream.yml` 用默认 `GITHUB_TOKEN` 推送 `origin/main` 时被 GitHub 拒绝（缺少 `workflows` 权限）并连续报错发邮件。
- **修复**：手动将 `origin/main` fast-forward 同步至 `0674930`，并加固 `.github/workflows/sync-upstream.yml`：当检测到上游修改了 `.github/workflows/*` 时先尝试 Fork Sync API，若无权限则优雅跳过推送 `main` 而不中断任务，确保 macOS App 核心路径的上游更新检测继续正常运行。

### 2026-12-04 — 修复远程桌面气泡弹窗 & 调整定时预设档位
- **修复 Bug（远程桌面凭空弹出灰底小气泡）**：
  - 根因：`CapsomniaApp.swift` 每 10 秒进行一次休眠状态校验时会无条件调用 `updateStatus`，重复给菜单栏 `NSStatusBarButton.toolTip` 赋值（`"防休眠已开启：任务将保持运行"`），在远程桌面/合盖虚拟屏/分辨率变化时容易触发 macOS `NSToolTipManager` 坐标错位，在桌面凭空弹出灰底小气泡。
  - 修复：彻底关闭菜单栏按钮的原生 `toolTip`（保留 `accessibilityLabel` 无障碍描述），并增加 `lastRenderedStatusButton` 渲染去重缓存，避免状态未变时每 10 秒重复操作状态栏按钮。
- **调整自动关闭定时预设**：
  - `AutoOffPreset.minuteOptions` 从 `[15, 30, 60, 120, 240, 480]` 改为 `[30, 60, 120, 360, 720]`（`30m / 1h / 2h / 6h / 12h`），菜单栏子菜单与设置主窗口预设芯片同步生效；同步更新单元测试。

### 2026-11-28 — 公开 Fork、脱敏加固与 GitHub Actions
- 完成代码脱敏检查与 `.gitignore` 加固，创建公开 Fork `Richany/Capsomnia`。
- 上线 `custom-build.yml` 与 `sync-upstream.yml`（过滤网站目录杂音）。

### 2026-11-20 — 纯菜单栏版核心定制
- 彻底移除 Caps Lock / 键盘钩子 / 辅助功能与输入监控权限依赖，改为纯软件开关状态驱动。
- 菜单栏常驻且首项直接切换开关；主窗口顶部新增「合盖防休眠」总开关卡片。
- 内置 14 款 `18×18` 紧凑实心菜单栏图标（关闭态 100% 实心单色，开启态右下角镂空绿色 LED 圆点，切换零抖动）。
- 禁用上游自动更新检查，保留全部核心能力（免密 `pmset` helper、自动定时休眠、Computer Use 模式、开盖自动锁屏、热点保活）。

## 本机更新安装提示
macOS 登录自启 LaunchAgent（`/Library/LaunchAgents/com.github.fuji-mak.capsomnia.plist`）固定拉起 `/Applications/Capsomnia.app`。每次本地重新构建后需同步覆盖两处：
```bash
ditto dist/Capsomnia.app ~/Applications/Capsomnia.app
sudo ditto ~/Applications/Capsomnia.app /Applications/Capsomnia.app
```
