# LumaFilm · 责任交接与验收契约

> 适用范围：LumaFilm（iOS 相机 + LUT 暗房）多人协作开发、构建、真机验收与交接。
> 生效方式：任一角色接手任务前须阅读本契约；每次里程碑交接以本契约的「交接包」和「验收清单」为唯一判定依据。
> 当前基线：`main` 分支 `57c2487`（含颗粒 alpha 修复 `3f6f18e`、安装文档 `e46653d`）；参考构建 `v1.0.2`。

---

## 1. 角色与责任矩阵

| 代号 | 角色 | 核心职责 | 交接给谁 | 接收自谁 |
|------|------|----------|----------|----------|
| **R1** | 客户端 / 渲染负责人 | Swift 源码：AVFoundation 采集、Core Image 管线、Metal 预览、暗房与 UI；保证预览与导出走同一渲染逻辑 | R3（构建）、R4（真机验收） | R2（LUT 规格）、R4（缺陷现象与证据） |
| **R2** | 色彩 / LUT 负责人 | `.cube` 烘焙、`LUTManifest.json`、参考样张 `docs/looks/`、`docs/preview.html`；定义输入/输出色彩空间与默认曝光微调 | R1（管线参数）、R3（资源打包） | R1（渲染空间反馈）、R4（实拍观感反馈） |
| **R3** | 构建 / 分发负责人 | GitHub Actions、IPA 打包与签名分发、Windows 侧 sideload 工具、安装文档 `docs/INSTALL-IPA.md`、制品校验与归档 | R4（可安装 IPA）、R5（版本记录） | R1/R2（已合入的源码与资源） |
| **R4** | 真机验收负责人 | iPhone 安装、权限与开发者信任、逐项执行第 6 节验收清单、提交规范证据、7 天续签验证 | R1（缺陷单）、R5（验收结论） | R3（IPA 与安装说明） |
| **R5** | 集成 / 交接负责人 | 里程碑、分支与提交规范、本契约维护、跨角色阻塞仲裁、回滚决策、签署归档 | 全体 | 全体 |

**RACI 速查**（R=执行，A=最终负责，C=须咨询，I=知会）：

| 活动 | R1 | R2 | R3 | R4 | R5 |
|------|----|----|----|----|----|
| 渲染管线 / 相机代码变更 | R/A | C | I | C | I |
| LUT 烘焙与色彩空间定义 | C | R/A | I | C | I |
| CI 构建与 IPA 产出 | C | I | R/A | I | I |
| 真机安装与验收 | C | I | C | R/A | I |
| 缺陷定级与回归判定 | R | C | C | R | A |
| 版本发布与回滚 | C | I | R | C | A |
| 本契约修订 | C | C | C | C | R/A |

---

## 2. 文件与资产所有权边界

未经对应负责人确认，不得跨边界直接改动；跨边界改动须在提交信息中注明 `Co-authored-by` 或评审人。

| 路径 | 负责人 | 说明 |
|------|--------|------|
| `LumaFilm/Core/Render/*`、`LumaFilm/Features/Camera/*` | R1 | 渲染管线、预览、采集、导出；**预览与导出必须共用 `RenderPipeline`** |
| `LumaFilm/Features/Editor/*`、`LumaFilm/Features/Looks/*`、`LumaFilm/Features/Settings/*` | R1 | 暗房、胶片库、设置 UI |
| `LumaFilm/Resources/LUTs/*.cube`、`LumaFilm/Resources/LUTManifest.json` | R2 | 33³ sRGB→sRGB；`.cube` 须保留原始字节与 CRLF（见 `7e8d01e`），哈希与 manifest 一致 |
| `Tools/bake_looks.py`、`Tools/lut_io.py`、`Tools/eval_looks.py`、`Tools/make_docs.py` | R2 | 烘焙与离线预览；Python 参考实现须与 Swift 管线语义一致 |
| `.github/workflows/ios-ipa.yml`、`Tools/gen_xcodeproj.py`、`Tools/verify_project.py` | R3 | CI 与静态门禁；改 Xcode 工程必须重新生成并 `--check` |
| `docs/INSTALL-IPA.md`、`dist/sideload-*` | R3 | 安装与签名工具；IPA 与预签名工具不入库（`.gitignore` 已排除 `dist/`、`build/`） |
| `docs/HANDOFF-ACCEPTANCE.md` | R5 | 本契约 |
| `README.md`、`docs/preview.html`、`docs/looks/` | R2 + R5 | 对外说明与样张 |

---

## 3. 交接包（Handover Package）最低要求

任何一次「开发 → 构建」「构建 → 验收」「验收 → 发布」的交接，必须同时给出以下 7 项，缺一视为未交接：

