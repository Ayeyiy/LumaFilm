# LumaFilm · 责任交接与验收契约

> 适用范围：LumaFilm（iOS 相机 + LUT 暗房）**两人对等协作**开发、构建、真机验收与交接。
> 生效方式：两名成员接手任务前须阅读本契约；每次里程碑交接以本契约的「交接包」和「验收清单」为唯一判定依据。
> 当前基线：`main` 分支 `306b1b5`（v1.0.3 / build 4：「原片」中性化、颗粒层重写、ProRAW 启用修复、对焦与镜头条修复）；上一参考构建 `57c2487`（v1.0.2 / build 3）。

---

## 1. 协作模式：两人对等、谁有空谁上

团队共 **2 人**，**职责完全相同，不设角色分工、不划分固定职能边界**。开发、色彩、构建、真机安装、验收、文档、签收，任何人都可以做，按当期空档认领。

| 席位 | 说明 |
|------|------|
| **成员 A** | 与 B 对等，实名登记在第 9 节签署表 |
| **成员 B** | 与 A 对等，实名登记在第 9 节签署表 |

每人都是「全链路责任人」：既能改代码出包，也能装真机验收并签署。约定如下：

1. **认领优先**：开始一项任务前，先在进度同步台账（第 9 节）登记认领人与事项，避免两人同时改同一处或重复出包。前一项未同步完成前，不默认由另一人接手。
2. **完成即同步**：任何任务结束（无论成功、阻塞还是放弃），认领人必须按第 2 节的格式同步进度；**未同步视为未完成**。
3. **互为备份**：任何人产出的东西都必须让另一人能仅凭 SHA 与交接包复现/验收；任何人给出的验收结论都必须让另一人能仅凭证据复核。
4. **阻塞可移交**：卡住时把已做部分、卡点、证据与建议写进同步记录后移交，接手人从该记录继续，不要求口头重述。

---

## 2. 进度同步协议（每次结束必做）

任务结束时，认领人向对方同步以下 5 项，并登记到第 9 节台账：

1. **做了什么**：具体改动文件 / 执行动作 / 验收项编号。
2. **代码与制品基线**：完整 commit SHA、分支；涉及构建时附 Actions run ID、结论、IPA 路径、`sha256sum`。
3. **结果证据**：静态门禁三项结果、真机截图原图 / 日志 / 设备环境（按第 7 节 G 项规范）。
4. **遗留风险与阻塞**：本版未验证项、遇到的错误码或环境问题、是否已规避。
5. **下一步**：建议的下一件事与由谁接手（若需认领）。

**交接包最低要求**：任何一次「开发 → 构建」「构建 → 验收」「验收 → 签收」的移交，须同时具备以下 7 项，缺一视为未交接：

1. **代码基线**：`git rev-parse HEAD` 的完整 SHA 与分支名；工作区干净（无未提交改动）。
2. **变更清单**：涉及文件、行为变化、对既有功能的影响面；渲染/色彩变更须附前后对照依据。
3. **构建记录**：GitHub Actions run ID、结论（success/failure）、产物下载方式。
4. **制品信息**：IPA 路径、文件大小、`sha256sum`；与上一版的差异说明。
5. **静态门禁结果**：`python3 Tools/verify_project.py`、`python3 Tools/syntax_check_swift.py`、`python3 Tools/gen_xcodeproj.py --check` 三项全绿。
6. **已知风险 / 未验证项**：明确列出本版尚未在真机验证的功能与规避方式。
7. **验收证据**：按第 7 节格式提交的截图 / 原图 / 日志 / 设备环境；验收结论为「通过 / 有条件通过 / 驳回」。

> 禁止口头交接「应该好了」「帮我装一下看看」。没有 SHA 与证据的交接不接受。

---

## 3. 文件与技术约束（共同所有，改动留痕）

文件不按人划界，两人都可修改；但每项技术约束对任何人同等生效，跨模块改动须在提交信息中说明影响面。

| 路径 | 约束 |
|------|------|
| `LumaFilm/Core/Render/*`、`LumaFilm/Features/Camera/*` | 渲染管线、预览、采集、导出；**预览与导出必须共用 `RenderPipeline`** |
| `LumaFilm/Features/Editor/*`、`LumaFilm/Features/Looks/*`、`LumaFilm/Features/Settings/*` | 暗房、胶片库、设置 UI；改动须同步回归对应验收项 |
| `LumaFilm/Resources/LUTs/*.cube`、`LumaFilm/Resources/LUTManifest.json` | 33³ sRGB→sRGB；`.cube` 须保留原始字节与 CRLF（见 `7e8d01e`），哈希与 manifest 一致 |
| `Tools/bake_looks.py`、`Tools/lut_io.py`、`Tools/eval_looks.py`、`Tools/make_docs.py` | 烘焙与离线预览；Python 参考实现须与 Swift 管线语义一致 |
| `.github/workflows/ios-ipa.yml`、`Tools/gen_xcodeproj.py`、`Tools/verify_project.py` | CI 与静态门禁；改 Xcode 工程必须重新生成并 `--check` |
| `docs/INSTALL-IPA.md`、`dist/sideload-*` | 安装与签名工具说明；IPA 与预签名工具不入库（`.gitignore` 已排除 `dist/`、`build/`） |
| `docs/HANDOFF-ACCEPTANCE.md` | 本契约；修订须两人确认 |
| `README.md`、`docs/preview.html`、`docs/looks/` | 对外说明与样张 |

---

## 4. 环境与凭据责任（谁执行谁负责）

| 项 | 责任 | 约定 |
|----|------|------|
| macOS 构建机 | 出包人 | 由 GitHub Actions `macos-15` 提供；本地 Windows 不编译 iOS |
| 签名与安装 | 安装人 | 免费 Apple ID 经 iloader 签名，**7 天到期后覆盖重装**（勿卸载 App，以保留 LUT、配方与设置） |
| Apple ID 凭据 | 当前持有者 | 不写入仓库、不写入日志、不在聊天中明文传递；双重认证验证码由持机人在设备上确认；同步进度时说明凭据是否仍在本人处 |
| GitHub 凭据 | 推送/查 CI 的人 | 优先使用本机 Git Credential Manager；临时 PAT 仅放 `build/.gh-token`（已 gitignore），**用完即删并在 GitHub 吊销** |
| 设备信息 | 验收人 | 提交验收时注明机型、iOS 版本、是否 Pro 机型（决定 ProRAW 是否可测） |
| 离线要求 | 代码改动人 | 应用内不得引入网络请求；第三方 LUT 来源与许可须在 `LUTManifest.json` 与 `LicensesScreen` 留痕 |

---

## 5. 构建与发布契约

1. **分支**：`main` 为唯一可构建分支；功能改动先在本地通过静态检查再推送。
2. **提交信息**：含 `[skip ci]` 的提交**不会**触发 GitHub Actions；需要出包时，最后一次提交不得带该标记，或在 Actions 页手动 `workflow_dispatch` 触发 `ios-ipa.yml`。
3. **CI 队列风险**：macOS runner 排队超过约 15 分钟会被自动取消（`conclusion=cancelled`），属环境而非代码故障。重新 dispatch，并在交接记录中注明重试次数。
4. **出包流程**：`xcodebuild` 未签名构建 → `codesign --force --sign -` ad-hoc → 打包 `Payload/LumaFilm.app` 为 `LumaFilm.ipa` → 上传 workflow artifact `LumaFilm-ipa`；打 `v*` tag 时同时挂到 GitHub Release。
5. **版本命名**：`vMAJOR.MINOR.PATCH`；修复渲染正确性问题至少升 PATCH，并同步 `README.md` / `docs/INSTALL-IPA.md` 中的版本说明。
6. **回滚**：若新包真机验收 P0 不通过，两人确认后回滚到上一个已通过验收的 commit/tag，重新出包；回滚后不得在回滚分支上继续叠加修复提交。

---

## 6. 验收清单（逐项判定，全部通过方可签收）

> 以下各项不绑定具体人：谁执行该项谁勾选并附证据，同时按第 2 节同步进度。

### A. 静态与构建门禁

- [ ] `verify_project.py` 通过（含 LUT 哈希、资源完整性）
- [ ] `syntax_check_swift.py` 解析 28 个 Swift 文件，0 语法问题
- [ ] `gen_xcodeproj.py --check` 通过
- [ ] Actions run `conclusion=success`，artifact `LumaFilm-ipa` 可下载
- [ ] IPA 内 `Payload/LumaFilm.app/LUTs/` 含全部 13 枚 `.cube`，`LUTManifest.json` 中路径一一对应

### B. 相机取景与成像（**每次渲染改动必测**）

- [ ] 打开即进入相机，实时取景流畅，无黑屏 / 花屏 / 卡死
- [ ] **颗粒回归（针对 `306b1b5` / v1.0.3）**：选「原片」时取景为相机直出——无 LUT、无颗粒、无光晕、无暗角，画面干净无任何噪点斑块；切到胶片（如 Portra 400，grain=0.16）时只有细微均匀的灰度颗粒，**不得**出现纯黑斑块、彩色噪点或亮度数量级差异
- [ ] 「原片」与「Portra 400」对照：除胶片色彩与轻微颗粒外，细节、亮度与对焦清晰度不应出现数量级差异
- [ ] 点击取景框任意位置（上 / 下 / 左 / 右 / 中心）均出现对焦框并重新对焦，对焦框位置与点击位置一致；连续点击不同位置每次都重新合焦
- [ ] 镜头切换条（`0.5× / 1× / …`）贴在取景框**底部**、不在画面中间；切换后预览正常
- [ ] 镜头切换 `0.5× / 1× / 2× / 3×`、捏合变焦、EV 滑块、网格、画幅比例生效
- [ ] 无级变焦交互（对数标尺对齐回归）：在挡位条上横向拖动按位移在**对数标尺**上相对调节——每枚胶囊中心 = 该挡位焦距，滑过一枚胶囊间距恰好变化一档（0.5/1/2/4/8 每格 ×2；5× 长焦机型 2×→5× 为 1.32 倍频程、5×→10× 为 ×2；前置 1×→2× 一格 ×2），起拖无跳动；拖出 0.5× 或最大挡后反向立刻响应（无死区）；松手停在中间焦距不吸附；经过挡位有触感刻度（0.5× 与 8× 手感一致）；读数显示 0.01× 精度（如 `1.04×`、`2.46×`），落在挡位上时读数与胶囊标签一致且胶囊高亮，读数出现不顶动挡位条；点挡位仍平滑吸到该焦距；双指捏合变焦正常
- [ ] 后摄各镜头间切换（0.5× ↔ 1× ↔ 4× ↔ 8×）预览方向始终竖屏正向、无横倒 / 重叠残帧；前置摄像头预览方向正向且为镜像（与系统相机一致），**iPhone 17 / Air / 17 Pro 的 Center Stage 竖向传感器前置不再被旋转 90°**，前置与后摄切换不出现横倒帧；固定挡位 `1× ↔ 2×` 切换平滑无明显卡顿，成片方向不受影响（标准成片正向未镜像；前置 ProRAW 在 iPhone 17 Pro 上也正向）
- [ ] 内置胶片色彩修复（v1.0.11）：点胶片条任意一枚胶片，取景窗不再暗红 / 橙红、暗部不再压黑（暗部应有轻微提亮到约 sRGB 13–17 的胶片底灰，而不是 0）；暗光室内暖色场景套 Portra 400 应比「原片」更亮、更灰柔，暖光（键盘 / 灯光）适度偏暖但不过饱和发红；白天 / 正常照片呈现柔和略提亮的胶片色、灰阶白点接近白（约 218 而不是 255）、不同胶片有区分；与桌面素材（P1123904.RW2 等）在「胶片」预览页对照一致；成片同样自然
- [ ] Metal LUT 通道（v1.0.15）：设置 → 关于 版本显示 1.0.15 (26)；取景窗套 Portra 400 / 160（100%）画面应**整体提亮发灰**（黑位约 13–17 的胶片底灰、白点约 215、暖光偏暖但不过饱和不发红）；强度 0% 画面与「原片」一致、25% 约四分之一、50% 居中、100% 完整（拖动滑块逐级可见变化）；暗房加载照片后点下方胶片条任意胶片，画面立即出现该胶片风格（不再是原片）；ProRAW 与标准拍摄成片同样明亮自然、无大面积纯黑；「胶片查表探测」两行已从设置页移除
- [ ] 分路径 LUT 域自适应与诊断（v1.0.14）：设置 → 解码与色彩 显示两行探测——「胶片查表探测（成片/暗房）：…（实测 64/128/192 → a·b·c）」与「胶片查表探测（取景）：…（实测 …）」；取景器卡片显示「取景帧原始均值 R·G·B」（正常应约 90–140）。预期在 iPhone 17 Pro 上取景/成片至少一条显示「线性输入…已自动烘焙线性域 LUT」并伴随实测值约 15·82·198 或 68·153·228；取景窗套 Portra 400 / 160 100% 应整体提亮发灰（黑位约 13–17、白点约 215、暖光不发红），0% 等于原片，暗房选胶片应实时看到风格变化；若两条都显示「sRGB 直通（实测 101·193·214）」，则把取景画面截图 + 暗房选择胶片后的截图发回
- [ ] LUT 域自适应（v1.0.13）：设置 → 解码与色彩 新增「胶片查表探测：…」一行，iPhone 17 Pro 上应显示「线性输入（工作空间设置未生效）→ 已自动烘焙线性域 LUT」或「线性输入 / 线性输出 → …」；取景窗套 Portra 400（强度 100%）时画面应**整体变亮发灰**：纯黑物体显示为约 sRGB 13–17 的胶片底灰、显示器白点约 215、暖光偏暖但不过饱和；强度改成 0% 预览与成片都等于正常原图（不再是死黑），25% / 50% / 75% / 100% 逐级可见变化；拍 ProRAW 与标准 HEIC 成片同样明亮自然、无大面积纯黑（0,0,0）像素
- [ ] ProRAW 成片亮度与影调（v1.0.12）：用 ProRAW 拍暗光暖色场景，成片（强度 100%）应明显亮于 v1.0.10/1.0.11 的暗红成片、接近「原图 DNG 在系统相册里的观感」再叠加胶片色；暗部无大面积死黑（Portra 400 黑位约 13–17）、暖光不过饱和发红；强度 0% 时成片等于正常曝光的原图（不是暗红）；「RAW 解码器」切 LibRAW 成片同样明亮自然
- [ ] 风格强度真实生效（v1.0.11）：取景窗风格徽章 → `0%` 画面与「原片」一致（取景窗与成片都是原始画面）、`25%` 仅有轻微胶片色（约四分之一）、`50%` 居中、`100%` 完整胶片风格（暗部提亮、白点降到 218）；拖动滑块、`−`/`+` 每一步画面肉眼可见连续变化，徽章百分比同步；退出重进保持
- [ ] 取景窗尺寸与框架：相机页取景窗回到 3:4 大尺寸（宽约为屏宽 80%），下方 EV 行 → 胶片条 → 快门行排列紧凑、没有大片空白；胶片条高度固定 80 pt，横向滚动不挤压取景窗
- [ ] 风格强度面板：点击取景窗左上角风格徽章（`胶片名 · 百分比`）弹出 Liquid Glass 强度面板；拖滑块、点 `−` / `+`（每次 10%）、点 `0% / 25% / 50% / 75% / 100%` 快捷块都能实时改变取景；0% 等同「原片」、100% 为完整风格；徽章百分比与面板同步；退出重进 App 保持所选强度
- [ ] 取景流畅度：正常取景稳定顺滑、无明显掉帧；连续捏合变焦、拖动变焦条、连续切镜头、滑动胶片条时取景不掉帧；底部胶片条为静态色板缩略图（不再实时渲染取景帧，不会出现黑图）
- [ ] 内置胶片色彩回归：取景 / 成片里 13 枚内置胶片不再整体发暗偏青；亮部接近白、肤色与湖水等中间调与原始取景亮度接近，不同胶片之间能看出色调差异（Portra 暖柔、C200 偏青绿、Gold 暖黄、Vision 偏青暖、Ektar 高饱和等）；「原片」仍为相机直出；底部胶片条色板缩略图与「胶片」页卡片配色一致
- [ ] 设置 → 解码与色彩（v1.0.11）：`RAW 解码器` 三挡（自动 / LibRAW / Apple 解码）可点选并持久化，切到 LibRAW 后用 ProRAW DNG 或导入 RAW 仍能正常打开成片（失败会自动回退 Apple）；`色彩空间` 三挡（自动 / sRGB / Display P3）可点选并持久化，自动在 iPhone 上显示当前生效 Display P3；切到 sRGB 后成片 / 导出为 sRGB、切到 Display P3 后成片 / 导出为 Display P3（相册显示颜色更饱满、肤色与红绿过渡无异常，Portra 400 等胶片颜色与 sRGB 模式观感一致不偏色）；后台从设置页返回相机 / 暗房后取景与预览按新空间刷新
- [ ] 液态玻璃覆盖格式与分辨率选择栏：iOS 26 上点击顶部格式徽标弹出的选择栏为 Liquid Glass 浮层卡片，格式 / HDR / 分辨率三段选项为玻璃 chip（选中项琥珀着色、不可用项半透明降权），文字清晰可读；iOS 17–18 回退为实心卡片
- [ ] 局部帧与变焦流畅度：双指捏合 / 拖动挡位条变焦时取景器保持流畅、无整屏重绘造成的掉帧；底部胶片条横向滑动顺畅、缩略图不黑不发灰；切换格式 / 风格后取景及时更新
- [ ] 镜头切换流畅度：0.5× ↔ 1× ↔ 4× ↔ 8× 切换停顿较 v1.0.6 缩短，连续快速点击不叠加排队卡死；切换前后方向 / 镜像正常
- [ ] 预览与最终成片观感一致（同一配方、同一曝光）

