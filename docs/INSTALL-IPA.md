# 用 S2Arm 的方式把 LumaFilm 装到 iPhone（无需 Mac）

这份指南照搬 [jhaizhou-ops/S2Arm](https://github.com/jhaizhou-ops/S2Arm) 给 iPhone 出包和装机的链路，只把「谁的 App」换成 LumaFilm。

## S2Arm 是怎么做的

1. **出包**：在 macOS 上用 Xcode 工具链编出 `.app`，放进 `Payload/` 压成 `.ipa`，作为 GitHub Release 资产发布（每个 S2Arm 版本都带一个预编的 `S2Arm.ipa`，签名可以是开发直签、ad-hoc 或完全不签）。
2. **签名装机**：玩家不装 Xcode。Windows 启动器自带一份 **Impactor / plumesign（v2.7.3 修改版）**：用玩家自己的 Apple ID 登录（含双重认证），向苹果申请免费的开发证书 + App ID + 开发描述文件（自动登记这台 iPhone 的 UDID），把 IPA 重签后通过 USB 装进手机。免费账号签名 **7 天有效**，到期重签即可。
3. 备选：把 `.ipa` 交给 AltStore / SideStore 自签，或者在有 Mac 时用 Xcode 个人团队跑一次。

> **当前状态（2026-12-30）**：首次云端构建已通过（GitHub Actions run #10，Xcode 16.4，`completed successfully`），未签名 IPA 已发布：
> - Release：<https://github.com/Ayeyiy/LumaFilm/releases/tag/v1.0.2>（`LumaFilm.ipa`，12.4 MB，对应提交 `6b4bf74`）
> - 本机副本：`dist/LumaFilm.ipa`
>
> 想直接安装：跳过第 1 步，从 **第 2 步** 开始。下面第 1 步保留给以后出新版本时重新出包用（推送到 `main` 或推 `v*` tag 即自动构建）。

LumaFilm 的对应做法：

| 环节 | S2Arm | LumaFilm |
|---|---|---|
| 出包机器 | 作者的 Mac / 发版机 | **GitHub Actions 的 macOS 运行器**（`.github/workflows/ios-ipa.yml`），免费、无需自己的 Mac |
| 产物 | `S2Arm.ipa`（Release 资产） | `LumaFilm.ipa`（Artifact + `v*` tag 时自动挂到 Release） |
| 签名装机（Windows） | 启动器内置 Impactor / plumesign | 已下载到 `dist/sideload-impactor/`（和 S2Arm 发布的同一份文件，SHA-256 已核对） |
| 有效期 / 续签 | 7 天，重新签名覆盖安装 | 相同 |

---

## 第 1 步：让 GitHub 云端出包（一次性，约 3 分钟）

1. 在 GitHub 新建一个空仓库（例如 `LumaFilm`）。建议 **Public**（Actions 免费额度不限；Private 仓库的 macOS 分钟按 10 倍计，个人 2000 分钟/月也够用十几次）。
2. 本工作区已经 `git init` 并做好了首个提交，只需接上远程仓库并推送：

   ```bash
   git remote add origin https://github.com/<你的用户名>/LumaFilm.git
   git push -u origin main
   ```

   > 推送时 Git 会要求登录 GitHub：用浏览器弹出的授权，或填一个 Personal Access Token 当密码。
   > 若提示提交者邮箱/姓名需要设置，用 `git config user.name "..."`、`git config user.email "..."`，然后 `git commit --amend --reset-author --no-edit` 再推。
3. 打开仓库的 **Actions** 页 → 首次会提示启用 Workflows → 点 **iOS IPA** → **Run workflow**（或等 push 触发自动跑）。
4. 约 2–4 分钟后跑完，在运行页底部 **Artifacts** 下载 `LumaFilm-ipa.zip`，解压得到 **`LumaFilm.ipa`**。

**以后出新版本**：把版本打 tag 推上去，IPA 会直接出现在 Releases 页面，下载更方便：

```bash
git tag v1.0.2
git push origin v1.0.2
```

> **如果构建失败**（这个工程此前没有在 Xcode 里真正编译过，第一次云端构建很可能暴露个别编译错误）：
> 在 Actions 运行页点开红色 ❌ 的 **Build LumaFilm.app (unsigned)** 步骤查看报错；同一页的 `xcodebuild-log` artifact 是完整日志。把红色报错文本发给我，我修复并推送后重新跑即可。

---

## 第 2 步：准备手机与电脑

- iPhone 系统 **iOS 17 或更高**，解锁，用数据线连上电脑，手机上弹「要信任此电脑吗？」点 **信任** 并输入锁屏密码。
- **开发者模式**（iOS 16+ 必需）：装完第一次之后（或手机曾连接过 Xcode 之后），到 iPhone **设置 → 隐私与安全性 → 开发者模式** 打开并重启。如果没有这个选项，先执行第 3 步的安装，系统会在安装/打开时提示开启。
- 电脑需要 Apple 移动设备驱动。本机已安装 **Apple Mobile Device Service 16.5** 且正在运行，USB 通信满足要求；若以后重装系统，装一个微软商店的「Apple 设备」即可。

---

> **2026-12-25 起的重要变化**：苹果改了 Apple ID 登录接口（GrandSlam）——登录请求不声明客户端应用名就先返回 `-20970 Your account information was entered incorrectly`（密码根本没被检查）。S2Arm 随包的 Impactor/plumesign `s2a11`（12-26 发布）尚未包含该修复，所以现在用它登录会一直报 `-20970`，换密码也没用。
>
> **替代方案**：用 [nab138/iloader](https://github.com/nab138/iloader) **v2.4.8**（2026-12-26，更新说明写明 "Fixed auth error -20970"）。已下载到 `dist/sideload-iloader/iloader-windows-x64.exe`（6.6 MB，SHA-256 `86ecaf74…3346ecb6`，来自官方 Release）。界面为中文，操作比 Impactor 更简单：连手机并信任 → 打开 iloader → 登录 Apple ID（密码 + 双重认证验证码）→ 选「导入 IPA / Import any IPA」→ 选 `dist/LumaFilm.ipa` → 安装。首次登录如果遇到 `-29004`（anisette 身份被拒）重新点一次登录即可。

## 第 3 步：签名并安装（Windows，二选一）

工具都在 `dist/sideload-impactor/`：`Impactor-windows-x86_64-portable.exe`（图形界面）和 `plumesign-windows-x86_64.exe`（命令行）。

### 3A. 图形界面：Impactor（和 S2Arm 启动器里点「安装 S2Arm」同一条路）

1. 双击 `dist/sideload-impactor/Impactor-windows-x86_64-portable.exe`。
2. 用你的 **Apple ID 和密码**登录（首次会要求输入双重认证的 6 位验证码）。
   本机 plumesign 的账号存档里已经登录并选中过一个 Apple ID，Impactor 与 plumesign 共用这份存档（`%APPDATA%\PlumeImpactor`），通常不用重新登录。账号密码只在本机与苹果服务器之间使用，本站不接触任何凭据。
3. 把 `LumaFilm.ipa` 拖进窗口（或点选择文件），设备列表里选你的 iPhone，点 **Start / Install**。
4. 等待「签名 → 申请描述文件 → 安装」走完。

### 3B. 命令行：plumesign（S2Arm 在 Linux 上用的同一套）

```bash
cd dist/sideload-impactor

# 1) 已登录可跳过；否则按提示输入密码和双重认证验证码
./plumesign-windows-x86_64.exe account login -u <你的 Apple ID 邮箱>

# 2) 手机已连接并信任本机后，一条命令完成：签名 + 登记设备 + 写描述文件 + 安装
./plumesign-windows-x86_64.exe sign --package ../../LumaFilm.ipa --apple-id \
  --custom-identifier com.lumafilm.app --register-and-install --udid <设备UDID>
```

- 不知道 UDID：`plumesign device` 会列出/提示，或在 Impactor 窗口里能看到；也可以用 `plumesign account devices` 查看已登记设备。
- 如果账号下有多个团队，加 `--team <TEAM_ID>`。
- 报「标识已被占用 / 9401」（`com.lumafilm.app` 被 Apple 上别人注册了）：把 `--custom-identifier` 换成自己的，例如 `com.<你的名字>.lumafilm`。
- 免费 Apple ID 的限制：签名 **7 天过期**；同一账号同时最多 **3 个**自签 App；每周能新建的 App ID 数量有限。所以不要频繁改包名。

---

## 第 4 步：首次打开与信任

1. 安装完成后点桌面上的 **LumaFilm** 图标。
2. 若提示「不受信任的开发者」：iPhone **设置 → 通用 → VPN 与设备管理 → Apple Development: <你的 Apple ID> → 信任**，再打开。
3. 首次进入相机页请求**相机**权限 → 允许；第一次保存照片时请求「**仅添加**」相册权限 → 允许。
4. 若提示需要开启开发者模式：到 **设置 → 隐私与安全性 → 开发者模式** 打开并重启手机。

---

## 7 天到期后怎么续

免费账号的签名 7 天后失效，App 打不开。手机连电脑，再走一遍第 3 步（3A 或 3B 同一条命令）**覆盖安装**即可续期。**不要卸载再装**——虽然成片和原始 DNG 都已经写进系统相册不受影响，但 App 里的导入 LUT、配方和设置是随 App 走的，覆盖安装才能保留。

---

## 与「Xcode 直接 Run」方式的对比

| | S2Arm 方式（本文件） | Mac + Xcode |
|---|---|---|
| 需要 Mac | 不需要（云端 macOS 出包） | 需要 |
| 需要 Xcode | 不需要 | 需要，且要登录 Apple ID、选 Team |
| 首次耗时 | 推送 + 3 分钟云端构建 + 1 分钟签名安装 | 装 Xcode（数 GB）+ 编译 + 运行 |
| 签名有效期 | 7 天，重跑一条命令续签 | 7 天，回 Mac 点一次 Run |
| 调试日志 | 云端日志 + 手机崩溃日志 | Xcode 控制台 |

## 许可与来源

- `dist/sideload-impactor/` 里的文件直接取自 S2Arm 发布的 `impactor-v2.7.3-s2a11`，未做修改；Impactor 为 MIT（Samara M / claration），内嵌的 apple-codesign 为 MPL-2.0，许可全文与哈希见该目录 `SOURCE.txt` 和 `LICENSE-*.txt`。
- S2Arm 本身为 Apache-2.0；LumaFilm 只借鉴其分发流程，不包含其代码或资源。