1. **代码基线**：`git rev-parse HEAD` 的完整 SHA 与分支名；工作区干净（无未提交改动）。
2. **变更清单**：涉及文件、行为变化、对既有功能的影响面；渲染/色彩变更须附前后对照依据。
3. **构建记录**：GitHub Actions run ID、结论（success/failure）、产物下载方式。
4. **制品信息**：IPA 路径、文件大小、`sha256sum`；与上一版的差异说明。
5. **静态门禁结果**：`python3 Tools/verify_project.py`、`python3 Tools/syntax_check_swift.py`、`python3 Tools/gen_xcodeproj.py --check` 三项全绿。
6. **已知风险 / 未验证项**：明确列出本版尚未在真机验证的功能与规避方式。
7. **验收证据**：按第 6 节格式提交的截图 / 原图 / 日志 / 设备环境；验收结论为「通过 / 有条件通过 / 驳回」。

> 禁止口头交接「应该好了」「帮我装一下看看」。没有 SHA 与证据的交接不接受。

---

## 4. 环境与凭据责任

| 项 | 责任方 | 约定 |
|----|--------|------|
| macOS 构建机 | R3 | 由 GitHub Actions `macos-15` 提供；本地 Windows 不编译 iOS |
| 签名与安装 | R4（必要时 R3 协助） | 免费 Apple ID 经 iloader 签名，**7 天到期后覆盖重装**（勿卸载 App，以保留 LUT、配方与设置） |
| Apple ID 凭据 | 仅 R4 | 不写入仓库、不写入日志、不在聊天中明文传递；双重认证验证码由 R4 在设备上确认 |
| GitHub 凭据 | R5 / R3 | 优先使用本机 Git Credential Manager；临时 PAT 仅放 `build/.gh-token`（已 gitignore），**用完即删并在 GitHub 吊销** |
| 设备信息 | R4 | 验收时提供机型、iOS 版本、是否 Pro 机型（决定 ProRAW 是否可测） |
| 离线要求 | R1 / R2 | 应用内不得引入网络请求；第三方 LUT 来源与许可须在 `LUTManifest.json` 与 `LicensesScreen` 留痕 |

---

## 5. 构建与发布契约

1. **分支**：`main` 为唯一可构建分支；功能改动先在本地通过静态检查再推送。
2. **提交信息**：含 `[skip ci]` 的提交**不会**触发 GitHub Actions；需要出包时，最后一次提交不得带该标记，或在 Actions 页手动 `workflow_dispatch` 触发 `ios-ipa.yml`。
3. **CI 队列风险**：macOS runner 排队超过约 15 分钟会被自动取消（`conclusion=cancelled`），属环境而非代码故障。由 R3 重新 dispatch，并在交接记录中注明重试次数。
4. **出包流程**：`xcodebuild` 未签名构建 → `codesign --force --sign -` ad-hoc → 打包 `Payload/LumaFilm.app` 为 `LumaFilm.ipa` → 上传 workflow artifact `LumaFilm-ipa`；打 `v*` tag 时同时挂到 GitHub Release。
5. **版本命名**：`vMAJOR.MINOR.PATCH`；修复渲染正确性问题至少升 PATCH，并同步 `README.md` / `docs/INSTALL-IPA.md` 中的版本说明。
6. **回滚**：若新包真机验收 P0 不通过，R5 决定回滚到上一个已通过验收的 commit/tag，由 R3 重新出包；R1/R2 不得在回滚分支上继续叠加提交。

---

## 6. 验收清单（逐项判定，全部通过方可签收）

### A. 静态与构建门禁（R3 执行）

- [ ] `verify_project.py` 通过（含 LUT 哈希、资源完整性）
- [ ] `syntax_check_swift.py` 解析 28 个 Swift 文件，0 语法问题
- [ ] `gen_xcodeproj.py --check` 通过
- [ ] Actions run `conclusion=success`，artifact `LumaFilm-ipa` 可下载
- [ ] IPA 内 `Payload/LumaFilm.app/LUTs/` 含全部 13 枚 `.cube`，`LUTManifest.json` 中路径一一对应

### B. 相机取景与成像（R1 + R4，**每次渲染改动必测**）

- [ ] 打开即进入相机，实时取景流畅，无黑屏 / 花屏 / 卡死
- [ ] **颗粒回归（针对 `3f6f18e`）**：默认 Portra 400（grain=0.16）在正常光照下仅有轻微胶片颗粒；**不得**出现亮部/暗部剧烈高频噪点或边缘蓝/红色斑
- [ ] 切换「原片」与「Portra 400」对照：除色彩与轻微颗粒外，细节与亮度不应出现数量级差异
- [ ] 镜头切换 `0.5× / 1× / 2× / 3×`、捏合变焦、点击对焦、EV 滑块、网格、画幅比例生效
- [ ] 预览与最终成片观感一致（同一配方、同一曝光）

### C. ProRAW 与保存（R4）

- [ ] Pro 机型主摄顶部显示 `ProRAW` 徽标；支持的镜头按 `AVCapturePhotoOutput.isAppleProRAWEnabled` 开启
- [ ] 按快门后相册出现 **2 张**：胶片成片（默认 JPEG quality 1.0）与原始 ProRAW DNG
- [ ] 「同时保存原始文件」关闭时仅保存成片
- [ ] 成片不写入位置信息；缩略图可回看与分享

### D. 暗房与导出（R4）

