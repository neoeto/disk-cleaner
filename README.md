# DiskLens

面向通用 macOS 用户的原生磁盘空间分析与安全清理应用，向下兼容 **macOS 11.0 (Big Sur)** 及以上版本，支持 **Apple Silicon (arm64) + Intel (x86_64)** Universal Binary 与官网直发分发模式。

## 核心功能

- **磁盘概览**：实时展示本机与外接宗卷已用/可用空间及系统可清除空间（Purgeable），提供完全磁盘访问权限（FDA）一键引导。
- **空间分析（旭日图 ↔ 矩形树图）**：基于 Darwin `getattrlistbulk` 的高速并发扫描引擎，自动过滤 APFS Firmlink 重复挂载、去重硬链接、跳过 iCloud 云端占位文件；支持零重扫切换旭日图与矩形树图、`NSOutlineView` 虚拟化树表双向联动与空格 Quick Look 预览。
- **智能清理**：内置浏览器/应用缓存、系统日志、邮件与通讯软件纯缓存、废纸篓与过期安装包规则，默认折叠进阶开发缓存，支持「一键勾选全部安全项」。
- **大文件与旧文件**：快速定位 `>100MB` / `>500MB` / `>1GB`、超 6 个月未访问及视频/安装包/压缩包大户。
- **重复文件查重**：采用「按体积与 inode 去重 → 首尾 4 KB 校验 → 全量流式 SHA-256」三段式比对，支持一键「智能保留一份」。
- **应用卸载与孤儿残留**：统计应用本体及 10 类关联数据真实占盘，支持完整卸载或仅清理缓存，并识别已删除软件遗留的孤儿目录。
- **安全护栏与菜单栏监控**：默认通过 `FileManager.trashItem` 移至废纸篓，记录 JSONL 审计日志；提供兼容 macOS 11+ 的 `NSStatusItem` 顶部菜单栏剩余空间监控与低空间阈值提醒。

## 本地构建与测试

```bash
# 运行全部单元测试（DiskCoreTests + CleanerKitTests）
swift test

# 在 Xcode 中打开工程
open Package.swift
```

## 打包与官网直发

```bash
# 生成应用图标（Config/AppIcon.icns）
swift scripts/generate-icon.swift

# 构建本地架构 .app
./scripts/bundle-app.sh

# 构建 Universal Binary (arm64 + x86_64) 并生成 DMG（本地 ad-hoc 签名）
./scripts/release-dmg.sh

# 官网正式签名 + Apple 公证 + 装订 DMG
DEVELOPER_ID_APP="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="AC_NOTARY_PROFILE" \
./scripts/release-dmg.sh
```

## GitHub Actions 自动发布（无 Apple 开发者账号的固定自签名方案）

已配置 [.github/workflows/release.yml](.github/workflows/release.yml)。在没有付费 Apple 开发者账号的情况下，可以通过**一次性生成并持久化保存一张自签名代码签名证书（`.p12`）**，让后续所有 Release 版本始终使用同一证书签名、保持稳定的 `Designated Requirement`（避免每次发版签名变化导致「完全磁盘访问权限」或系统授权失效）：

1. 在本地终端生成一次 10 年期自签名证书（输出位于已加入 `.gitignore` 的 `.local-signing/`）：
   ```bash
   ./scripts/create-self-signed-cert.sh
   ```
2. 按脚本提示，在 GitHub 仓库 `Settings -> Secrets and variables -> Actions` 中新增 3 个 Secrets：
   - `MACOS_SIGN_IDENTITY`
   - `MACOS_SIGN_P12_PASSWORD`
   - `MACOS_SIGN_P12_BASE64`
3. 推送任意 `v*` 标签（例如 `git tag v0.1.0 && git push origin v0.1.0`）或在 Actions 页面手动触发 `Release macOS App`，即可自动运行测试、编译 Universal Binary 并发布 `.dmg`、`.zip` 与 `SHA256SUMS.txt` 到 GitHub Release。

> **Gatekeeper 提示**：自签名证书无法通过 Apple 公证服务，用户首次下载打开时仍需在「访达 → 应用程序」中按住 `Control` 点击 `DiskLens.app` 选择「打开」（或执行 `xattr -dr com.apple.quarantine /Applications/DiskLens.app`）；放行一次后，后续使用同一证书签发的升级版本不会重复变化签名指纹。