### C. ProRAW 与保存

- [ ] Pro 机型主摄顶部显示 **琥珀色 `ProRAW`** 徽标（不是灰色「标准」）；切到前置 / 超广角等不支持镜头时显示灰色「标准」并在切回主摄后恢复
- [ ] 按快门后相册出现 **2 张**：胶片成片（默认 JPEG quality 1.0）与原始 ProRAW DNG
- [ ] 点顶部格式徽标弹出选择栏：格式 `ProRAW` / `标准`、分辨率 `12 MP` / `24 MP` / `48 MP`；ProRAW 下 `24 MP` 置灰（标注仅标准）、标准下 `48 MP` 置灰（标注仅 ProRAW）；切换后徽标与所拍文件分辨率一致，重启应用后选择保留；换到无该档位的镜头自动回退到该镜头最大档
- [ ] ProRAW 下闪光灯按钮可点（不再置灰）；`闪光 开启` 时徽标变为 `ProRAW 12`，所拍 DNG 为 12 MP（约 25 MB）；切回 `关闭` 恢复所选档位（`ProRAW 48` 时为 48 MP）；`自动` 在暗光触发闪光时成片为 12 MP、明亮处仍按所选档位
- [ ] 机内 HDR：格式面板「HDR」段切到 `HDR 多帧` 后顶部徽标变为琥珀色 `HDR 12`，闪光按钮置灰显示「闪光 关」，ProRAW 与 24 / 48 MP 置灰（`HDR 固定 12`）；逆光高反差场景拍一张：成片为 12 MP（4032×3024），高光保留细节、暗部比同场景单帧更亮更干净，且仍套用当前胶片风格；「同时保存原始文件」开启时相册多出一张 0 EV 基准帧；关闭 HDR 后 ProRAW / 24 MP 档位恢复正常
- [ ] 「同时保存原始文件」关闭时仅保存成片
- [ ] 成片不写入位置信息；缩略图可回看与分享

### D. 暗房与导出

- [ ] 从相册与「文件」导入 JPEG / HEIC / PNG / TIFF / DNG 均成功，方向正确
- [ ] 照片图库权限为完全访问级别：设置 → 隐私与安全性 → 照片 → LumaFilm 出现 **无 / 受限访问 / 完全访问** 三个选项，可选「完全访问」；应用内 设置 → 权限 → 照片图库访问 显示「完全访问」；首次保存或点「开启完全访问」时弹出允许完全访问的询问，选受限访问仍可正常保存
- [ ] 配方 / 胶片 / 光效 / 色彩 / 质感 / 裁剪六个工具页参数实时生效；撤销/重做 30 步、按住看原片正常
- [ ] 导出面板分「暗房成片」与「原始文件 · ProRAW / RAW DNG」两组开关；导入 RAW 时原始文件逐字节写入相册（哈希与原文件一致）
- [ ] 两项同时勾选写入两张资产；任一项失败给出明确提示

### E. 胶片库与配方

- [ ] 13 枚内置胶片齐全，色带、详情与烘焙信息正确
- [ ] 导入合法 2–65 点 3D `.cube` 成功；1D / 1D 预整形 / 超 16 MB 文件明确拒绝并说明原因
- [ ] 自定义 `DOMAIN_MIN/MAX` 与 `LUT_3D_INPUT_RANGE` 重采样正确；收藏排序、「用于相机取景 / 暗房」生效
- [ ] `.lumafilm` 配方导出 / 导入 / 失效 LUT 引用剔除正常

### F. 安装、本地化与续签

- [ ] iloader 界面为简体中文（`%APPDATA%\me.nabdev.iloader\preferences.json` 中 `"lang":"zh_cn"`）
- [ ] 连手机并信任 → 登录 Apple ID（密码 + 双重认证）→ 导入 `dist/LumaFilm.ipa` → `InstallComplete`
- [ ] 首次打开完成「信任 Apple Development」与（iOS 17+）开发者模式开启并重启
- [ ] 7 天到期后覆盖重装，LUT、配方与设置保留

### G. 证据规范（提交缺陷/验收时必须满足）

- [ ] iPhone 原生截屏（电源键 + 音量上键）或**成片原图**，经「原图」发送；**禁止翻拍电脑屏幕**
- [ ] 注明：构建 SHA、机型、iOS 版本、测试场景（光照 / 拍摄对象 / 所用胶片）
- [ ] 渲染类缺陷须附「原片」与「当前配方」同场景对照图
- [ ] 安装类缺陷须附 iloader 日志末尾（`$APPDATA/me.nabdev.iloader/logs/`）与错误码

---

## 7. 缺陷分级与闭环

| 级别 | 定义 | 举例 | 处理 |
|------|------|------|------|
| **P0** | 阻塞安装或核心功能不可用 | 无法登录/安装、相机打不开、成片保存失败、预览严重失真 | 停发；立即定位，修复后重跑 A+B 门禁与真机验收 |
| **P1** | 主要功能异常但有规避 | 某镜头 ProRAW 失效、暗房某项导出失败、颗粒/彩斑明显 | 本版不得签收；修复后回归对应清单项 |
| **P2** | 次要功能或体验问题 | UI 文案、收藏排序、缩略图延迟 | 记录并排期，可「有条件通过」 |
| **P3** | 优化建议 | 性能、动效、新增特性 | 不阻塞验收 |

闭环流程：`任一人提交规范证据并定级 → 谁有空谁认领修复并同步认领 → 附 SHA 与交接包出包 → 回归原场景 → 同步进度并双人确认签署`。同一现象**不得**在无新证据的情况下反复退回。

---

## 8. 当前已知风险与特别约定（基线 `306b1b5`）

| 项 | 状态 | 约定 |
|----|------|------|
| Apple 2026-12-25 GrandSlam 登录变更致 `-20970` | 已查证，非账号问题 | Windows 侧统一使用 `iloader v2.4.8`（`Fixed auth error -20970`），不再用 S2Arm Impactor 试密码；偶发 `-29004` 重试登录 |
| 颗粒层噪点爆炸（v1.0.2 / `3f6f18e` 修复无效） | `306b1b5` 重写：噪声先 SourceOver 压到不透明黑底再进矩阵，颗粒层恒为 alpha=1、RGB∈[0,1]；**待 v1.0.3 真机验收** | B 项颗粒回归必须分别在「原片」与胶片模式各截一张；未通过按 P0 处理 |
| 「原片」仍带颗粒 / 光晕 / 暗角 | `306b1b5`：选「原片」改为完全中性（清除曝光微调、颗粒、光晕、暗角），并迁移旧版已保存的配置；切回胶片自动恢复默认质感 | 若升级后仍见光晕/噪点，先确认安装的是 v1.0.3（build 4） |
| ProRAW 徽标恒为灰色「标准」 | `306b1b5`：改为先连接视频输入再添加 photoOutput 并查询 `isAppleProRAWSupported` 后启用 `isAppleProRAWEnabled`，startRunning / 换镜头后再延迟复检 | C 项：主摄应为琥珀色 `ProRAW`，拍一张确认相册出现「成片 + DNG」两张；非 Pro 机型此项不适用（注明机型即可） |
| 点击对焦无反应 / 镜头条在取景框中间 | `306b1b5`：对焦改为 SwiftUI 点击层（不再依赖 MTKView `touchesEnded`），每次点击重新触发单次 AF；镜头条 `frame(alignment: .bottom)` 固定底部 | B 项对应条目回归 |
| macOS runner 队列 15 分钟取消 | 环境问题 | 重新 dispatch，不作为代码缺陷 |
| 免费 Apple ID 签名 7 天有效 | 平台限制 | 按期覆盖重装；不卸载 App |
| 无 Mac 本地构建 | 环境限制 | 所有 iOS 构建经 GitHub Actions；本地仅做静态检查 |

---

## 9. 进度同步台账与签署

本契约两人共同维护；责任边界或验收标准变更须在 `main` 上提交并经两人确认。

**进度同步台账**（每次任务结束登记一行，未登记视为未完成）：