- [ ] 从相册与「文件」导入 JPEG / HEIC / PNG / TIFF / DNG 均成功，方向正确
- [ ] 配方 / 胶片 / 光效 / 色彩 / 质感 / 裁剪六个工具页参数实时生效；撤销/重做 30 步、按住看原片正常
- [ ] 导出面板分「暗房成片」与「原始文件 · ProRAW / RAW DNG」两组开关；导入 RAW 时原始文件逐字节写入相册（哈希与原文件一致）
- [ ] 两项同时勾选写入两张资产；任一项失败给出明确提示

### E. 胶片库与配方（R2 + R4）

- [ ] 13 枚内置胶片齐全，色带、详情与烘焙信息正确
- [ ] 导入合法 2–65 点 3D `.cube` 成功；1D / 1D 预整形 / 超 16 MB 文件明确拒绝并说明原因
- [ ] 自定义 `DOMAIN_MIN/MAX` 与 `LUT_3D_INPUT_RANGE` 重采样正确；收藏排序、「用于相机取景 / 暗房」生效
- [ ] `.lumafilm` 配方导出 / 导入 / 失效 LUT 引用剔除正常

### F. 安装、本地化与续签（R3 + R4）

- [ ] iloader 界面为简体中文（`%APPDATA%\me.nabdev.iloader\preferences.json` 中 `"lang":"zh_cn"`）
- [ ] 连手机并信任 → 登录 Apple ID（密码 + 双重认证）→ 导入 `dist/LumaFilm.ipa` → `InstallComplete`
- [ ] 首次打开完成「信任 Apple Development」与（iOS 17+）开发者模式开启并重启
- [ ] 7 天到期后覆盖重装，LUT、配方与设置保留

### G. 证据规范（R4 提交缺陷/验收时必须满足）

- [ ] iPhone 原生截屏（电源键 + 音量上键）或**成片原图**，经「原图」发送；**禁止翻拍电脑屏幕**
- [ ] 注明：构建 SHA、机型、iOS 版本、测试场景（光照 / 拍摄对象 / 所用胶片）
- [ ] 渲染类缺陷须附「原片」与「当前配方」同场景对照图
- [ ] 安装类缺陷须附 iloader 日志末尾（`$APPDATA/me.nabdev.iloader/logs/`）与错误码

---

## 7. 缺陷分级与闭环

| 级别 | 定义 | 举例 | 处理 |
|------|------|------|------|
| **P0** | 阻塞安装或核心功能不可用 | 无法登录/安装、相机打不开、成片保存失败、预览严重失真 | 停发；R1/R3 立即定位，修复后重跑 A+B 门禁与真机验收 |
| **P1** | 主要功能异常但有规避 | 某镜头 ProRAW 失效、暗房某项导出失败、颗粒/彩斑明显 | 本版不得签收；修复后回归对应清单项 |
| **P2** | 次要功能或体验问题 | UI 文案、收藏排序、缩略图延迟 | 记录并排期，可「有条件通过」 |
| **P3** | 优化建议 | 性能、动效、新增特性 | 不阻塞验收 |

闭环流程：`R4 提交规范证据 → R5 定级并指派 → R1/R2/R3 修复并附 SHA → R3 出包 → R4 回归原场景 → R5 签署`。同一现象**不得**在无新证据的情况下反复退回。

---

## 8. 当前已知风险与特别约定（基线 `57c2487`）

| 项 | 状态 | 约定 |
|----|------|------|
| Apple 2026-12-25 GrandSlam 登录变更致 `-20970` | 已查证，非账号问题 | Windows 侧统一使用 `iloader v2.4.8`（`Fixed auth error -20970`），不再用 S2Arm Impactor 试密码；偶发 `-29004` 重试登录 |
| 颗粒层随机 alpha 导致噪点放大 | 代码已修（`3f6f18e`），CI run `52731888736` 成功，IPA SHA-256 `893077d4…175b2`，**待真机验收** | 本版签收前必须由 R4 完成第 6 节 B 项「颗粒回归」；未通过则按 P0 处理 |
| macOS runner 队列 15 分钟取消 | 环境问题 | 由 R3 重排，不作为代码缺陷 |
| 免费 Apple ID 签名 7 天有效 | 平台限制 | R4 按期覆盖重装；不卸载 App |
| 无 Mac 本地构建 | 环境限制 | 所有 iOS 构建经 GitHub Actions；本地仅做静态检查 |

---

## 9. 变更与签署

本契约由 R5 维护；责任边界或验收标准变更须在 `main` 上提交并知会全体角色。每次里程碑在下方登记一行。

| 里程碑 / 构建 SHA | 交接方向 | 验收结论 | R1 | R2 | R3 | R4 | R5 | 日期 |
|-------------------|----------|----------|----|----|----|----|----|------|
| `v1.0.2` / `81f03ac` | R3 → R4 | 已安装，图像问题待修复 | — | — | — | — | — | 2026-12-30 |
| `57c2487`（颗粒修复） | R1 → R3 → R4 | **待验收** | ______ | ______ | ______ | ______ | ______ | ______ |

> 签署即表示：已按第 3 节收到完整交接包，并已按第 6 节完成本人责任范围内的全部判定项。
