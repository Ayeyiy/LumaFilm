# 用 iloader 把 LumaFilm 装到 iPhone（无需 Mac）

这份指南说明怎么把 LumaFilm 装到自己的 iPhone 上：**GitHub Actions 的 macOS 运行器云端编出未签名的 `LumaFilm.ipa`，Windows 上用 [iloader](https://github.com/nab138/iloader) 登录自己的 Apple ID 签名并经 USB 安装**（免费 Apple ID 签名 7 天有效，到期重签覆盖安装即可）。

> **为什么不是 Impactor / plumesign？** 早先版本照搬 S2Arm 的分发链路，用 S2Arm 随包的 Impactor / plumesign 签名。2026-12-25 Apple 修改了 Apple ID 登录接口（GrandSlam），旧工具登录一直报 `-20970 Your account information was entered incorrectly`（密码根本没被检查），换密码也没用。iloader v2.4.8（2026-12-26）已修复该问题，现在统一用 iloader。`dist/sideload-impactor/` 仅作历史保留，不再使用。

## 准备

- iPhone，**iOS 17 或更高**，解锁并信任电脑（手机上点「信任」）。
- **开发者模式**（iOS 16+）：设置 → 隐私与安全性 → 开发者模式。装完第一次若提示开启，打开并重启即可。
- Windows 需要 Apple 移动设备驱动（Microsoft Store 搜「Apple 设备」或装 iTunes；本机已有 Apple Mobile Device Service）。
- iloader：本仓库 `dist/sideload-iloader/iloader-windows-x64.exe`（v2.4.8，官方 Release 原文件未修改；同目录 `iloader-windows-x64.exe.sig` 为发布校验文件）。也可从 [nab138/iloader](https://github.com/nab138/iloader) 的 Releases 下载最新版。

## 第 1 步：拿到 LumaFilm.ipa

任选其一：

1. **直接下载**：GitHub Releases 页面最新 tag（当前 [`v1.0.23`](https://github.com/Ayeyiy/LumaFilm/releases/tag/v1.0.23)）里的 `LumaFilm.ipa`，或仓库里的 `dist/LumaFilm.ipa`。
2. **自己出包**：把仓库 push 到你的 GitHub（`main` 上的提交会自动跑 `iOS IPA` 工作流，在 Actions 运行页底部 Artifacts 下载 `LumaFilm-ipa.zip` 解压得到 `LumaFilm.ipa`）；打 `v*` tag 推送后 IPA 会自动挂到 Release：

   ```bash
   git tag v1.0.24
   git push origin v1.0.24
   ```

3. **本机构建（仅限有 Mac 的人）**：见 README「方式 B」。

## 第 2 步：用 iloader 签名并安装

1. 数据线连接 iPhone，解锁并点「信任」。
2. 双击 `dist/sideload-iloader/iloader-windows-x64.exe`（中文界面）。
3. 登录你的 **Apple ID**（邮箱 + 密码 + 双重认证 6 位验证码）。
   - 若提示 `-29004`（anisette 身份被拒）：直接再点一次登录。
   - 若卡在 `developerservices2.apple.com`：换网络或稍后重试。
4. 选「导入 IPA / Import IPA」→ 选择 `LumaFilm.ipa` → 等它完成重签、登记设备、安装。

## 第 3 步：首次打开

1. 若提示「不受信任的开发者」：iPhone **设置 → 通用 → VPN 与设备管理 → Apple Development: <你的 Apple ID> → 信任**，再打开。
2. 若提示需要开发者模式：**设置 → 隐私与安全性 → 开发者模式**，打开并重启。
3. 首次进相机页请求**相机**权限 → 允许；首次保存照片请求相册**完全访问** → 允许（选「受限访问」也能保存成片）。

## 7 天到期后怎么续

免费账号的签名 7 天后失效，App 打不开。手机连电脑，重走第 2 步**覆盖安装**即可续期。**不要先卸载**：相册里的成片 / DNG 不受影响，但 App 内导入的 LUT、配方、设置会随卸载丢失，覆盖安装则保留。

## 常见问题

| 现象 | 处理 |
|---|---|
| `-20970 Your account information was entered incorrectly` | 旧 Impactor / plumesign 的已知问题（Apple 2026-12-25 登录接口变更），换 iloader v2.4.8 |
| `-29004`（anisette / 身份被拒） | 再点一次登录 |
| 卡在 `developerservices2.apple.com` | 换网络 / 稍后重试 |
| 已装过旧版 LumaFilm | 直接覆盖安装，数据保留；设置 → 关于 可确认版本号（当前应为 `1.0.23 (34)`） |
| 安装后打不开 / 闪退 | 先确认已「信任」开发者证书并打开开发者模式；仍旧则用 iloader 重装一次 |
| 免费账号限制 | 同时最多 3 个自签 App；签名 7 天；每周可新建的 App ID 有限 |

## 与 Mac + Xcode 对比

| | iloader 方式（本文件） | Mac + Xcode |
|---|---|---|
| 需要 Mac | 不需要（云端 macOS 出包） | 需要 |
| 需要 Xcode | 不需要 | 需要，要登录 Apple ID、选 Team |
| 首次耗时 | 下载 IPA + 1 分钟签名安装 | 装 Xcode（数 GB）+ 编译 + 运行 |
| 签名有效期 | 7 天，重跑一次覆盖安装续签 | 7 天，回 Mac 点一次 Run |
| 调试日志 | 云端构建日志 + 手机崩溃日志 | Xcode 控制台 |

## 许可与来源

- `dist/sideload-iloader/iloader-windows-x64.exe` 来自 [nab138/iloader](https://github.com/nab138/iloader) 官方 Release **v2.4.8**，未修改；`iloader-windows-x64.exe.sig` 为该发布的校验文件。
- `dist/sideload-impactor/`（Impactor / plumesign）取自 S2Arm 发布页 `impactor-v2.7.3-s2a11`，**已不再使用**，仅作历史保留；许可见该目录 `SOURCE.txt` 与 `LICENSE-*.txt`。