| 日期时间 | 认领人 | 事项 / 交接方向 | 基线 SHA / CI run / IPA 哈希 | 结果与证据 | 遗留风险 / 下一步 | 已同步给对方（是/否） |
|----------|--------|------------------|------------------------------|------------|--------------------|------------------------|
| 2027-01-01 15:35 | ______ | v1.0.47（build 58）：**关闭 iOS 27 系统连续 AF 跟踪** —— 继续修「无主体对焦后约 2 秒画面抽动/闪烁」：移除 `continuousAutoFocusTrackingEnabled` KVC 开启与相关状态/分支，仅保留元数据检测 + 软件连续 AF 跟随 | `de89476` / tag `v1.0.47` / run `53107534672` success / IPA 18,335,894 B，SHA-256 `8e0836d567846744c67a26d00c1e4f5dbd3ad74f602acac2f1130a7357194177`，已替换 dist（1.0.47 (58)，二进制不含 continuousAutoFocusTrackingEnabled） | `CameraModel`：删除 `enableSystemAutoFocusTracking` / `systemTrackingActive` / `systemTrackingAcquired` 及 follow 系统跟踪分支 | 待真机：装 v1.0.47；无主体静态场景自动对焦后静止 ≥5 秒观察是否仍抽动/闪烁；若仍有请对照系统相机同场景并区分仅预览/成片也有 | 否 |
| 2027-01-01 15:04 | ______ | v1.0.46（build 57）：**关掉系统主体区域监控** —— 修「画面无主体、自动对焦对上约 2 秒后图像向上抽动一下」：`isSubjectAreaChangeMonitoringEnabled = true` 触发 iOS 自身 AF/AE 重置；改为显式 false 并移除观察者/处理函数/`restoreContinuousFocus` | `32e5ded` / tag `v1.0.46` / run `53104062101` success / IPA 18,337,469 B，SHA-256 `bf87bea162832e78bd5ed86401ad7941c62a4ba0cec07c17fb2da9a3ae1e6f32`，已替换 dist（1.0.46 (57)，二进制无 subjectAreaDidChange 符号） | `CameraModel.applyDeviceDefaults` 不再启用监控并强制 false；删除 `observeSubjectAreaChanges` / `subjectAreaDidChange` / `restoreContinuousFocus` 与 `subjectAreaToken` / `observedSubjectDeviceID` / `lastAutoRecenterAt`；保留 `recenterFocusAndExposure` 供 `resetFocusAndExposure` | 待真机：装 v1.0.46；静态无主体场景自动对焦后静止 ≥5 秒不再在 2 秒处向上抽动；点按对焦后同样不抽；主体跟踪无回归 | 否 |
| 2027-01-01 14:40 | ______ | v1.0.45（build 56）：**继续修对完焦抽动** —— 人脸/人体类别抖动加滞后（升级需连续 2 帧、降级需旧类 0.30 s 未出现）、iOS 27 系统跟踪已接管时不再推对焦点（KVC 检查 subjectAcquired）、锁定 seed 不再强制切连续 AF、软跟随死区 5%/中移 0.40 s/快移 0.16 s | `f7ec4f9` / tag `v1.0.45` / run `53101618536` success / IPA 18,340,947 B，SHA-256 `3ab509361f4e2e5182cb19829d2aad43e20fe26fcec73e9c39eacb05cf26a719`，已替换 dist（1.0.45 (56)） | `CameraModel`：kind 切换滞后（初始首帧、升级 2 连击、降级 old absent ≥0.30 s）；`systemTrackingAcquired(_:)`（selector `isContinuousAutoFocusTrackingSubjectAcquired` + KVC）；seed `moveFocusPoint(minimumShift: 0.05)` 不强制 continuous；follow 系统接管时仅 ≥18%/0.8 s 重设，否则 5% 死区 / 0.40 s / 0.16 s 且 `forceContinuous: true` | 待真机：装 v1.0.45；点按后静止 3 秒稳定无脉冲；人脸锁定不弹跳；自动对焦后静止不抽；若仍有请记录场景与延迟 | 否 |
| 2027-01-01 14:22 | ______ | v1.0.44（build 55）：**修对完焦画面抽搐** —— 去掉点按多余模式切换、取消定时切回连续 AF（改为锁定主体/场景变化时接管）、主体丢失不再弹回中心、锁定/跟随加入 5% / 4% 死区 | `8424b49` / tag `v1.0.44` / run `53099763613` success / IPA 18,339,212 B，SHA-256 `e9d761c13216ab1832a932330600cd351b7e974d373f62e8355ac36b529c77d1`，已替换 dist（1.0.44 (55)） | `CameraModel`：`focus(atDevicePoint:)` 不再连续↔单次回切；手动窗口到期只清 `manualWindowActive`；`moveFocusPoint` 新增 `forceContinuous`，锁定 seed 阈值 0.05；丢失释放不再 `moveFocusPoint(center)`；`subjectAreaDidChange` 仅 `restoreContinuousFocus`；跟随 4% 死区 / 0.30 s 中移 / 0.12 s 快移 | 待真机：装 v1.0.44；点按对焦后画面稳定无脉冲（特别是 2.5 s 后）；主体锁定静止画面不抽；主体离开无弹回中心拉焦 | 否 |
| 2027-01-01 14:15 | ______ | v1.0.43（build 54）：**跟踪提速** —— 修「主体快速移动跟不上、锁定切换太慢」：自适应跟随（位移 ≥8% 时 0.10 s 推一次）、锁定切换即时（人优先，旧主体消失即切）、丢失保持 0.7→0.45 s、手点窗口 4→2.5 s、框平滑 0.45→0.7、检测节流 70→50 ms | `d12375b` / tag `v1.0.43` / run `53099082061` success / IPA 18,340,470 B，SHA-256 `a5682ba7fc6888268dbfecb150d789ad56fa128d5540f7becffdce4e34b90d88`，已替换 dist（1.0.43 (54)） | `CameraModel`：follow 自适应 `minMove`/`minInterval`（0.08 位移 → 2%/0.10 s；否则 3%/0.20 s）、kind 切换优先级 + previousGone 即时判定、`manualFocusWindow=2.5`、`subjectDropoutHold=0.45`、`smoothedRect` a=0.7、metadata 节流 0.05 s | 待真机：装 v1.0.43；主体快移时锁定框与对焦跟手、人进入即切脸、离开约 0.45 s 释放、点按后 2.5 s 恢复跟踪、静止不抖 | 否 |
| 2027-01-01 14:07 | ______ | v1.0.42（build 53）：**对焦平滑化** —— 修「对焦不丝滑、卡顿明显、反应较慢」：跟随改为连续 AF 微调焦点（不再切单次扫描）、位移/间隔阈值放粗；场景变化通知限流 1.5 s 且锁定/手点期间忽略；检测帧节流 ~14 Hz、锁定框发布 ~20 Hz；手动 4 s 窗口结束后恢复连续 AF；快门等待对焦改为异步 ≤0.3 s 不阻塞会话队列 | `dc0b5fa` / tag `v1.0.42` / run `53098276819` success / IPA 18,340,300 B，SHA-256 `c3e9a2d393c0ca611d7b4f754c553231f573bba9ca3336235fa644999f8a4818`，已替换 dist（1.0.42 (53)；App 与 appex 均含 captureWhenFocusSettled / moveFocusPoint / restoreContinuousFocus / lastMetadataDispatchAt） | `CameraModel`：`moveFocusPoint`（连续 AF、minimumShift 3%、无 autoFocus 重扫）、`restoreContinuousFocus`、`manualWindowActive`、`subjectAreaDidChange` 限流（1.5 s / 锁定与手点跳过）、metadata 委托 70 ms 节流、`publishSubject` 50 ms 节流、`captureWhenFocusSettled` 异步替换 `waitForFocusSettle`（0.3 s 上限） | 待真机：装 v1.0.42；人/猫狗慢速移动时跟焦平滑不拉风箱、静止不微调；平移不再被拉回中心；点按 4 秒后恢复跟随；变焦/快门响应更跟手 | 否 |
| 2027-01-01 13:58 | ______ | v1.0.41（build 52）：**原生主体对焦锁定跟踪 + 对焦可靠性重做** —— 原生元数据检测 人脸/人体/猫狗（iOS 26+ 含猫狗头），优先级 脸 > 人体 > 猫狗，琥珀锁定框，iOS 27 系统连续 AF 跟踪（运行时 selector，兼容 iOS 26 SDK），旧系统软件跟随；场景变化监控 / 换镜头归中 / 前摄镜像修正 / 快门前对焦稳定 0.4s / 锁屏点按对焦 | `09de68a` / tag `v1.0.41` / run `53097346952` success / IPA 18,337,052 B，SHA-256 `94655d3fb7e3ec208ca55f24edde5783155b9b2f90c0a9ac5c8355d7a47c3f61`，已替换 dist（1.0.41 (52)；首次 run `53097197804` 因 `subjectAreaToken` 简写遮蔽编译失败，修正后成功） | `CameraModel` 新增 `AVCaptureMetadataOutput` + `processMetadata` 锁定/优先级/防抖/跟随/手动 4s 覆盖；`enableSystemAutoFocusTracking`（KVC + selector）；`isSubjectAreaChangeMonitoringEnabled` + subjectAreaDidChange 通知；`focus(atPreviewUnit:)`；`waitForFocusSettle`；`Shared/FocusSubject.swift`（FocusSubject / Readout / Overlay）；`CameraScreen` 与 `LockedCaptureView` 加锁定框、锁屏点按对焦 + LockedFocusReticle；防抖核查为默认已启用不改 | 待真机：装 v1.0.41；人/猫狗锁定框与跟随、脸优先、手点 4 秒优先；暗处/切换场景无需手点、快门前 ≤0.4s 等待、前摄点按正确、锁屏点按对焦；iOS 27 系统跟踪与旧系统回退 | 否 |
| 2027-01-01 13:34 | ______ | **真机验收通过（用户确认「OK，目前没发现问题」）**：v1.0.40 已删除 HDR 模式 —— 格式面板无 HDR 分区、徽标无 HDR 12、ProRAW / 标准与闪光灯正常、锁屏拍摄照旧、旧拍摄记录可打开 | v1.0.40 `619cd3e` / tag `v1.0.40` / run `53094087723` / IPA 18,291,473 B，SHA-256 `b33da9a3dff64c157c9fa0d95abc4fc68a23390750e85c257d151b887d5c6eb4` | HDR 链路自 v1.0.39（融合重做未达预期）→ v1.0.40（按用户要求整体移除）闭环；静态门禁与解包核对均通过，无 HDR 符号残留 | 已同步（用户确认） |
| 2027-01-01 13:27 | ______ | v1.0.40（build 51）：**删除 HDR 模式**（用户：「HDR 模式删除吧，胶片套 HDR 多余了」）—— 整条 HDR 链路移除：HDRFusion.swift / bracket 拍摄 / 融合核 / 格式面板 HDR 分区 / 锁屏偏好字段 / 归档 usedHDR | `619cd3e` / tag `v1.0.40` / run `53094087723` success / IPA 18,291,473 B，SHA-256 `b33da9a3dff64c157c9fa0d95abc4fc68a23390750e85c257d151b887d5c6eb4`，已替换 dist（1.0.40 (51)；App 与 appex 二进制均不含 hdrFuse/hdrDetail/HDRFusion 字符串，IPA 无 HDRFusion；扩展共享源 21→20） | CameraModel 删 captureHDRBracket/developBracketCapture/hdrMegapixels/setFlash/usedHDR；CaptureProcessor 删 BracketCaptureProcessor/developBracket/HDR 错误枚举/useHDR/Outcome.usedHDR；RenderService 删 fuseHDR+hdrContext；CameraScreen 删全部 HDR UI 与请求分支；RollArchive.Entry 删 usedHDR（旧 JSON 多余 key 忽略）；Shared/LumaFilmCapturePreferences 删 hdrEnabled；README/INSTALL 清理 HDR | 待真机：iloader 覆盖装 v1.0.40；格式面板无 HDR 分区、徽标无 HDR 12；之前开过 HDR 的机器直接单帧拍摄、闪光可用；旧拍摄记录仍可打开 | 否 |
| 2027-01-01 13:13 | ______ | v1.0.39（build 50）：**HDR 融合重做** —— 修「没有 HDR 效果 + 雾蒙蒙」：旧融合核归一化后≈基准帧 + 暗部 pow(0.94) 抬灰 + 削波高光压平灰（0.96）；改为信任度加权（−2EV 保高光 / +2EV 补暗部 / 基准中间 / 运动块退回基准）+ 锚定 0 的平滑有理色调映射（0.78~0.95 高光滚降）+ 小半径局部对比 | `b6693c2` / tag `v1.0.39` / run `53092740992` success / IPA 18,343,708 B，SHA-256 `af0af508a7b217aaa2cf64e2fe34b115b3486f6efc5dbd94b32dd2a7683da4d3`，已替换 dist（1.0.39 (50)；App 与 appex 二进制均含新 kernel 字符串） | `HDRFusion.fuseKernel` 重写（alpha 门控对齐帧边缘、置信度权重、`(h+4.1h²)/(1+1.36h+4.18h²)` 色调映射、全削波回退 a*4）；新增 `detailKernel` + `localContrast()`（0.8% 半径 unsharp 0.15）；`build/hdr_sim.py` 离线合成三帧模拟对比基准/旧/新（旧核墙面 +6、暗块 +3.6、天空 236→224 平灰；新核天空渐变恢复、中段 144→160、暗块不退灰） | 待真机：iloader 覆盖装 v1.0.39；HDR 开 → 拍亮暗反差场景，高光有渐变不死白/不发灰、暗部更亮不灰、与关 HDR 对比明显；移动物体无重影、边缘无暗晕；保留原片仍为 0 EV 基准帧 | 否 |
| 2027-01-01 13:05 | ______ | **真机验收通过（用户确认「可以了」）**：v1.0.38 锁屏拍摄界面已按 App 相机页重做（跟随暗房 / 米白主题、圆角取景框、玻璃胶囊、强度面板、圆形变焦档、App 同款快门行、会话相册新样式），锁屏拍摄与解锁进 App 正常 | v1.0.38 `0c5ecf5` / tag `v1.0.38` / IPA 18,341,857 B，SHA-256 `50191c1ea16ac35da356d01458f56e8e13790ecaae0c52beb2f02033339c5597` | 锁屏 Camera Control 链路自 v1.0.33（列表可见）→ v1.0.35（硬件快门）→ v1.0.36（锁屏免解锁拍摄）→ v1.0.37（会话相册 + 常用控件）→ v1.0.38（界面与 App 统一）闭环 | 已同步（用户确认） |
| 2027-01-01 12:48 | ______ | v1.0.38（build 49）：**锁屏拍摄界面按 App 相机页重做** —— 跟随 App 暗房 / 米白主题（`LumaFilmCaptureContext.theme` + `preferredColorScheme` + `Palette`），圆角取景框、玻璃胶囊、胶片条、EV 滑杆、风格强度面板、圆形变焦档（含拖动微调）、App 同款快门行、会话相册按「成片」复核页重排 | `0c5ecf5` / tag `v1.0.38` / run `53090164085` success / IPA 18,341,857 B，SHA-256 `50191c1ea16ac35da356d01458f56e8e13790ecaae0c52beb2f02033339c5597`，已替换 dist（1.0.38 (49)，appex 二进制 2,408,880 B，13 LUT + manifest + metallib） | `LockedCaptureView` 重写为 App `CameraScreen` 布局（`Palette` token + `glassPill`/`glassCircle`/`glassRoundedRect`/`solidPill`、`LockedZoomBar` 圆形档位 + `LockedZoomScale` 对数拖动、`intensityOverlay` 风格强度卡走 App 同款）；`LockedSessionGallery` 改 App「成片」复核页风格；`Shared/LumaFilmCaptureContext.theme`；`AppModel.theme.didSet` + `syncLockedCaptureContext()` 写 theme | 待真机：iloader 覆盖装 v1.0.38；锁屏界面应为 App 相机页风格并跟随主题（先打开一次 App 同步）；检查强度面板 / 胶片条 / EV / 闪光灯 / 定时 / 画幅 / 圆形变焦与拖动 / 缩略图进相册；无回归 | 否 |
| 2027-01-01 12:25 | ______ | v1.0.37（build 48）：锁屏拍摄补 **本次会话相册**（左下角缩略图 → 全屏左右滑动/双指缩放，仅本次会话）与 **常用控件**（闪光灯、EV ±、3/10 秒定时、变焦档位+双指、前后摄、切胶片+强度、片边画幅 135/120） | `8288e8a` / tag `v1.0.37` / run `53087614670` success / IPA 18,247,499 B，SHA-256 `7302de9e7d3583a0c9ea41ff111c7cc5d1190d8010ad7c1549472fda3736db4d`，已替换 dist（1.0.37 (48)，appex 二进制 1,937,024 B 含 LockedSessionGallery / LockedZoomScrollView / LockedZoomBar / LockedShotThumbnail，13 LUT + manifest + metallib） | 新增 `LockedSessionGallery.swift`（RollArchive 禁网读本次成片、ZoomScrollView 移植、TabView 分页、计数/关闭/解锁按钮）；`LockedCaptureView` 重写：lookPanel（胶片 chips + 强度滑杆，逻辑同 App `cameraLook`）、toolRow（闪光灯 / EV / 定时 / 画幅）、LockedZoomBar（ObservedObject zoomReadout）、预览双指缩放、左下缩略图→相册、shutter() 统一屏幕/硬件/定时/取消；锁屏内改胶片等仅本次会话有效 | 待真机：锁屏拍后左下缩略图→相册滑动/缩放；胶片面板切换与强度实时生效；闪光灯/EV/定时/画幅/变焦/前后摄；退出扩展再进记录清空、相册照片仍在；无回归 | 否 |
| 2027-01-01 11:45 | ______ | v1.0.36（build 47）：**锁屏免解锁拍摄** —— Locked Camera Capture 扩展成为完整拍摄界面（实时胶片预览 + 屏幕/硬件快门 + 直接存相册，右上角按钮才面容 ID 解锁进 App）；App 经 `CameraCaptureIntent` appContext 同步当前 look 与拍摄偏好 | `2dfdad4` / tag `v1.0.36` / run `53083241592` success / IPA 18,136,015 B，SHA-256 `d62164ea5d3de4e48052045cce7c0f43fd53bc4ae5d2c6fb17456a1af2adb674`，已替换 dist（1.0.36 (47)，appex 含 13 LUT + LUTManifest + metallib + Metadata.appintents） | 新增 `LockedCaptureView`（复用 `CameraModel`/`PreviewFrameStore`/`CameraPreviewView`/`RenderPipeline`/`PhotoExporter`，`.onCameraCaptureEvent` 硬件快门、`openApplication` 进 App）；`AppModel.syncLockedCaptureContext()` + `LumaFilmCapturePreferences/Context`；生成器支持 `CAPTURE_SHARED_APP_SOURCES`（21 文件双目标）、扩展资源（LUTManifest + LUTs）、`CAPTURE_EXTENSION` 门控（LibRaw 返回 nil、ColorSpaceSetting 跳过 UIApplication）；verify/CI 校验资源与编译成员 | 待真机：iloader 覆盖装 v1.0.36；锁屏按 Camera Control 直接进取景可拍（屏幕快门 / 硬件键 / 音量键），成片按当前胶片+片边+ProRAW/HDR 设置入相册；右上角 LumaFilm 才要求解锁；连续拍多张、前后摄切换正常；解锁路径同 v1.0.35 | 否 |
| 2027-01-01 01:32 | ______ | v1.0.35（build 46，含 v1.0.34 内容）：**Camera Control 硬件快门 + 启动落点** —— 修「按键能启动 App 但没法拍照」；并修正 v1.0.34 的 `LockedCameraCapture` 强链接（iOS 17 启动会崩）为弱链接 | `3081b87` / tag `v1.0.35` / run `53007633712` success / IPA 9,877,640 B，SHA-256 `ad6aa812a60838f72c58c969546d037bd158c447df1ee487cdbf3014617df641`，已替换 dist（1.0.35 (46)；v1.0.34 `57174c0`/run `53006791974` 9,877,555 B `4be22543…` 被取代） | `CameraScreen` 挂 iOS 18+ `.onCameraCaptureEvent`（`phase == .ended` → 与屏幕快门同一 `capture()` 路径，roll/配方面板与曝光中不误触；音量键同效）；`LumaFilmCaptureIntent.perform()` 写 `camera.pendingCameraControlLaunch` + post 通知；`AppModel.handleCameraControlLaunch/consumeCameraControlLaunch`；`RootView` onAppear/active/通知消费 + `onContinueUserActivity(NSUserActivityTypeLockedCameraCapture)`；`OTHER_LDFLAGS=-weak_framework LockedCameraCapture`（产物 `LC_LOAD_WEAK_DYLIB`） | 待真机：iloader 覆盖安装 v1.0.35；按键启动后取景页全按 Camera Control 能拍照并冲洗；操作按钮/音量键同效；热启动自动回相机页；iOS 17 设备正常启动 | 否 |
| 2027-01-01 01:12 | ______ | v1.0.33（build 44）：**补 `CameraCaptureIntent`** —— 修「设置 → 相机 → 相机控制 → 启动相机」列表不显示 LumaFilm（v1.0.32 只有拍摄扩展、没有 App Intents，列表由 `CameraCaptureIntent` 元数据生成） | `359c126` / tag `v1.0.33` / run `53005186958` success（首次 `53002830301` 排队 15 分钟被取消）/ IPA 9,864,490 B，SHA-256 `5181d33818e47c97cd684a0b5235e5c7525225a48444b444291bc2125e06f3b1`，已替换 dist（1.0.33 (44)，含 `Metadata.appintents` 且 `systemProtocols = com.apple.link.systemProtocol.CameraCapture`） | 新增 `Shared/LumaFilmCaptureIntent.swift`（`CameraCaptureIntent` + `LumaFilmCaptureContext`，iOS 18+ gated，主 App 与扩展双目标编译）；`gen_xcodeproj.py` 支持 `Shared/`；CI 打包前校验 `Metadata.appintents` + 意图名；verify/syntax 纳入 Shared | 待真机：iloader 覆盖安装 v1.0.33；打开一次 App 后 设置 → 相机 → 相机控制 → 启动相机 应出现 LumaFilm（未出现退出设置重开/重启手机）；解锁按 Camera Control 直接进 LumaFilm 取景，锁屏按先认证再由扩展跳入 | 否 |
| 2027-01-01 00:37 | ______ | v1.0.32（build 43）：新增 **Locked Camera Capture 扩展**（`LumaFilmCapture`，`com.apple.securecapture`，内嵌 `Extensions/LumaFilmCapture.appex`），使 LumaFilm 可出现在 设置 → 相机 → 相机控制 → 启动相机 列表并由 Camera Control 快速启动（扩展实时预览 + 自动 `openApplication` 进入主 App） | `47b9a25` / tag `v1.0.32` / run `52999069589` success / IPA 9,847,739 B，SHA-256 `22cc753cd3a0767d84342213fe557e5604f02aed16713396db1b29b9329652a6`，已替换 dist（1.0.32 (43)，含 Extensions/LumaFilmCapture.appex、13 LUT、metallib） | 新目标 `LumaFilmCapture`（extensionkit-extension，iOS 18+，bundle id com.lumafilm.app.capture）；`gen_xcodeproj.py` 生成目标 / 嵌入阶段（dstSubfolderSpec 16）/ 依赖；CI 先 ad-hoc 签 appex 再签 App；verify/syntax 纳入扩展源码 | 待真机：iloader 覆盖安装带扩展的包是否成功签名；设置 → 相机控制 → 启动相机 是否出现 LumaFilm；按 Camera Control 是否快速进入 LumaFilm（锁屏需认证）；未出现时重启设置/手机再试 | 否 |
| 2027-01-01 00:11 | ______ | v1.0.31（build 42）：修拍摄记录详情缩放初始比例（原 1:1 像素只露一角 → 现按 fit 整幅显示、双指可到 1:1、双击切换）；删除胶片条右侧多余的片边胶囊按钮（格式面板已有片边分区） | `26d64dc` / tag `v1.0.31` / run `52995891503` success / IPA 9,808,184 B，SHA-256 `cf68324644229e40747f546d5fee3fab301bf0a6907412e5a3ae5f6013aa417c`，已替换 dist（1.0.31 (42)，含 ZoomScrollView / fittedBoundsSize，无 filmEdgeChip） | `ZoomScrollView`：存未变换 `imageSize`，`hasFitted`/`fittedBoundsSize`，换图或 bounds 变化强制 `zoomScale = fit`；`setImage` 重置 transform；居中按 `imageSize*zoomScale`。`CameraScreen.controls` 移除 `filmEdgeChip` | 待真机：详情整幅按比例显示、缩放正常；相机页胶片条右侧无片边按钮；格式面板片边开关照常 | 否 |
| 2026-12-31 23:54 | ______ | v1.0.30（build 41）：**新片边样式**（黑底 + 橙色竖排边字 / 当前帧号 + 下一帧号 / 左双三角 + `⊢` 标记，135·120，默认开启、胶片条右侧常驻开关）；**拍摄记录改以系统相册为源**（只存成片 `localIdentifier`，网格/详情/Pinch 缩放均走 PhotoKit，`isNetworkAccessAllowed=false`，相册删图记录同步消失，App 绝不删相册资产）；含 v1.0.28/29 初版片边与留边收窄 | `4596e77` / tag `v1.0.30` / run `52989443236`（attempt 3 success；attempt 1/2 macOS runner 排队 15 分钟被取消）/ IPA 9,819,274 B，SHA-256 `933066a2f839095853f849d34f7ec996fb175e939cccefef8e87365e49f96009`，已替换 dist（1.0.30 (41)，含 FilmEdgeComposer / filmEdgeChip / assetIdentifier / pruneDeletedRollAssets / ZoomableImageView / PHPhotoLibraryChangeObserver） | 片边：`FilmEdgeComposer` 重写（品牌+胶片名两块、帧顶当前帧号 / 帧底下一帧号、左 28%/70% 双三角 + `⊢`、无齿孔无描边直角、`edgeBrand` 来自 `FilmLook.brand`）；`filmEdgeEnabled` 默认 true、胶片条行右侧 `filmEdgeChip`。roll：`savePairToPhotoLibrary` 返回成片资产 id；`RollArchive` 改 PhotoKit（`requestImage` / `requestFullImage` / `aliveAssetIDs`），删除 `write`/NSCache/`CapturedReview`；`CameraModel` 注册 `PHPhotoLibraryChangeObserver` + `pruneDeletedRollAssets`，`roll.json` 增 `assetIdentifier`（旧 `-thumb.jpg` 清理，旧沙盒记录兼容） | 待真机：片边默认开 / 开关切换、成片与 roll 均带片边；roll 小图清晰、点开双指缩放原图；相册删图后记录消失；iCloud 优化存储下读本地版本；旧记录兼容；48MP 冲洗时间略增属预期 | 否 |
| 2026-12-31 22:16 | ______ | v1.0.27（build 38）：**48 MP 模式**（选 48 MP 切物理主摄 / 主摄数码变焦，选回 12/24 切回虚拟多摄）、**拍照提速**（12MP 标准 `.speed`、12MP/48MP ProRAW `.balanced`、仅 24MP `.quality`；响应式拍摄 + 快速拍摄优先；`didCapturePhotoFor` 即解锁快门；`setPreparedPhotoSettingsArray` 预分配）、**拍摄记录全幅成片**（600px 全幅预览、3:4 卡片、旧缩略图自动重建） | `16dbcfd` / tag `v1.0.27` / IPA 9,745,016 B，SHA-256 `a812519174f0bc4113a254683ea532b0e062a7933f8378a5e99833a2f2c88b36`，已替换 dist（1.0.27 (38)，含 setHighResolutionMode / preparePhotoCapture / offeredRawOptions / onCaptureStage / makeThumbnail） | 48MP 模式：`mainHighResOption` + `offeredRawOptions` + `setHighResolutionMode` + `reconfigureBackLenses` + `physicalMainLens`/`digitalZoomStops`；提速：`prioritization(for:raw:)`、`isResponsiveCaptureEnabled`、`isFastCapturePrioritizationEnabled`、`onCaptureStage`、`preparePhotoCapture`；roll：`RollArchive.makeThumbnail`（长边 600 全幅）、`RollCell` 3:4 `scaledToFit`、旧缩略图重建 | 待真机：48 MP 可选并实出 48 MP（ProRAW 12/48 快、24 融合仍慢属预期）；切 12/24 回虚拟多摄变焦正常；48MP 模式下变焦 1/2/4/8× 数字变焦；拍摄记录显示整幅成片；回归主题/变焦/HDR/前后摄 | 否 |\n| 2026-12-31 21:44 | ______ | **紧急修复 v1.0.25 启动闪退**（崩溃日志 `LumaFilm-2026-12-31-212414.ips`：`-[AVCapturePhotoOutput setMaxPhotoDimensions:]` 抛 NSException，`CameraModel.configureSession()`）；v1.0.26（build 37） | `1a4796c` / tag `v1.0.26` / run `52973506317` success / IPA 9,732,393 B，SHA-256 `e2ed4c0fd23a87f0cbd6301469b45b0b90c45598973229dccd48805d3ffe7783`，已替换 dist（1.0.26 (37)，含 clampedPhotoOutputMaxDimensions / RollArchive / CaptureRollSheet / AppTheme / virtualLenses / CPUColorLUT） | 根因：v1.0.25 把物理主摄的 48 MP 桶（8064×6048）写进 `photoOutput.maxPhotoDimensions`，但会话输入是虚拟多摄，`activeFormat` 只支持到 24 MP → setter 抛异常。修复：`captureSpec()` 回到 `activeDevice.activeFormat` 档位；新增 `activeSupportedDimensions()` / `clampedPhotoOutputMaxDimensions(_:)`，`usableDimension`、`configureSession`、`apply/syncPhotoOutputMaxDimensions` 全部夹取；删物理镜头分辨率查询。48 MP 与无缝变焦在 AVFoundation 下二选一，当前保无缝变焦（最高 24 MP） | 待真机：覆盖安装 v1.0.26 正常启动（不再闪退）；其余 v1.0.25 功能（米白主题、拍摄记录、拍照提速、玻璃按钮、变焦）照常；格式面板 48 MP 不可选属预期；是否要做「48MP 模式（切物理主摄）」待用户决定 | 否 |\n| 2026-12-31 21:20 | ______ | v1.0.25（build 36）：**米白主题**（设置 → 外观，logo 色板）、**拍摄记录 roll**（快门左下角两列网格，只收成片，冲洗中占位，重启保留 60 条）、**拍照等待缩短**（帧到位即解锁快门 + 后台串行冲洗 + 相册单次提交）、**ProRAW 48MP 恢复**（按物理镜头校验、不支持降级）、玻璃按钮去 `interactive()` + 整块 `contentShape`、胶片条纯文字液态玻璃 | `7b38d9a` / tag `v1.0.25` / run `52971616245` success / IPA 9,730,940 B，SHA-256 `fca201b9f27635ca5bf3bd9116c2adf86388fd39c8b057abd209ad54bad1d2e0`，已替换 dist（1.0.25 (36)，含 RollArchive / CaptureRollSheet / AppTheme / virtualLenses / CPUColorLUT） | 主题：`AppTheme` + `ThemeColors` 动态色 + `Palette` 动态 token（+`onAccent`/`canvas`/`finder*`）+ `ThemeChrome`；`AppModel.theme`=`ui.theme`；`LumaFilmApp` 按主题设 `preferredColorScheme`；Info.plist 去掉 `UIUserInterfaceStyle`/`UIStatusBarStyle`；LaunchBackground 双色。拍照：`isCapturing` 帧到位即 false、`enqueueDevelop` 串行链、`isDeveloping`、`savePairToPhotoLibrary`。roll：`RollArchive`（`<id>.jpg` 1600 + thumb 150 + roll.json，60 条） | 待真机：米白/暗房切换与重启保持、全站可读性；玻璃按钮一击即中；48MP 在虚拟设备下能否实出（失败回报错文字）；连按快门不停顿；拍摄记录占位→成片、分享、不含原片；胶片条文字胶囊；变焦/HDR/帧率回归 | 否 |
| 2026-12-31 20:45 | ______ | v1.0.24（build 35）体验与性能批次：CPU LUT 单次 render-to-bitmap、HDR 分块运动掩码、切镜头 session 合并、取景框去玻璃 + 圆形变焦条 + 按钮点击区、**后摄虚拟多摄（单设备、变焦走 videoZoomFactor）** | `3d2933d` / tag `v1.0.24` / IPA 9,644,001 B，SHA-256 `851ce38771317cd6769e959936fc2cd4d3f658cfa6b51f983433fe3da7bbd50b`，已替换 dist（1.0.24 (35)，含 virtualLenses/lumaAddGlow/CPUColorLUT/localMotionMask） | 虚拟多摄：`discoverLenses(.back)` 优先 `.builtInTripleCamera`→`.builtInDualWideCamera`→`.builtInDualCamera`→`.builtInWideAngleCamera`，挡位共用 device；`applyZoom` 同 device 只设 videoZoomFactor（不再换 input），`baseDisplayZoom`/`rawZoom`/`cappedStops` 换算；前后摄才换 input。回滚点 `1c23165` | 待真机：0.5×↔长焦无缝变焦；ProRAW/48MP/闪光/HDR、对焦、EV 在虚拟设备下是否正常；HDR 运动重影；取景帧率 | 否 |
| 2026-12-31 20:15 | ______ | **真机验收通过（用户确认「OK 了」）**：v1.0.23 套胶片显示正常、室内曝光正常、0% 为原片、强度逐级生效；「胶片发黑」问题自 v1.0.10 起累计 14 版后闭环 | v1.0.23 `9e18562` / IPA 9,639,130 B，SHA-256 `41f09f00…1513db` | 最终根因链：① `CubeLUT` 数据行 3 列被当 4 列解析（LUT 从未加载，v1.0.2–17）；② 解析修好后 CPU 查表混合漏 ×255（100% 全黑）；③ 0% 也黑 = 选胶片自动带的 grain/halation/vignette + 迁移未写回；④ 印相 LUT 提亮中间灰≈1 档 → `filmExposureBias = -0.9` 移入 `applyLUT`；⑤ 同 look 点击重置强度、halation `CIAdditionCompositing` 语义等一并加固 | 遗留（非阻塞）：不同胶片的提亮斜率可能不同（可按 look 单独调 `defaultExposure`）；CPU 查表在取景每帧一次读回可能掉帧（确认后再优化 / 把 Metal 通道修好加回）；取景硬编码 sRGB 标签（以后开广色域需读 `CVImageBufferGetColorSpace`）；HDR 重影、镜头切换延迟等 | 是 |
| 2026-12-31 20:15 | ______ | 修正 v1.0.22 副作用（−0.9 EV 写进曝光滑块会让 0% 不再等于原片）→ 偏置移入 `applyLUT`，仅作用于有 LUT 且强度>0 的路径；撤销迁移 `develop.filmExposureBiasV1023`；v1.0.23（build 34） | `9e18562` / run `52960973418` success / IPA 9,639,130 B，SHA-256 `41f09f00186117a529fc0fc835b5c371ccd69e92645d13edaf1933491c1513db` | 改动：`applyLUT` 内 `CIExposureAdjust(-0.9)` 前置；`cameraDefault.exposure` 回 0、`cameraLook` 回 `look.defaultExposure`；迁移把 v1.0.22 写入的 −0.9 撤销（±0.06 内才动）；自检 50/100% 抵消偏置保持 101·193·214 | 待真机：套胶片室内曝光正常（不需手动 −1 EV）、0% = 原片不偏暗、强度逐级变化；其他胶片若仍偏亮/偏暗可按 look 单独调 `defaultExposure` | 否 |
| 2026-12-31 20:05 | ______ | **真机通过**（v1.0.21 可正常显示）→ 反馈套胶片室内过曝约 +1 EV，EV −0.8~−1 正常；v1.0.22 给所有胶片默认曝光 −0.9 EV（`filmExposureBias`，含一次性迁移） | `cff7cc7` / IPA 9,638,393 B，SHA-256 `63b372d59bff58f1ac6859f81d2856e4438b3612e56da3388cd023706c0732cd` | 根因：spektrafilm 印相 LUT 把中间灰提亮（Portra 400 128→≈193，约一档），原 `cameraDefault` 还带 +0.1 EV。改动：`LookSettings.filmExposureBias = -0.9`、`cameraDefault.exposure`、`cameraLook` 新胶片 `defaultExposure + bias`、迁移 `develop.filmExposureBiasV1022`（exposure ≥ −0.05 才改，改后写回磁盘）；自检不变 | 待真机：套 Portra 400 室内曝光应正常（不再需要手动 −1 EV），选胶片后曝光滑块起始 −0.9 可继续微调 | 否 |
| 2026-12-31 19:50 | ______ | 修复 CubeLUT 解析后的连锁问题（v1.0.19 ×255 量纲 → 100% 全黑；v1.0.20 默认关 grain/halation/vignette；v1.0.21 四个子智能体并行审查后的迁移/强度/halation 加法/domain 重采样/自检修正） | v1.0.19 `89ba6f9` 9,638,328 B `32d37008…`；v1.0.20 `1bae7bd` 9,638,236 B `3e0d9023…`；v1.0.21 `0373564` 9,638,810 B `8853e6fcd844df32758b7843fae4050c589c3e12cbf93dde3651157298b65da8`（已替换 dist，解包核对 1.0.21 (32)、含 CPUColorLUT / lumaAddGlow / filmTextureOffV1020b） | 根因链：① `.cube` 数据行 3 列→4 列解析错，LUT 从未加载（v1.0.2–17）；② 修好后 CPU 查表 mix 漏 ×255，100% 全黑；③ 0% 也黑 = 选胶片自动带的 grain/halation/vignette（+旧持久化值写回失败导致迁移无效）；④ 点同一条胶片会把强度重置为 100%；⑤ halation 依赖 `CIAdditionCompositing` alpha 语义改为显式 kernel 相加 | 待真机 v1.0.21：设置自检 `cube=33³ 表红值 101·193·214`；套 Portra 400 取景/成片提亮发灰；0% 原片 / 50% 中间 / 100% 正确；强度逐级变化；点同胶片不重置强度 | 否 |
| 2026-12-31 19:35 | ______ | **根因确认**（诊断版 `cube=未解析`）：`CubeLUT` 用 4-token 的 `vector()` 去解析 3 列的 `.cube` 数据行（`R G B`），第一行就 `invalidRow` → `cube(for:)` 永远 nil → **v1.0.2 起所有胶片 LUT 从未生效**；修复并发布 v1.0.18（build 29） | `9ba1ca7` / run `52955233002`（macos-26，success）/ IPA 9,637,500 B，SHA-256 `7e76ee252d5c0f238cdd165b32f7d25d2305c93f856d30cefe32dba29a4f5baf`，已替换 `dist/LumaFilm.ipa` 并解包核对 1.0.18 (29)、含 `CPUColorLUT` 与「CPU sRGB 三线性查表」、13 枚 LUT、`LUTManifest.json`、`default.metallib` | 改动：① `CubeLUT` 数据行按 3 列解析（`tokens[0...2]`），`DOMAIN_MIN/MAX` 仍用 `vector()`；离线按修正算法复算 Portra 400 灰阶 64/128/192 红通道 = 101·193·214 ✓；② `RenderPipeline.applyLUT` 换成 `CPUColorLUT`：`createCGImage(colorSpace: sRGB)` 取 8-bit sRGB 字节 → CPU 逐像素三线性（红最快，与 Python 参考同算法）→ 按强度 mix → sRGB `CGImage` → `CIImage`，不再用 `CIColorCube`/Metal/commandBuffer，失败时返回原图；③ `RenderService.srgbContext`；④ `AppModel` 0% 强度迁移只做一次；⑤ 设置页显示 CPU 通道与 `LUT 加载：…`；⑥ 过时注释修正。补充交接 §13 已记录 | 已发布 Releases v1.0.18；待 iloader 覆盖安装：设置 → 关于 `1.0.18 (29)`；设置 → 解码与色彩 `LUT 加载：portra400.cube: loaded 33³`、自检 `cube=33³ 表红值 101·193·214`、`0%` = 原片 / `50%` 介于 / `100%` 提亮发灰；取景与成片套 Portra 400 后明显提亮发灰不再压黑发红；强度 0/25/50/75/100% 逐级变化；暗房点胶片即时生效。遗留：CPU 查表在取景每帧一次读回 + 全幅三线性，可能掉帧，确认画面正确后再优化 | 否 |
| 2026-12-31 16:00 | ______ | 真机反馈（v1.0.17 build 28）：仍不对 → **第 8 轮失败，停止盲改**；新增补充交接 `docs/HANDOFF-SUPPLEMENT-2026-12-31.md`（八轮假设账本、代码路径图、诊断判定树、新发现的强度迁移 bug） | 基线 `e0086f0` / v1.0.17 `26b0d6d` run `52926200227` / IPA 9,634,071 B，SHA-256 `e964c25a2ff41042d7dd0dfd7c89945309b10675cfebfc28bb04ce7547eef3a3` | 8 个版本（v1.0.10→v1.0.17）全部只在 LUT 域 / 工作空间 / LUT 通道上修，真机现象「没有任何变化」（成片 47.1% 纯 0、均值 40.6·34.3·31.5、max 157，对照 rawpy 底图均值 112·106·94）。关键线索：强度 0% 时 `applyLUT` 直接 `return image` 仍黑 ⇒ 黑不（只）由 LUT 造成；v1.0.17 恢复 `extendedLinearSRGB` 未获装机验证。本轮读代码新发现（未改代码）：① `AppModel.swift:66-68` 每次启动把持久化 <2% 强度改回 `defaultIntensity`（调 0% 退出重进即变回 100%，P1 独立修）；② `RenderPipeline` 顶部 / `ResolvedColorSpaces` / `makeContext` / `PreviewRenderer.context(for:)` 注释仍写「gamma 编码 sRGB 工作空间」，与代码相反会误导下一任；③ 取景路径跨 `PreviewRenderer` 与 `LUTRenderer` 两个 CIContext 共用同一 `MTLCommandBuffer`，未在设备验证；④ `LUTRenderer.isAvailable == false` 时回退 `CIColorCube`，在线性工作空间下恰好复现压黑发红——设备上是否真走了 Metal 通道从未证实；⑤ `pipelineSelfTestSummary` 走 `commandBuffer: nil` + CGImage 输入，与真实取景不同路 | 下一步（先取证、再改，一版只改一个变量）：向用户要 ① 设置 → 关于 版本号截图（确认 1.0.17 (28)）② 设置 → 解码与色彩：`胶片 LUT 通道：…`（必须「Metal 3D 纹理（正常）」）、`管线自检：64·128·192 / 101·193·214`、`取景帧原始均值 R·G·B` ③ 新成片 + 原图，并问是标准拍摄还是 ProRAW；按补充交接 §6.2 判定树分支定位 | 否 |
| 2026-12-31 15:40 | ______ | 真机反馈（v1.0.15 build 26）：仍不对；用户给出 IMG_0741.DNG / IMG_0742.PNG（取景）/ IMG_0743.JPG（成片） → 统计比对定位为「整条管线被 gamma 解码一次」，根因是 v1.0.11 起把 CIContext 工作空间设成非线性 `extendedSRGB`；v1.0.16 先把 Metal 着色器改为构建期编译 + rgba16Float + 引擎诊断，v1.0.17 恢复扩展线性 sRGB 工作空间并加管线自检 | 见下方发布记录 | 证据：把成片 JPG 与 rawpy 解码同一 DNG 的底图统计对照——成片均值 (40.6,34.3,31.5)、纯黑 47.1%、最大 157，与「0.62×线性(底图) 直接当 sRGB 显示、无 LUT」模型 (40.7,33.0,30.6)、最大 158.1 几乎完全一致；取景截图同样是解码一次的样子。根因：v1.0.11 把 `ColorSpaceResolver.workingSpace` 设为 gamma 编码的 `extendedSRGB`（为了让 CIColorCube 读到 sRGB 值）。Core Image 内部按线性处理，于是输入转换做了一次 decode、输出转换却当作已编码而跳过 encode → 每一帧都暗一档（压黑、偏暖），与 LUT、RAW 解码器、Metal 通道都无关——这也解释了 v1.0.12 离线解码正确却装机发黑。改动：① `workingSpace` 恢复 `extendedLinearSRGB`（标准 CI 工作空间），Metal LUT 通道各环节显式编码（前段图以 `colorSpace: sRGB` 渲染进纹理 = CI 负责编码，着色器在 sRGB 字节上查表，回读按 sRGB 标注，末段再编码回 sRGB/P3）；② v1.0.16：着色器移入 `Core/Render/LUTShaders.metal` 由 Xcode 编译进 `default.metallib`（语法错误会让 CI 失败而不是运行时静默回退），3D 纹理改 `rgba16Float`，`LUTRenderer.statusText` 暴露是否 Metal 可用；③ v1.0.17 新增 `RenderService.pipelineSelfTestSummary`（把灰阶 64/128/192 走真实管线，读数显示在设置页，期望 64·128·192 / 101·193·214）；④ 设置页新增「胶片 LUT 通道」「管线自检」两行诊断 | 已发布 Releases v1.0.17；待 iloader 覆盖安装验证：设置 → 关于 版本 1.0.17 (28)；设置 → 解码与色彩 三行诊断（LUT 通道= Metal 3D 纹理（正常）、管线自检= 64·128·192 / 101·193·214、取景帧均值）；取景 / 成片应明显提亮发灰（Portra 400 黑位≈13–17、白点≈215、暖光不发红），强度 0/25/50/75/100% 逐级可见变化，暗房点胶片条即时生效 | 否 |
| 2026-12-31 15:25 | ______ | 用户质疑：为什么一直在实时预览绕圈子、离线验证正确但装机不生效 → 停止在 Core Image `CIColorCube` 上打补丁，改为自写 Metal 3D 纹理查表通道（v1.0.15 / build 26） | `c51cedb` / run `52923933918`（macos-26，success；首次 run `52923752128` 因 `MTLTextureDescriptor` 无 `texture3DDescriptor` 工厂方法失败，改为手工设置 `textureType/.rgba32Float/width/height/depth`） / IPA 9,625,944 B，SHA-256 `8a4dbbe815a56d6cc8d5b71a9dc5d4e562f69f8058f8172a1d7b773ffdc7aa5a`，已替换 `dist/LumaFilm.ipa` 并解包核对 1.0.15 (26)、含 `LUTRenderer`/`lumaLUTFragment`、无 `LUTDomainProbe`、13 枚 LUT 哈希一致、含 LibRaw 0.21.4 与许可 | 结论：离线验证只证明了 LUT 数据与三线性数学没问题（Python 参考渲染），而 App 真实路径一直经过 `CIColorCube`，其色彩管理在设备上从未按预期给 sRGB 值；连续 7 版都只在改「怎么让 Core Image 吃对值」，属于在错误的层上修。改动：新增 `Core/Render/LUTRenderer.swift`（全屏片段着色器 + 3D LUT 纹理 + 硬件三线性 + 按 level 混合，前段图以 `colorSpace: sRGB` 渲染进 BGRA8 纹理确保字节是 sRGB 编码值，输出 sRGB 纹理回到后段图）；`RenderPipeline.applyLUT` 改调 `LUTRenderer.apply`（Metal 失败才回退 `CIColorCube`）；`process/processPreview/applyColor` 改收 `commandBuffer` 并于取景路径复用同一命令缓冲；`ResolvedCubes.cube(for:)` 回归原表；删除 `Core/Render/LUTDomain.swift`（探针 + 二次烘焙）与 `lutModel` 全链路参数；`AppModel` 去掉探针预热；设置页移除两行探测文本 | 已发布 Releases v1.0.15；待 iloader 覆盖安装验证：设置 → 关于 版本 1.0.15 (26)；取景窗套 Portra 400 / 160（100%）应整体提亮发灰（黑位约 13–17、白点约 215、暖光不过饱和发红）；强度 0% = 原片、25% ≈ 四分之一、逐级可见变化；暗房点下方胶片条即时出现风格；ProRAW 与标准成片同样明亮自然 | 否 |
| 2026-12-31 15:10 | ______ | 真机反馈（v1.0.13 build 24）：设置显示「胶片查表探测：sRGB 直通（无需校正）」「Portra 160 · 100%」，但实时预览仍黑、暗房一直显示原片无 LUT 效果；用户截图 `IMG_0732.PNG` / `IMG_0731.PNG` → 改为**真实立方体 + 分渲染路径**探针与适配（v1.0.14 / build 25） | `4683f4e` / run `52921248830`（macos-26，success；首次 run `52920996615` 因 `CIContext` 无 `render(_:to:bounds:colorSpace:)` 纯纹理重载失败，已改用 `render(_:to:commandBuffer:bounds:colorSpace:)` + `commit/waitUntilCompleted`） / IPA 9,633,691 B，SHA-256 `8bcd805a7303ebae2c09561f4b7f7d280540a8d65145366cdb0a1af64d4a8976`，已替换 `dist/LumaFilm.ipa` 并解包核对 1.0.14 (25)、13 枚 LUT 哈希一致、含 LibRaw 0.21.4 与许可 | 根因推断：① 2×2×2 合成探针或 `render(toBitmap:)` 路径的探测结果与真实渲染路径不一致（探针报 sRGB 直通但取景仍按线性查表）；不同 Core Image 渲染 API 对 `CIColorCube` 的色彩处理不相同。改动：`Core/Render/LUTDomain.swift` 重写——探针用真实 `portra400` 33³ 立方体（不可用才退回 2³ 半倍）驱动灰阶 64/128/192，四种模型预测红通道 101/68/15/169、无响应/其它归为 `unrecognized`（阈值 30）；分 `Path.still`（CGImage sRGB → `createCGImage`）与 `Path.preview`（CVPixelBuffer BGRA → `context.render(to: MTLTexture)` + `getBytes`）两次探测，各得模型；`detail(for:)` 附实测字节；`AdaptedCubeCache`（按 `CubeLUT.id`+模型，最多 6 份）替代 LUTLibrary 内缓存，`LUTLibrary.resolve` 回到原始表；`ResolvedCubes.cube(for:model:)` 默认 `stillModel`；`RenderPipeline.process(_:settings:cubes:lutModel:)` 新重载与 `processPreview(... maxDimension:lutModel:)`，`applyColor` 接收 `lutModel` 并在取 cube 时适配；`PreviewRenderer` 传 `previewModel`；`CubeLUT` 增加 `id` 字段；`PreviewFrameStore.submit` 每 24 帧采样 16×16 网格 BGRA 均值 `lastFrameMeanRGB()`，设置页取景器卡片显示「取景帧原始均值 R·G·B」；`AppModel.init` 同时预热 `stillModel` 与 `previewModel`；设置页两行探测文本 | 已发布 Releases v1.0.14；待 iloader 覆盖安装验证：设置 → 关于 版本 1.0.14 (25)；设置 → 解码与色彩 两条「胶片查表探测（成片/暗房）」「（取景）」文本与括号里的实测字节；设置 → 取景器「取景帧原始均值 R·G·B」；取景 100% 提亮（黑位≈13–17、白点≈215）、0% 原片、强度逐级变化、暗房选胶片可见风格变化、ProRAW/标准成片正常 | 否 |
| 2026-12-31 14:50 | ______ | 真机反馈（v1.0.12 build 23）：预览画面和拍摄的成片仍死黑 → 判定 Core Image 在设备上未按 gamma 工作空间执行 `CIColorCube`，改为启动探针实测查表域并自动重烘焙 LUT（v1.0.13 / build 24） | `b9d228d` / run `52918084728`（macos-26，success；首次 run `52917798455` 因 Windows/Linux 文件名排序差异（`LUTDomain.swift` vs `LookSettings.swift` 大小写）导致 pbxproj 校验失败，已给生成器加 `casefold()` 排序键） / IPA 9,626,772 B，SHA-256 `bc2d8fd432004488d346ae4671a3f76291fbde90adc6ca3df01b6a86ca5ca221`，已替换 `dist/LumaFilm.ipa` 并解包核对 1.0.13 (24)、含 `LUTDomainProbe`、13 枚 LUT 哈希一致、含 LibRaw 0.21.4 与许可 | 改动：① 新增 `Core/Render/LUTDomain.swift`：`LUTDomainModel`（sRGB/线性输入 × sRGB/线性输出 四种域）＋ `LUTDomainProbe`（用 2×2×2 半倍立方体渲染灰阶 64/128/224，与四种模型预测值 32·64·112 / 44·92·164 / 7·28·95 / 99·137·177 比对，取误差最小者；使用与取景/成片相同的 `RenderService` 上下文）＋ `CubeLUT.adapted(for:)`（按实测域重烘焙：线性输入模型重采样到 64³ 网格，线性输出模型先做 sRGB 解码；gamma-in/gamma-out 直接用原表）；② `CubeLUT` 新增 `init(size:title:table:)`；③ `LUTLibrary.resolve` 按 `(look id, model)` 缓存适配后的 cube（最多 4 份），取景/暗房/成片/导出全部走它；④ `AppModel.init` 启动时先跑探针；⑤ 设置页「解码与色彩」显示探测结果；⑥ `RenderService.decodeWithAppleRAW` 恢复 ProRAW 默认影调参数（去掉 boost/ltm/exposure 标定，保证 0% 成片=正常原图）；⑦ 版本 1.0.13 (24)；离线数值验证：四种模型下适配表重建误差 mean ≤ 2.1/255、max ≤ 13/255（仅极暗色） | 已发布 Releases v1.0.13；待 iloader 覆盖安装验证：设置 → 关于 版本显示 1.0.13 (24)、设置 → 解码与色彩 末尾「胶片查表探测：…」文本、取景 100% 整体提亮发灰（黑位≈13–17、白点≈215）、0% 等于原片、强度 0/25/50/75/100% 逐级变化、ProRAW 与标准成片均正常 | 否 |
| 2026-12-31 14:35 | ______ | 真机反馈（v1.0.11 build 22）：仍发黑无变化；用户提供原图 `IMG_0728.DNG`（iPhone 17 Pro 48MP ProRAW）与 App 成片 `IMG_0727.JPG`（6048×8064）→ 离线比对定位两处问题并修复（v1.0.12 / build 23） | `c9397aa` / run `52915418248`（macos-26，success，一次通过）/ IPA 9,617,520 B，SHA-256 `91118dfe964f621473fbb7350780573ec3e6c0bcb65bdefb524ca3e99d25605b`，已替换 `dist/LumaFilm.ipa` 并解包核对 1.0.12 (23)、13 枚 LUT 哈希一致、含 LibRaw 0.21.4 与许可 | 根因：① 把 App 成片 JPG 与 rawpy 解码同一 DNG 的底图逐像素比对，发现成片 47% 像素为纯 0（Portra LUT 输出最小约 13，说明拍摄时强度为 0% 未套 LUT），且成片 ≈ (0.62,0.54,0.52)×线性化(正确底图) —— 即 `CIRAWFilter` 输出的 ProRAW 线性光在 v1.0.11 的 gamma 编码 sRGB 工作空间里被当作已编码值直接显示，导致成片极暗发红；② 用户此前把强度拖到 0% 被持久化，重开 App 一直是「原片」状态；③ ProRAW 默认 `boostAmount=1 / localToneMapAmount=1` 预烘焙 S 曲线，叠胶片印相 LUT 会二次压黑（参考 ProRAW 胶片 LUT 标定：改 `0.35 / 0.50 / +0.35 EV` 可把死黑率降约 75%）。改动：`RenderService.decodeWithAppleRAW` 新增 `rawDisplayContext`（extendedLinearSRGB 工作 → sRGB 输出）把 RAW 线性输出编码为显示参考 sRGB（`.RGBA8` CGImage 打 sRGB 标签），并对 `isLocalToneMapSupported` 的 ProRAW 设 `boostAmount 0.35 / localToneMapAmount 0.5 / exposure 0.35`；`AppModel.init` 启动迁移：持久化强度 <2% 时恢复该胶片 `defaultIntensity`（0% 仅本次会话有效）；取景徽章强度 0% 时显示「（原片）」；版本 1.0.12 (23)。离线验证：`build/eval/fixed_base_vs_portra.jpg`（左 rawpy 底图、右 Portra 100%，均值 113→135）；rawpy 对该 DNG 解码 mean RGB (112,106,94) 正常曝光 | 已发布 Releases v1.0.12；待 iloader 覆盖安装验证：ProRAW 成片不再暗红（左=rawpy 底图、右=Portra 100% 参考图见 build/eval/fixed_base_vs_portra.jpg）、强度 0% 成片=正常曝光原图、100%=胶片观感、启动后强度不再是 0%（徽章显示 100% 或 0%（原片）提示）、强度面板 0/25/50/75/100% 可见变化 | 否 |
| 2026-12-31 14:10 | ______ | 真机反馈（v1.0.10 build 21）：Portra 400 暗光暖色仍死黑、强度 0/25/100% 无变化（截图：0% 徽章下仍是压黑暗红画面）→ 重写取景/成片 LUT 管线（v1.0.11 / build 22） | `6cbd626` / run `52912158609`（macos-26，success，一次通过）/ IPA 9,616,786 B，SHA-256 `f7d1effcdaddab84836fd7a7343e24cfa5cf3338563e15b841ce3a5335ce73a0`，已替换 `dist/LumaFilm.ipa` 并解包核对 1.0.11 (22)、13 枚 LUT 哈希一致、含 LibRaw 0.21.4 与 LIBRAW_LICENSE.txt | 根因与改动：① 所有 `CIContext` 的工作空间由「扩展线性 sRGB / Display P3」改为**固定的 gamma 编码 sRGB**（`ColorSpaceResolver.workingSpace = extendedSRGB`），`.cube` 按 sRGB→sRGB 烘焙，于是普通 `CIColorCube` 直接读到烘焙时的 sRGB 编码值、输出即显示参考值——删掉 v1.0.10 的自定义 `CIColorKernel` 编解码核、v1.0.9 的 `CILinearToSRGBToneCurve/CISRGBToneCurveToLinear`、P3 线性矩阵与 fallback 路径（多次真机仍压黑发红的共同原因是工作空间为线性光时 `CIColorCube` 被喂了线性值）；② 强度改为显式线性混合：`CIColorMatrix` 把查表结果 RGB×level、alpha=level（预乘）后 `CISourceOverCompositing` 叠回原画面（0%=逐像素原片、100%=完整风格、25%=四分之一），不再依赖过场 / 自定义核；③ 相机页新增 `.onChange(of: app.cameraSettings)` 兜底同步 `PreviewFrameStore`，确保强度滑块变化必定触发取景重绘；④ 色彩空间设置改为决定**成片 / 导出编码**（sRGB 或 Display P3，工作空间固定 sRGB，观感与 sRGB 模式一致）；`CIRAWFilter.outputColorSpace` 显式设 sRGB；HDR 融合改用独立的线性光上下文并把结果编码回 sRGB 再进主管线；⑤ 设置页文案、README 同步；版本 1.0.11 (22) | 已发布 Releases v1.0.11；待 iloader 覆盖安装验证：暗光暖色下 Portra 400 暗部不再压黑发红（暗部应提到约 sRGB 13–17 底灰、暖光不过饱和）、强度 0/25/50/75/100% 肉眼连续变化且 0% 等同原片、胶片条静态色板、HDR 开关、RAW 解码器与色彩空间（自动 / sRGB / Display P3 只影响成片与导出编码） | 否 |
| 2026-12-31 13:45 | ______ | 需求：设置里增加 RAW 解码器（自动 / LibRAW / Apple 解码）与色彩空间（自动 / sRGB / Display P3）；随后指示「改好之后就构建」→ 本地提交（v1.0.10 / build 21）并推送 main、打 `v1.0.10` tag 出 IPA | `3966e8d` / run `52909848292`（macos-26，success，首次构建即通过 LibRaw + ObjC++ 桥编译）/ IPA 9,617,959 B，SHA-256 `85ef5f5eff44cb7e0c14af90491fff0b99f3547c7f880d1e28b3924cec39c464` | 静态门禁全绿（30 个 Swift 文件 / 9965 行 / 0 语法问题 / 76 个 ObjC++/C++ 文件已入工程 / 工程同步）；改动：① 引入内置 LibRaw 0.21.4 源码（`LumaFilm/ThirdParty/LibRaw`，75 个 .cpp + libraw/internal 头，LGPL2.1/CDDL 双许可，许可文本 `Resources/Licenses/LIBRAW_LICENSE.txt` 与第三方声明同步），新增 ObjC++ 桥 `Core/Raw/LibRawBridge.h/.mm`（as-shot WB、sRGB 原色 + gamma、16 位 sRGB 位图）与桥接头 `LumaFilm-Bridging-Header.h`，`gen_xcodeproj.py` 支持 `.mm/.cpp` 入 Sources、bridging header 与 header search path、`LIBRAW_NOTHREADS=1`、gnu++17；② `RenderService.decode` 按设置分派 Apple `CIRAWFilter` / LibRaw 并互为回退（自动 = Apple 优先）；③ 色彩空间 `ColorSpaceResolver`：自动=屏幕 P3 支持则 P3 否则 sRGB，sRGB=扩展线性 sRGB 工作 + sRGB 输出，Display P3=扩展线性 P3 工作 + P3 输出；`RenderService` 按空间缓存 CIContext 与输出色域；`RenderPipeline.applyLUT` 在 P3 模式下用线性光 3×3 矩阵往返 sRGB 域查表；`PreviewRenderer` 取景仍固定 sRGB（Metal 层色彩空间），暗房预览 / 成片 / 导出按所选空间；缩略图缓存键加入色彩空间；④ 设置页新增「解码与色彩」卡（两组 PillButton + 说明 + 当前生效空间）；⑤ `AppModel.init` 主线程预备屏幕广色域能力；README、验收文档同步 | 已推送 main + `v1.0.10` tag，Release 已挂 `LumaFilm.ipa` 并替换 `dist/LumaFilm.ipa`（解包核对 1.0.10 (21)、13 枚 LUT 哈希一致、含 LibRaw 0.21.4 与 LIBRAW_LICENSE.txt、仅 `NSPhotoLibraryUsageDescription`）；待 iloader 覆盖安装验证：新设置两组选项切换与持久化、LibRaw 解码 ProRAW/导入 RAW 出图、sRGB 与 Display P3 成片观感与相册色彩标签、LUT 色彩与强度回归 | 否 |
| 2026-12-31 13:20 | ______ | 真机反馈（v1.0.9）：Portra 400 暗光暖色仍压黑发红、强度 0/25/100% 无变化、HDR 多帧无法关闭、胶片条缩略图发黑（要求关闭实时预览）→ 本地修复（v1.0.10 / build 20），**未推送、未构建** | 本地提交（待构建） | 静态门禁全绿（29 个 Swift 文件 / 9601 行 / 0 语法问题 / 工程同步）；根因与改动：① 色彩：`CILinearToSRGBToneCurve` / `CISRGBToneCurveToLinear` 是色彩空间转换滤镜，会被 Core Image 并入相邻滤镜的色彩管理而互相抵消，实测等价于对线性工作值查表（`cube(linear)` 数值与「压黑发红」截图吻合），现换成两个自定义 `CIColorKernel`（标准 IEC sRGB 编解码，同参考项目 SpektraCam `rawEncode/rawDecode`）夹住无色彩管理的 `CIColorCube`，并在解码核内按 `level` 线性光混合（0%=原片、25%=轻微、100%=完整），不再依赖 `CIColorMatrix`+`SourceOver` 混合；② 胶片条：按用户要求删除 `LiveLookStripStore` 实时缩略图（与取景器抢 GPU、整排发黑），改为静态色板缩略图，移除 `PreviewFrameStore.latestFrame`；③ HDR：格式面板的 HDR 两枚 chip 改为单个整行开关（点一下开 / 再点一下关），开启不再改写 `preferRAW`，ProRAW chip 在 HDR 开启时仍可点并按「关 HDR + 切回 RAW」处理；版本 1.0.10（20），README / 验收文档同步 | 待用户说「构建」后推 main 打 v1.0.10；真机验证暗光暖色 Portra 400 不再压黑发红、强度 0/25/50/75/100% 线性可见变化、HDR 可正常开关（含切回 ProRAW）、胶片条为正常色板、取景更流畅 | 否 |
| 2026-12-31 00:05 | ______ | 真机反馈（v1.0.8）：内置胶片色彩仍不对（暗部发红橙、整体压暗）→ 修复 LUT 色彩空间换算与强度混合并发布（v1.0.9 / build 19） | `8a0fcf7` / run `52787239295` attempt 2（macos-26，success；attempt 1 排队 15 分钟被取消后 rerun）/ IPA 9,283,029 B，SHA-256 `c22ab7167da3d9745652eddbc08073f8c0556e636d3f5ff6ec918005837f1c2c` | 静态门禁全绿（30 个 Swift 文件 / 9792 行 / 0 语法问题 / 工程同步）；根因：`RenderPipeline.applyLUT` 依赖 `CIColorCubeWithColorSpace(inputColorSpace: sRGB)` 做线性工作空间 → sRGB 转换，但设备上实际把**线性工作值**直接送入 cube、输出再按 sRGB 解码（数值模拟与截图完全吻合：暗部压黑约 2 档、暖光变橙红）；修复：显式 `CILinearToSRGBToneCurve` → `CIColorCube`（无色彩管理，读 sRGB 编码值）→ `CISRGBToneCurveToLinear`，强度混合由 `CIDissolveTransition` 改为 `CIColorMatrix` 缩放 + `CISourceOverCompositing` 线性混合；用桌面 LumaFilm素材 的 RW2（rawpy 解码）验证修复后 13 枚 LUT 颜色自然、各胶片有区分，并对比「错误路径」复现了截图中的压暗发红；README 管线说明同步更新 | 已推送 main + `v1.0.9` tag，Release 已挂 `LumaFilm.ipa` 并替换 `dist/LumaFilm.ipa`（解包核对 1.0.9 (19)、仅 `NSPhotoLibraryUsageDescription`）；待 iloader 覆盖安装：取景 / 胶片条缩略图 / 成片色彩是否自然、强度 0/25/50/75/100% 是否线性变化 | 否 |
| 2026-12-30 23:35 | ______ | 真机反馈：取景窗比之前小了、预览仍有掉帧卡顿、风格徽章百分比要可调 → 本地提交（v1.0.8 / build 18）并推送发布 | `677f98d` / run `52780969525`（macos-26，success）/ IPA 9,283,003 B，SHA-256 `6a9756e73219904504e9e084f190e47a6af7c4ca8528f805f5929f85fdbdb227` | 静态门禁全绿（30 个 Swift 文件 / 9769 行 / 0 语法问题 / 工程同步）；改动：① 取景窗偏小根因是横向 `ScrollView` 在 VStack 中贪婪占高——胶片条固定 80 pt 高并收紧 `controls` 间距，取景窗恢复 3:4 大尺寸；② 掉帧优化——取景视频输出改请求预览尺寸缓冲（`automaticallyConfiguresOutputBufferDimensions = false` + `deliversPreviewSizedOutputBuffers = true`，不改变照片输出分辨率）、预览缩放由 Lanczos 改双线性 `transformed` 且长边 1440→1280、胶片条每轮只把取景帧缩小一次成 168 px 小栅格（原来每个可见风格各自对 4K 源做一次 Lanczos）；③ 风格徽章可点，弹出 Liquid Glass 强度面板（滑块 / ±10% / 0,25,50,75,100% 快捷块），新增 `AppModel.setPrimaryIntensity`、`adjustPrimaryIntensity`，实时生效并持久化 | 已推送 main + `v1.0.8` tag，Release 已挂 `LumaFilm.ipa` 并替换 `dist/LumaFilm.ipa`（解包核对 1.0.8 (18)、13 枚重烘 LUT 哈希与清单一致、仅 `NSPhotoLibraryUsageDescription`）；待 iloader 覆盖安装：内置胶片色彩回归、取景窗尺寸、取景流畅度、强度面板交互 | 否 |
| 2026-12-30 23:10 | ______ | 真机反馈：内置胶片效果色彩都不对（整体发暗、发青、各胶片几乎无差别）→ 用上游/参考项目默认参数重烘 13 枚 LUT（v1.0.8 / build 17），**未推送、未构建** | 本地提交（待构建） | 静态门禁全绿（30 个 Swift 文件 / 9529 行 / 0 语法问题 / 工程同步）；根因：烘焙时手动把 `stops_above_midgray` 从上游默认 `auto`（sRGB 输入 = 4.0，增益 2.88）改成 2.47（原生线性锚点），又叠加 `defaultExposure` +0.10 / +0.25 EV，把 sRGB 画面阴影压进胶片趾部，导致整体暗、暗部发青、高光顶不到白；核对参考项目 SpektraCam 的 FilmPipeline / ColorPipeline 与上游 spektrafilm 在匹配参数下逐值一致，参考项目默认 `camera.auto_exposure` 为开、`print_exposure_compensation` / `normalize_print_exposure` 为开（后者与 LUT 模式归一化等价），颜色差异来自烘焙参数而非引擎；改法：`bake_looks.py` 不再传 `--stops`（用上游默认 4.0 / 增益 2.88），`look_catalog.py` 全部 `default_exposure=0`，用 spektrafilm LUT creator 重烘 13 枚 `.cube` 与 `LUTManifest.json`（stopsAboveMidgray=4.0、inputGain=2.88），重生成 `docs/preview.html` 与 42 张对比图；`verify_project.py` 期望 stops 改为 4.0 | 待用户说「构建」后推 main 打 v1.0.8；真机验证胶片条 / 取景 / 成片色彩明显不再发暗发青、各胶片有区分度 | 否 |
| 2026-12-30 21:52 | ______ | 真机反馈（v1.0.6）：格式选择栏没有用液态玻璃、底部预览很卡有延迟、镜头变焦切换卡；随后反馈 iPhone 17 Pro 前置成像仍被旋转 → 修复并发布（v1.0.7 / build 16） | `4251bef` / run `52765957360` attempt 3（macos-26，success；attempt 1/2 排队 15 分钟被取消）/ IPA 9,361,383 B，SHA-256 `438a5fe7595c838f2dd44abd369dadae1e0359f6ef4b7343d4e1f1aed9ebdbe6` | 静态门禁全绿（30 个 Swift 文件 / 9529 行 / 0 语法问题 / 工程同步）；改动：`CaptureFormatPanel` 浮层卡片与格式 / HDR / 分辨率 chip 改用 `glassRoundedRect`（iOS 26 Liquid Glass，选中琥珀着色、旧系统回退实心）；胶片条实时缩略图只渲染 `LazyHStack` 当前可见 chip、专用 Metal `CIContext` 单图集渲染一次读回（原来每轮 14 个风格逐个渲染、每个都经共享 `RenderService` 做 CGImage 往返读回、全部串行排队；现在缩略图基图直接取取景同一 `CVPixelBuffer` 的懒加载 CIImage、走与取景器完全一致的管线）、按 `PreviewFrameStore.generation` 跳过无新帧、250 ms 刷新；取景预览按 generation 跳过重复帧并改为 60 Hz 显示链路；变焦状态拆到独立 `ZoomReadout` + `CameraZoomBar`，捏合 / 拖动不再每帧重绘整屏；镜头切换复用缓存 `AVCaptureDeviceInput`、缓存 `availableStops` 与镜头列表、`currentStateSnapshot` 不再每次新建 DiscoverySession；**前置方向修复**：iPhone 17 Pro 的 Center Stage 前置传感器为竖向安装（旧机型为横向），`PreviewFrameStore` 改为按每帧 `CVPixelBuffer` 实际宽高判断方向——前摄竖向缓冲用 `.upMirrored`（仅镜像）、横向缓冲用 `.leftMirrored`，后摄横向 `.right`、竖向 `.up`；同步按原始缓冲形状设置照片连接角度（竖向传感器前置 ProRAW 用 0°，横向传感器与受系统传感器方向补偿的标准成片用 90°），实时胶片条沿用同一方向 | 已推送 main + `v1.0.7` tag，Release 已挂 `LumaFilm.ipa` 并替换 `dist/LumaFilm.ipa`；待 iloader 覆盖安装：液态玻璃选择栏、胶片条实时刷新延迟与无黑图、变焦 / 切镜头流畅度；**重点验证 iPhone 17 Pro 前置预览正向镜像、前置标准成片与 ProRAW 成片方向** | 否 |
| 2026-12-30 21:34 | ______ | 推送 main、打 `v1.0.6` 标签出 IPA（v1.0.6 / build 14） | `6f50be8` / run `52760452913`（macos-26，success）/ IPA 9,346,253 B，SHA-256 `253e50da…ae68b4e4` | 首次 tag 构建 `61a52ed` 在编译 `CameraModel` 失败：`AVCaptureDevice.ramp(toVideoZoomFactor:withRate:)` 的 `withRate` 需 `Float` 而传入了 `CGFloat` → 修复提交 `6f50be8` 后 force-push tag 重跑；静态门禁全绿（30 文件 / 9314 行 / 0 语法问题 / 工程同步）；CI `success`；解包核对 `com.lumafilm.app` 1.0.6（14）、`NSPhotoLibraryUsageDescription` 存在且无 add-only 键；已替换 `dist/LumaFilm.ipa` 并挂到 Releases v1.0.6 | 待 iloader 覆盖安装 v1.0.6 真机回归：实时缩略图、格式/分辨率选择栏与 12/24/48MP 输出、ProRAW+闪光、机内 HDR、切镜头方向/前置镜像/1×↔2× 流畅度、照片完全访问、变焦条相对拖动与刻度/读数 | 否 |
| 2026-12-30 18:41 | ______ | 颗粒修复出包（`3f6f18e` → 分发） | `57c2487` / `52731888736` / `893077d4…175b2` | 三项静态门禁全绿，13 枚 LUT 齐全，IPA 已放入 `dist/` | 待真机做 B 项「颗粒回归」；用 iloader 覆盖安装 | 否 |
| 2026-12-30 19:49 | ______ | 真机反馈 4 项缺陷（原片噪点 / 对焦 / ProRAW 未生效 / 镜头条位置）→ 修复提交 `306b1b5`（v1.0.3 / build 4），已推送并发布 | `306b1b5` / run `52741872532`（排队 15 分钟被取消 2 次后重推 tag 成功）/ IPA 12,457,660 B，SHA-256 `a56921b1…1adfb20` | 三项静态门禁全绿（7 382 行、0 语法问题、工程同步）；CI `success`；IPA 已核对 `com.lumafilm.app` 1.0.3（4）、13 枚 LUT，并替换到 `dist/LumaFilm.ipa`。改动：颗粒层改为 SourceOver 压到不透明黑底后再进矩阵（恒 alpha=1、RGB∈[0,1]）；「原片」清空全部影调/质感并迁移旧配置；先连视频输入再启用 ProRAW，startRunning/换镜头后延迟复检；对焦改 SwiftUI 点击层并每次重触发 AF；镜头条固定取景框底部；预览帧标 sRGB 且保活像素缓冲到 GPU 完成 | 待 iloader 覆盖安装 v1.0.3 → 回归 B/C 项与镜头条；Android/iPad 不适用；未验收前不签收 | 否 |
| 2026-12-30 20:13 | ______ | 真机验证 v1.0.3：ProRAW+普通拍摄已生效（相册 RAW 12MP DNG，17.8 MB）；反馈切镜头卡顿 / 预览重叠、焦距改无极变焦（固定挡位 0.5/1/2/4/8）、支持液态玻璃 → 修复提交 `a90b867`（v1.0.4 / build 5），已推送并发布 | `a90b867` / run `52747162719`（macos-26，1m27s，success）/ IPA 12,527,466 B，SHA-256 `04fbd785…eedd4be` | 静态门禁全绿（7 681 行、0 语法问题、工程同步）；CI `success`；IPA 已核对 `com.lumafilm.app` 1.0.4（5）、minOS 17.0、13 枚 LUT，并替换 `dist/LumaFilm.ipa`。改动：预览每帧先合成到覆盖整个 drawable 的不透明画布再 render（消除换镜头时的旧帧残影/重叠）；等效变焦 0.5×–8× + 挡位 0.5/1/2/4/8（2×/8× 为纯数码裁切不触发会话重配）+ 横向拖动/捏合无级变焦 + 变焦请求合并；iOS 26 Liquid Glass 应用于取景器悬浮控件与共享按钮 | 待 iloader 覆盖安装 v1.0.4：验证切镜头无残影、无极变焦与挡位、玻璃效果；ProRAW 仍为 12MP（未设 maxPhotoDimensions），48MP ProRAW / 24MP 普通拍摄待后续版本 | 否 |
| 2026-12-30 21:40 | ______ | 用户要求复查其余对数映射是否对齐 / 有 BUG → 本地提交（v1.0.6 / build 14，已随 `6f50be8` 推送并出包，见上两行发布记录） | `61a52ed` + 编译修复 `6f50be8` / run `52760452913` | 静态门禁全绿（30 个 Swift 文件 / 9313 行 / 0 语法问题 / 工程同步）；改动：`ZoomControl` 拖动改用 `ZoomStopScale` 分段线性对数标尺（胶囊中心 ↔ 该挡位 log2 焦距，胶囊间距 = 该挡位对数步进；修正原 `width/octaves` 与胶囊间距不符——5 挡时一格仅 1.77×、前置两挡一格仅 1.43×）；起拖首个事件只锚定不应用已走的 8pt 阈值位移（消除起拖 7.5% 跳变）；对数增量按帧累加，夹到端点后反向无死区；触感刻度改为对数空间「跨过挡位」触发并滞回重装（每帧检测 log2 是否跨过某挡位，快滑不漏、跨过即响；离开该挡位 0.04 倍频程后才重装，避免边界抖动连震）；胶囊高亮与 0.01× 精度新读数 `Fmt.zoomLive` 统一按真实挡位值判定（原 ±0.02 绝对容差在 0.5× 为 ±4%、8× 为 ±0.25%，且读数 1 位小数会显示 1.0× 但胶囊不高亮）；`CameraModel.zoomStops` 对 2× 长焦去重（原会生成重复 2×，重复 id 且对数跨度为零） | 待用户说「构建」后推 main 打 v1.0.6；真机逐项验证上一条验收项（各机型挡位条拖动一格 = 一档、起拖/端点/刻度/读数/高亮） | 否 |
| 2026-12-30 21:30 | ______ | 真机反馈：无极调节逻辑不对、难用 → 本地提交（v1.0.6 / build 13），**未推送、未构建** | 本地提交（待构建） | 静态门禁全绿（30 个 Swift 文件 / 9211 行 / 0 语法问题 / 工程同步）；改动：`ZoomControl` 拖动由「落指 x 绝对位置映射」改为「按手指横向位移相对当前焦距缩放」（满条宽 = 全量程 4 个倍频程，约一个挡位宽 = ×2），松手不吸附；读数区改为固定高度占位常驻（显示时不再把挡位条顶起）；经过挡位触感刻度按相对距离重算；点挡位 / 捏合行为不变 | 待用户说「构建」后推 main 打 v1.0.6；真机验证挡位条拖动跟手、无突跳、刻度与读数显示、镜头边界切换 | 否 |
| 2026-12-30 21:25 | ______ | 真机反馈：系统设置里只有「仅添加照片」、没有「完全访问」→ 本地提交（v1.0.6 / build 12），**未推送、未构建** | 本地提交（待构建） | 静态门禁全绿（30 个 Swift 文件 / 9190 行 / 0 语法问题 / 工程同步）；改动：Info.plist 移除 `NSPhotoLibraryAddUsageDescription`（仅保留 `NSPhotoLibraryUsageDescription`，按 Apple 规则读写应用只声明后者），`PhotoExporter` 保存路径改为 `.readWrite` 授权（`requestAccess` / `ensureAuthorized`，受限访问仍可保存）；设置页新增「权限 → 照片图库访问」状态行与「开启完全访问 / 打开系统设置」按钮；隐私说明更新；`Tools/verify_project.py` 改为禁止 add-only 键 | 待用户说「构建」后推 main 打 v1.0.6；真机验证系统设置出现「完全访问」并可选中、首次弹窗三选项、受限访问下保存仍成功 | 否 |
| 2026-12-30 21:15 | ______ | 真机反馈：后摄切镜头仍重叠/旋转、前置画面横倒、1×↔2× 卡顿 → 本地提交（v1.0.6 / build 11），**未推送、未构建** | 本地提交（待构建） | 静态门禁全绿（30 个 Swift 文件 / 9069 行 / 0 语法问题 / 工程同步）；改动：视频输出连接固定旋转 0 / 不镜像，预览方向改为 `PreviewFrameStore.orientation`（后摄 `.right`、前摄 `.leftMirrored`）在渲染器与实时缩略图逐帧 `.oriented(...)`；所有配置块内 + commit 后 + 0.15 s 延迟重申连接方向；方向切换丢弃旧帧；固定挡位变焦改 `ramp(toVideoZoomFactor:withRate:)` 0.15 s 平滑过渡 | 待用户说「构建」后推 main 打 v1.0.6；真机验证后摄切镜头 / 前置方向 / 1×↔2× 流畅度与成片方向 | 否 |
| 2026-12-30 21:05 | ______ | 真机需求：机内 HDR（多帧曝光融合） → 本地提交（v1.0.6 / build 10），**未推送、未构建** | 本地提交（待构建） | 静态门禁全绿（30 个 Swift 文件 / 8978 行 / 0 语法问题 / 工程同步）；改动：`HDRFusion`（CIColorKernel 线性域融合 + 电影感肩部滚降 + 暗部提亮 + Vision 平移配准）、`CaptureProcessor.developBracket` / `BracketCaptureProcessor`、`CameraModel.captureHDRBracket` / `setFlash(_:)`、格式面板新增 HDR 段与动态徽标 / 置灰逻辑 | 待用户说「构建」后推 main 打 v1.0.6；真机验证 HDR 逆光场景、3 帧耗时、手持重影与 12 MP 输出 | 否 |
| 2026-12-30 20:35 | ______ | 真机需求：48MP ProRAW + 24MP 普通拍摄（16/17/18 Pro 输出最大规格）、新图标（Portra 400 色卡横条居中，上下黑色填充） → 提交 `f858643`（v1.0.5 / build 6），已推送并发布 | `f858643` / run `52750660557`（macos-26，1m39s，success）/ IPA 9,244,629 B，SHA-256 `efda27d3…833205` | 静态门禁全绿（7 833 行、0 语法问题、工程同步）；CI `success`；IPA 已核对 `com.lumafilm.app` 1.0.5（6）、minOS 17.0、13 枚 LUT，并替换 `dist/LumaFilm.ipa`。改动：`captureSpec()` 按 `supportedMaxPhotoDimensions` 选 48MP（RAW）/24MP（标准）档，`photoOutput.maxPhotoDimensions` 抬到最大并随 startRunning/换镜头同步；ProRAW 设 `.quality` + maxPhotoDimensions，标准拍摄设 24MP 档；徽标显示 `ProRAW 48` / `标准 24`；回顾图改为降采样成片而非二次解码 48MP RAW；图标换成居中色卡横条（940×300、米白边、六色块）+ 纯黑底 | 待 iloader 覆盖安装 v1.0.5：验证 48MP ProRAW DNG（约 75MB）/ 24MP HEIC、徽标规格、换镜头分辨率同步、图标显示；48MP DNG 解码与导出耗时待实测 | 否 |

