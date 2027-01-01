# 安装指南：用 iloader 自签安装 LumaFilm（无需 Mac）

本指南介绍如何在没有 Mac 的情况下把 LumaFilm 安装到 iPhone：**GitHub Actions 在 macOS 运行器上编译出未签名的 `LumaFilm.ipa`，在 Windows 上通过 [iloader](https://github.com/nab138/iloader) 登录自己的 Apple ID 签名并经 USB 安装**。免费 Apple ID 签名有效期 7 天，到期覆盖安装即可续签。

> **关于旧版签名工具**：2026-12-25 Apple 调整了 Apple ID 登录接口（GrandSlam），旧版 Impactor / plumesign 登录时会持续报 `-20970 Your account information was entered incorrectly`；iloader v2.4.8（2026-12-26）适配了新接口。**2027-01-01 起 `-20970` 再次出现**（Apple 拒收 isideload 旧版伪造的全零序列号 `X-Apple-I-SRL-NO=C02000000000`），isideload 1.0.4 改为 `C02000010000` 修复，iloader **v2.4.9**（2027-01-01）已含此修复。现统一使用 iloader v2.4.9；`dist/sideload-impactor/` 仅作历史保留。

## 准备

- iPhone，**iOS 17 或更高**，解锁并信任电脑（手机上点「信任」）。
- **开发者模式**（iOS 16+）：设置 → 隐私与安全性 → 开发者模式。装完第一次若提示开启，打开并重启即可。
- Windows 需要 Apple 移动设备驱动（Microsoft Store 搜索「Apple 设备」，或安装 iTunes）。
- iloader：本仓库 `dist/sideload-iloader/iloader-windows-x64.exe`（v2.4.9，官方 Release 原文件未修改；同目录 `iloader-windows-x64.exe.sig` 为发布校验文件）。也可从 [nab138/iloader](https://github.com/nab138/iloader) 的 Releases 下载最新版。

## 第 1 步：拿到 LumaFilm.ipa

任选其一：

1. **直接下载**：前往 [Releases](https://github.com/Ayeyiy/LumaFilm/releases/latest) 下载最新 tag（当前 [`v1.0.46`](https://github.com/Ayeyiy/LumaFilm/releases/tag/v1.0.46)，build 57）中的 `LumaFilm.ipa`，或使用仓库内 `dist/LumaFilm.ipa`。
2. **自己出包**：把仓库 push 到你的 GitHub（`main` 上的提交会自动跑 `iOS IPA` 工作流，在 Actions 运行页底部 Artifacts 下载 `LumaFilm-ipa.zip` 解压得到 `LumaFilm.ipa`）；打 `v*` tag 推送后 IPA 会自动挂到 Release：

   ```bash
   git tag v1.0.47
   git push origin v1.0.47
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
| `-20970 Your account information was entered incorrectly` | ① 2026-12-25 起旧 Impactor / plumesign 失效；② **2027-01-01 起 iloader ≤ v2.4.8 也会报**（Apple 拒收旧版全零序列号）。不是密码错，重试无用：换 **iloader v2.4.9 及以上**（isideload 1.0.4，改 `X-Apple-I-SRL-NO = C02000010000`）。仓库内 `dist/sideload-iloader/` 已是 v2.4.9 |
| `-29004`（anisette / 身份被拒） | 再点一次登录 |
| 卡在 `developerservices2.apple.com` | 换网络 / 稍后重试 |
| 已装过旧版 LumaFilm | 直接覆盖安装，数据保留；设置 → 关于 可确认版本号（当前应为 `1.0.46 (57)`） |
| 安装后打不开 / 闪退 | 先确认已「信任」开发者证书并打开开发者模式；仍旧则用 iloader 重装一次 |
| 设置 → 相机 → 相机控制 → 启动相机 里没有 LumaFilm | 需要 **v1.0.33 及以上**（v1.0.32 只带拍摄扩展、没有 `CameraCaptureIntent`，系统不会把 App 列进启动相机列表）；并确认 LumaFilm 已获相机权限、安装后打开过一次；仍未出现就退出设置重开或重启手机再试 |
| 锁屏时按 Camera Control 看到的是拍摄界面 | v1.0.36 起锁屏直接进入 LumaFilm 拍摄界面（无需解锁）：实时胶片预览，按屏幕快门或全按 Camera Control / 操作按钮 / 音量键拍照，成片直接存入相册；v1.0.37 起另有闪光灯 / EV / 定时 / 变焦 / 胶片与强度 / 片边画幅，左下角缩略图查看**本次会话**成片（完整相册需解锁）；v1.0.46 起锁屏界面改为与 App 相机页同一套设计并跟随 App 主题（暗房 / 米白）；点右上角「LumaFilm」（琥珀色按钮）才需要面容 ID / 解锁进入完整 App |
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

- `dist/sideload-iloader/iloader-windows-x64.exe` 来自 [nab138/iloader](https://github.com/nab138/iloader) 官方 Release **v2.4.9**（2027-01-01，含 isideload 1.0.4 `-20970` 修复；SHA-256 `3ab7c601cd4c96c4155a4c06e1edaef40e1b10340a337d1b2e11874ac6b251a4`），未修改；`iloader-windows-x64.exe.sig` 为该发布的校验文件。
- `dist/sideload-impactor/`（Impactor / plumesign）取自 S2Arm 发布页 `impactor-v2.7.3-s2a11`，**已不再使用**，仅作历史保留；许可见该目录 `SOURCE.txt` 与 `LICENSE-*.txt`。