**里程碑签署**（每次里程碑登记一行，验收结论须附完整交接包）：

| 里程碑 / 构建 SHA | 交接方向 | 验收结论 | 成员 A | 成员 B | 日期 |
|-------------------|----------|----------|--------|--------|------|
| `v1.0.2` / `81f03ac` | 开发 → 真机 | 已安装，图像问题待修复 | — | — | 2026-12-30 |
| `57c2487`（颗粒修复） | 开发 → 真机 | 真机反馈：颗粒仍在、原片仍噪、对焦/ProRAW/镜头条异常 → 由 `306b1b5` 接手 | ______ | ______ | 2026-12-30 |
| `v1.0.3` / `306b1b5` | 开发 → 真机 | **待验收**（IPA 已发布 Releases v1.0.3，待 iloader 覆盖安装；B 项颗粒与对焦、C 项 ProRAW、镜头条位置） | ______ | ______ | ______ |
| `v1.0.4` / `a90b867` | 开发 → 真机 | **待验收**（IPA 已发布 Releases v1.0.4，待 iloader 覆盖安装；验证无缝变焦/挡位、换镜头残影消除、Liquid Glass；ProRAW 与普通拍摄已在 v1.0.3 确认生效） | ______ | ______ | ______ |
| `v1.0.6` / `6f50be8` | 开发 → 真机 | **待验收**（IPA 已发布 Releases v1.0.6，待 iloader 覆盖安装；验证实时缩略图、格式/分辨率选择栏与 12/24/48MP、ProRAW 闪光、机内 HDR、切镜头方向/前置镜像/1×↔2×、照片完全访问、变焦条相对拖动） | ______ | ______ | ______ |
| `v1.0.7` / `4251bef` | 开发 → 真机 | **待验收**（IPA 已发布 Releases v1.0.7；验证液态玻璃格式选择栏、胶片条实时缩略图性能、变焦 / 切镜头流畅度、iPhone 17 Pro 前置方向与前置成片方向） | ______ | ______ | ______ |
| `v1.0.8` / `677f98d` | 开发 → 真机 | **已反馈**（色彩仍偏暗红 → v1.0.9 修复 LUT 色彩空间与强度混合） | ______ | ______ | ______ |
| `v1.0.9` / `8a0fcf7` | 开发 → 真机 | **待验收**（IPA 已发布 Releases v1.0.9；验证内置胶片色彩修复与强度可调） | ______ | ______ | ______ |
| `v1.0.10` / 本地 build 20 | 开发 → 真机 | **待构建 / 待验收**（未推送；验证 LUT 自定义编解码核修复色彩、强度线性生效、HDR 开关可关闭、胶片条静态色板） | ______ | ______ | ______ |
| `v1.0.10` / build 21（含解码器与色彩空间设置） | 开发 → 真机 | **待验收**（验证 LUT 色彩/强度/胶片条色板/HDR 开关，以及新增 RAW 解码器与色彩空间设置） | ______ | ______ | ______ |
| `v1.0.11` / build 22 | 开发 → 真机 | **待验收**（gamma 编码 sRGB 工作空间 + 普通 CIColorCube + 显式强度混合，修复内置胶片压黑发红与强度无效） | ______ | ______ | ______ |
| `v1.0.12` / build 23 | 开发 → 真机 | **待验收**（ProRAW 线性解码编码为 sRGB + 胶片 LUT 标定 boost/ltm/exposure，修复成片暗红；启动恢复 0% 强度） | ______ | ______ | ______ |
| `v1.0.13` / build 24 | 开发 → 真机 | **待验收**（启动探针实测 CIColorCube 域并自动重烘焙 LUT；ProRAW 默认影调；设置页显示探测结果） | ______ | ______ | ______ |
| `v1.0.14` / build 25 | 开发 → 真机 | **待验收**（真实 Portra 立方体分路径探针 + 适配；设置页两条探测与取景帧均值诊断） | ______ | ______ | ______ |
| `v1.0.15` / build 26 | 开发 → 真机 | **待验收**（自写 Metal 3D 纹理 LUT 通道取代 Core Image `CIColorCube`） | ______ | ______ | ______ |
| `v1.0.16` / build 27 | 开发 → 真机 | **待验收**（构建期编译 Metal 着色器、rgba16Float 3D 纹理、引擎诊断） | ______ | ______ | ______ |
| `v1.0.17` / build 28 | 开发 → 真机 | **已反馈：仍不对**（连续第 8 版未解决 → 停止盲改，见 `docs/HANDOFF-SUPPLEMENT-2026-12-31.md`；待用户提供设置页诊断读数后再定位） | ______ | ______ | ______ |
| `v1.0.18` / build 29 | 开发 → 真机 | **待验收**（根因：`CubeLUT` 数据行 3 列被当 4 列解析，LUT 从未生效；已修 + LUT 改 CPU sRGB 三线性查表） | ______ | ______ | ______ |
| `v1.0.23` / build 34 | 开发 → 真机 | **已验收通过**（用户 2026-12-31 20:15 确认「OK 了」：LUT 正常显示、曝光正常、0% 原片、强度逐级变化） | ______ | ______ | 2026-12-31 |
| `v1.0.24` / build 35 | 开发 → 真机 | **待验收**（CPU LUT 提速、HDR 运动掩码、取景框去玻璃、圆形变焦条、后摄虚拟多摄） | ______ | ______ | ______ |
| `v1.0.25` / build 36 | 开发 → 真机 | **启动闪退（已由 v1.0.26 修复）**：虚拟多摄不支持 48 MP 档，`setMaxPhotoDimensions` 抛异常 | ______ | ______ | ______ |
| `v1.0.26` / build 37 | 开发 → 真机 | **待验收**（修启动闪退：分辨率夹到 activeFormat 12/24 MP；其余同 v1.0.25） | ______ | ______ | ______ |
| `v1.0.27` / build 38 | 开发 → 真机 | **待验收**（48MP 模式切物理主摄、拍照提速、拍摄记录全幅成片） | ______ | ______ | ______ |
| `v1.0.28` / build 39 | 开发 → 真机 | 初版片边（格式面板开关） | ______ | ______ | ______ |
| `v1.0.29` / build 40 | 开发 → 真机 | 片边上下留边收窄（135 1.6mm / 120 2.8mm） | ______ | ______ | ______ |
| `v1.0.30` / build 41 | 开发 → 真机 | **待验收**（新片边默认开启 + 常驻开关、拍摄记录以相册为源 + 原图缩放） | ______ | ______ | ______ |
| `v1.0.31` / build 42 | 开发 → 真机 | **待验收**（详情缩放比例修复、移除冗余片边按钮） | ______ | ______ | ______ |
| `v1.0.32` / build 43 | 开发 → 真机 | **待验收**（Locked Camera Capture 扩展：相机控制键启动 LumaFilm） | ______ | ______ | ______ |
| `v1.0.33` / build 44 | 开发 → 真机 | **待验收**（补 `CameraCaptureIntent`：修「启动相机」列表不显示 LumaFilm） | ______ | ______ | ______ |
| `v1.0.34` / build 45 | 开发 → 真机 | 已被 v1.0.35 取代（Camera Control 硬件快门；主 App 强链接 iOS 18 框架） | ______ | ______ | ______ |
| `v1.0.35` / build 46 | 开发 → 真机 | **待验收**（Camera Control 硬件快门拍照 + 启动落点 + LockedCameraCapture 弱链接） | ______ | ______ | ______ |
| `v1.0.36` / build 47 | 开发 → 真机 | **待验收**（锁屏免解锁拍摄：扩展内取景/快门/渲染/存相册，appContext 同步 look 与偏好） | ______ | ______ | ______ |
| `v1.0.37` / build 48 | 开发 → 真机 | **待验收**（锁屏本次会话相册 + 闪光灯/EV/定时/变焦/胶片+强度/画幅控件） | ______ | ______ | ______ |
| `v1.0.38` / build 49 | 开发 → 真机 | **已验收通过**（用户 2027-01-01 13:05 确认「可以了」：锁屏界面已按 App 相机页风格重做并跟随主题） | ______ | ______ | 2027-01-01 |
| `v1.0.39` / build 50 | 开发 → 真机 | 已被 v1.0.40 取代（HDR 融合重做；随后按用户要求删除 HDR 模式） | ______ | ______ | ______ |
| `v1.0.40` / build 51 | 开发 → 真机 | **已验收通过**（用户 2027-01-01 13:34 确认「OK，目前没发现问题」：HDR 已删除，其余功能正常） | ______ | ______ | 2027-01-01 |
| `v1.0.41` / build 52 | 开发 → 真机 | 已被 v1.0.42 取代（原生主体对焦锁定跟踪；真机反馈卡顿后改平滑跟随） | ______ | ______ | ______ |
| `v1.0.42` / build 53 | 开发 → 真机 | 已被 v1.0.43 取代（对焦平滑化；随后按反馈提速跟随与切换） | ______ | ______ | ______ |
| `v1.0.43` / build 54 | 开发 → 真机 | 已被 v1.0.44 取代（跟踪提速；随后修对完焦抽搐） | ______ | ______ | ______ |
| `v1.0.44` / build 55 | 开发 → 真机 | 已被 v1.0.45 取代（修抽搐第一轮；真机仍抽动后第二轮） | ______ | ______ | ______ |
| `v1.0.45` / build 56 | 开发 → 真机 | 已被 v1.0.46 取代（抽动第二轮；随后按无主体 2 秒线索关掉系统区域监控） | ______ | ______ | ______ |
| `v1.0.46` / build 57 | 开发 → 真机 | 已被 v1.0.47 取代（关系统区域监控后仍抽动；继续关系统 AF 跟踪） | ______ | ______ | ______ |
| `v1.0.47` / build 58 | 开发 → 真机 | **待验收**（关闭 iOS 27 系统连续 AF 跟踪，修无主体对焦约 2 秒后抽动/闪烁） | ______ | ______ | ______ |
| `9fc48e4` / build 28 诊断包 | 开发 → 真机 | **待安装 / 待验收**（IMG_0750 显示 `cube=未解析`；IPA 已确认内含 13 枚 LUT，根因收敛到运行时 Bundle URL / CubeLUT 解析。新诊断会显示具体失败原因；Actions run `52934506109` 当时 queued） | ______ | ______ | 2026-12-31 |
| `v1.0.5` / `f858643` | 开发 → 真机 | **待验收**（IPA 已发布 Releases v1.0.5，待 iloader 覆盖安装；验证 ProRAW 48MP / 标准 24MP 成片与徽标、换镜头规格同步、新图标） | ______ | ______ | ______ |

> 签署即表示：已按第 2 节收到完整交接包与进度同步，并已按第 6 节完成本人执行范围内的全部判定项。
