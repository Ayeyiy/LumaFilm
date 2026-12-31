# LumaFilm · 流光胶片

一款面向 iPhone / iPad（iOS 17+）的**原生相机 + LUT 暗房**应用：取景器里实时叠加胶片 LUT，按下快门就把「负片 → 相纸 → 扫描」的光谱胶片渲染进成片；也可以把相册或文件里的照片带进暗房，继续调整光效、色彩、颗粒、光晕与裁剪。

内置的 13 枚胶片 LUT 由 [Andrea Volpato 的 spektrafilm](https://github.com/andreavolpato/spektrafilm/tree/3bb2c2d2801ff68b92019cf1dbcbb133d60832bc)（commit `3bb2c2d`）按公开的胶片 / 相纸光谱数据烘焙；相机取景、配方（Formula）与 LUT 工作流参考了开源项目 [runzeni/SpektraCam](https://github.com/runzeni/SpektraCam)。应用本身完全离线、零第三方依赖，以 GPLv3 开源。

> 想先看效果？直接用浏览器打开 [`docs/preview.html`](docs/preview.html)：它用烘焙好的 `.cube` 对三张样张生成了全部 13 枚胶片的对照图（可切换样张）。

![app icon](LumaFilm/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png)

---

## 功能

### 相机（实时 LUT 取景）

- **所见即所得**：AVFoundation 采集的每一帧经 Metal `MTKView` 实时渲染（`CIContext` + 与导出相同的 Core Image 管线），取景框里就是最终成片的样子。
- **无极变焦 + 固定挡位**：统一按等效焦距（相对 1× 主摄）变焦，自动在后置超广角 / 主摄 / 长焦之间切换镜头。固定挡位按机型自动生成（iPhone 17 Pro 为 `0.5× / 1× / 2× / 4× / 8×`：2× 为主摄裁切、4× 为长焦原生、8× 为长焦 2× 裁切，2× 长焦机型自动去重）；点挡位直接跳到该焦距；双指捏合或在挡位条上**横向拖动**可无级连续变焦（0.5×–8×）：拖动按**手指位移量**在挡位条对应的对数标尺上相对当前焦距缩放——标尺以每枚挡位胶囊中心锚定该挡位的 log2 焦距、相邻胶囊间线性、两端按边缘斜率外推，滑过一枚胶囊间距恰好变化该挡位的对数步进（0.5→1→2→4→8 每格 ×2，5× 长焦 2×→5× 为 1.32 个倍频程，前置 1×→2× 一格 ×2），不因落指位置或起拖阈值跳动，拖到 0.5× / 最大挡后反向立即响应（无死区）；跨过挡位时触发触感刻度（对数空间判定，0.5× 与 8× 手感一致；离开该挡位 0.04 倍频程后重装），松手停在任意位置不强制吸附；拖动时上方固定位置显示 0.01× 精度实时焦距读数（末尾 0 省略，落在挡位时与胶囊标签一致），读数出现不会顶动挡位条，只有焦距真正落在挡位值时胶囊才高亮；经停镜头边界时带迟滞避免来回切换镜头，点挡位仍按 `ramp` 平滑推拉。
- **液态玻璃（Liquid Glass）**：在 iOS 26 上取景器的顶部胶囊按钮、变焦挡位条、EV 加减、网格按钮、快门行控件、**格式与分辨率选择栏**（浮层卡片与格式 / HDR / 分辨率三段选项均为玻璃材质，选中项琥珀着色、不可用项半透明降权）与系统标签栏均使用系统 Liquid Glass 材质（`glassEffect`，激活态带琥珀色着色并响应触控）；iOS 17–18 自动回退到原来的实心胶囊 / 卡片样式。
- **对焦与测光**：点击取景框任意位置对焦 / 测光（带对焦框动画），`EV −2…+2` 曝光补偿滑块，可随时恢复连续自动对焦。
- **默认拍 ProRAW（48 MP）**：iPhone 12 Pro 及后续 Pro 机型的受支持镜头默认以 **Apple ProRAW（无损 DNG）** 拍摄（`AVCapturePhotoOutput.isAppleProRAWEnabled`，快门只请求 RAW 一种资产，`fileDataRepresentation()` 直接得到 DNG）。分辨率按 `activeFormat.supportedMaxPhotoDimensions` 取最大规格：**iPhone 16 / 17 / 18 Pro 的 4800 万像素镜头（主摄、超广角、长焦）输出 48 MP ProRAW，标准 HEIC / JPEG 输出 24 MP**（5712×4284）；12 MP 镜头（前置、部分长焦）仍为 ProRAW 12 MP / 标准 12 MP。顶部徽标直接显示当前规格（`ProRAW 48` / `标准 24` / `ProRAW 12`）。超广角、长焦、前置或非 Pro 机型自动回退到标准 HEIC / JPEG 拍摄。取景器顶部是格式徽标（显示当前格式与分辨率，如 `ProRAW 48` / `ProRAW 12` / `标准 24`），**点击弹出格式与分辨率选择栏**：格式可选 `ProRAW`（无损 DNG）或 `标准`（HEIC / JPEG）；分辨率可选 `12 MP` / `24 MP` / `48 MP`，当前格式或镜头不支持的档位置灰并标注原因（`24 MP` 仅标准、`48 MP` 仅 ProRAW、镜头不支持则写「不支持」），每档显示实际像素尺寸。选择会持久化；换到没有该档位的镜头（如 12 MP 长焦）时自动回退到该镜头的最大档。ProRAW 同样支持闪光灯：`闪光 开启` 时按 12 MP 档拍摄（与系统相机一致，闪光融合走 12 MP 管线，徽标变为 `ProRAW 12`），`关闭` 或未触发闪光时按所选档位（最高 48 MP）。
- **机内 HDR（多帧曝光融合）**：顶部格式徽标 → 选择栏里新增 **HDR** 段（v1.0.10 起为单个整行开关：点一下开启、再点一下关闭；也可直接点 ProRAW 一键关 HDR 并切回 RAW）。开启后一次快门经 `AVCapturePhotoBracketSettings` 自动连拍 **−2 / 0 / +2 EV 三帧**（HEVC / JPEG，固定 12 MP 档，跨帧镜头防抖可用时启用），后台在**线性光**域融合：按曝光良好度加权（过曝通道与近黑噪点降权）、归一到基准曝光、Vision 平移配准（校正手持轻微漂移，限幅 5%）、电影感肩部滚降（保留 −2 EV 帧回收的 2 档高光余量）+ 轻微暗部提亮，再交给现有胶片渲染管线套用当前 LUT / 质感。HDR 开启时顶部徽标变为琥珀色 `HDR 12`、闪光按钮置灰为「闪光 关」、24 / 48 MP 置灰（标注 `HDR 固定 12`），ProRAW chip 仍可点（点按即关闭 HDR 并切回 ProRAW）；`同时保存原始文件` 开启时额外保存 0 EV 基准帧。HDR 仅标准格式、不支持闪光与 ProRAW，取景器实时预览仍为单帧画面（合成结果在成片与回看中可见），手持请尽量拿稳。
- **每张都留下底片与成片**：ProRAW 经 `CIRAWFilter` 解码（保留 DNG 内嵌的默认观感与方向），全分辨率套用当前取景配方后以 **JPEG（quality 1.0）** 写入相册；**默认开启**「同时保存原始文件」，把未经处理的 **原始 ProRAW DNG（无损）** 或相机直出的 HEIC / JPEG 一并存入相册（可在设置里关闭）。成片格式可改为 HEIC 或 PNG（PNG 为严格无损）。左下角缩略图可回看与分享成片，并提示本次是否冲洗了 ProRAW DNG。
- **取景配方**：暗房里保存的「配方」可以在取景器顶部一键套用；底部胶片条按「收藏优先」列出全部内置胶片与导入的 `.cube`；可选出「原片」直接拍摄——「原片」会同时关闭 LUT 与全部影调 / 质感处理（曝光微调、颗粒、光晕、暗角），取景与成片都是相机直出，切回胶片时自动恢复默认的轻微胶片质感。底部胶片条的每枚风格 chip 显示该胶片的**静态色板缩略图**（用 LUT 采样出的六色渐变，与「胶片」页卡片同一套配色），不再用取景帧实时渲染每枚胶片——实时缩略图与取景器抢 GPU，且在胶片曲线下整排发黑；去掉后取景更流畅、低端机也不掉帧。
- **RAW 解码器与色彩空间设置**（设置 → 解码与色彩）：**RAW 解码器**可选 `自动` / `LibRAW` / `Apple 解码`——`Apple 解码` 用 Core Image `CIRAWFilter`（系统 RAW 引擎；其输出是场景参考的线性光，统一经独立线性上下文编码为显示参考 sRGB 再进胶片管线，其余影调参数保持系统默认，与相册观感一致，强度 0% 时成片即正常原图），`LibRAW` 用随仓库内置编译的 **LibRaw 0.21.4**（与桌面 rawpy 同源的 dcraw 流程：相机白平衡、相机色彩矩阵、去马赛克、16 位 sRGB 输出）；`自动` 为 Apple 优先、失败回退 LibRaw（选 LibRAW 则 LibRaw 优先、失败回退 Apple），只影响 RAW / DNG / ProRAW，HEIC / JPEG 等始终走 ImageIO。**色彩空间**可选 `自动` / `sRGB` / `Display P3`：自动在支持广色域的 P3 屏幕上用 Display P3、否则 sRGB。渲染工作空间始终为 Core Image 标准的**扩展线性 sRGB**（见下方「LUT 应用」），该设置决定**成片与导出文件**编码并嵌入的色彩空间（sRGB 或 Display P3，Core Image 写出时自动从工作空间转换）；取景、暗房预览、成片与导出因此观感完全一致。更改后立即对下一次解码 / 预览 / 导出生效，并随设置持久化。
- **强度快捷调节**：取景器左上角的风格徽章（`胶片名 · 百分比`）可点击，弹出 Liquid Glass 强度面板：滑块 0–100%（实时跟手）、`−` / `+` 每次 10% 步进、`0% / 25% / 50% / 75% / 100%` 快捷块与「完成」；0% 为未套 LUT 的原帧效果、100% 为完整胶片风格（0–100% 之间为线性光下的真实线性混合），改动实时叠加到取景并随相机设置持久化。
- **构图辅助**：三分线网格；画幅比例（如 4:5、1:1）会同步反映到取景框与实际拍摄。

### 暗房（非破坏式照片编辑）

- 从**相册**（PhotosPicker）或**文件**导入照片（JPEG / HEIC / PNG / TIFF，以及 ProRAW / 相机 RAW DNG——经 `CIRAWFilter` 解码）；原图只读，全部调整为非破坏参数。
- **配方 / 胶片 / 光效 / 色彩 / 质感 / 裁剪** 六个工具页：
  - 胶片：主 LUT（带实时缩略图，直接看到当前照片套用每枚胶片的效果）、强度，可再叠加第二枚 LUT 并独立控制强度；
  - 光效：曝光（EV，线性光）、对比度、高光回收、阴影提升、褪色、色温、色调；
  - 色彩：饱和度、自然饱和度、锐化、黑白；
  - 质感：颗粒强度 / 大小、光晕强度 / 阈值 / 半径、暗角；
  - 裁剪：原始 / 1:1 / 4:5 / 3:4 / 3:2 / 16:9 居中裁剪、顺时针旋转 90°、水平翻转。
- **撤销 / 重做**（30 步）、分工具重置与「重置全部」；右下角**按住看原片**。
- **导出（成片与原始文件可分别选择）**：导出面板分两组开关，可单独或同时保存到相册：
  - **暗房成片**（默认开启）：JPEG（默认 quality 1.0 无损画质）/ HEIC / PNG，画质、原始尺寸或 4096 / 2048 px 长边，全分辨率渲染当前胶片与全部调整；
  - **原始文件 · ProRAW / RAW DNG**（导入的是 RAW 时出现，默认开启）：把原文件**逐字节**写入相册——不重新编码、不套用 LUT / 光效 / 裁剪 / 旋转，留作日后用任意软件重新冲洗；
  - 两项同时勾选时依次写入两张资产（同一拍摄时间）；其中一项失败会明确提示哪项已保存、哪项失败。全部不写入位置信息。
- **配方**：把当前胶片 + 光效 + 色彩 + 质感存为命名配方（不含裁剪旋转），一键复用到其他照片；支持 `.lumafilm` JSON 文件导入 / 分享，并自动剔除已失效的 LUT 引用。

### 胶片库

- 13 枚内置胶片按 人像 / 日常 / 风光 / 电影 分类，每张卡片用 6 段色带呈现该 LUT 对六个参考色的映射；详情页列出胶片、相纸、LUT 规格与烘焙信息，可「用于相机取景」或「用于暗房当前照片」。
- **导入 `.cube`**：支持 2–65 点的 3D LUT（纯 3D；不支持 1D / 1D 预整形），`TITLE`、`DOMAIN_MIN / DOMAIN_MAX`、`LUT_3D_INPUT_RANGE` 均可读，自定义域会自动重采样到 `[0,1]³`；文件上限 16 MB；导入后可重命名、删除、收藏。
- 收藏的胶片会排在取景器胶片条最前面。

### 设置与隐私

- 拍摄与保存：**优先拍摄 ProRAW（默认开启）**、成片格式（**JPEG 无损画质 / quality 1.0 为默认**，可选 HEIC、PNG）、**同时保存原始文件（默认开启）**、构图网格；以及恢复默认取景配方。
- 隐私：应用内没有任何网络请求代码；LUT、配方与设置仅存本机 Application Support；照片只在用户按下快门或导出时写入相册，且不附带位置信息。附带 `PrivacyInfo.xcprivacy`。

---

## 内置胶片（13 枚，33³ sRGB → sRGB）

全部由 `spektrafilm-lut` 以 `1lut` 拓扑按**上游默认参数**烘焙（不传 `--stops`，采用 sRGB 输入的 `auto` 曝光锚点：白点落在胶片 +4.0 档，线性增益 2.88），是**中性光谱渲染**：不含额外的风格化调色，`defaultExposure = 0`；套胶片时只有统一的 **−0.9 EV** 曝光补偿（在 LUT 查表步骤内，用来抵消印相 LUT 对中间灰的提亮，见「LUT 应用」）。颗粒、光晕、褪色、暗角等由 LumaFilm 在 LUT 之后叠加，因此同一枚胶片可以通过配方衍生出不同气质。

| id | 胶片 | 类型 | spektrafilm 负片 → 相纸 / 正片 | 曝光微调 |
|----|------|------|-------------------------------|--------------|
| `portra400` | Kodak Portra 400 | 人像 | `kodak_portra_400` → `kodak_portra_endura` | 0 EV |
| `portra160` | Kodak Portra 160 | 人像 | `kodak_portra_160` → `kodak_portra_endura` | 0 EV |
| `portra800` | Kodak Portra 800 | 人像 | `kodak_portra_800` → `kodak_supra_endura` | 0 EV |
| `portra800push1` | Kodak Portra 800 Push +1 | 人像 | `kodak_portra_800_push1` → `kodak_supra_endura` | 0 EV |
| `gold200` | Kodak Gold 200 | 日常 | `kodak_gold_200` → `kodak_portra_endura` | 0 EV |
| `ultramax400` | Kodak Ultramax 400 | 日常 | `kodak_ultramax_400` → `kodak_portra_endura` | 0 EV |
| `c200` | Fujifilm C200 | 日常 | `fujifilm_c200` → `fujifilm_crystal_archive_typeii` | 0 EV |
| `pro400h` | Fujifilm Pro 400H | 人像 | `fujifilm_pro_400h` → `fujifilm_crystal_archive_typeii` | 0 EV |
| `xtra400` | Fujifilm Superia X-TRA 400 | 日常 | `fujifilm_xtra_400` → `fujifilm_crystal_archive_typeii` | 0 EV |
| `ektar100` | Kodak Ektar 100 | 风光 | `kodak_ektar_100` → `kodak_supra_endura` | 0 EV |
| `vision500t` | Kodak Vision3 500T | 电影 | `kodak_vision3_500t` → `kodak_2383` | 0 EV |
| `vision250d` | Kodak Vision3 250D | 电影 | `kodak_vision3_250d` → `kodak_2383` | 0 EV |
| `vision50d` | Kodak Vision3 50D | 电影 | `kodak_vision3_50d` → `kodak_2383` | 0 EV |

> **为什么没有反转片（Velvia / Provia / Ektachrome / Kodachrome）？**
> spektrafilm 的 LUT 生成器只走「负片 → 相纸 → 扫描」链路，并不会对正片（反转片）启用 `scan_film`，直接用相纸配置烘焙会得到反相的错误结果（烘焙验证时已确认）。为保证每枚 LUT 都是正确的物理渲染，本版本只内置负片与电影负片；你可以把第三方反转片 LUT 以 `.cube` 导入使用。

---

## 快速开始

### 方式 A：云端出包 + iloader 自签安装（无需 Mac，推荐先走这条）

**GitHub Actions 的 macOS 运行器云端编出未签名的 `LumaFilm.ipa`；Windows 上用 [iloader](https://github.com/nab138/iloader) 登录自己的 Apple ID 签名并经 USB 安装**（免费账号 7 天有效，到期重跑一次覆盖安装即可续签）。本工作区已包含：

- `.github/workflows/ios-ipa.yml`：push 即云端 `xcodebuild` 出包并上传 `LumaFilm-ipa` artifact；推 `v*` tag 时自动挂到 GitHub Release；
- `dist/sideload-iloader/iloader-windows-x64.exe`：iloader **v2.4.8**（2026-12-26，修复了 Apple 2026-12-25 登录接口变更导致的 `-20970` 认证错误；校验文件在同目录 `iloader-windows-x64.exe.sig`）。

> 旧的 Impactor / plumesign（`dist/sideload-impactor/`，S2Arm 随包版）**已不使用**：Apple 2026-12-25 改了 Apple ID 登录接口后它会一直报 `-20970`，请改用 iloader。

完整步骤见 **[`docs/INSTALL-IPA.md`](docs/INSTALL-IPA.md)**：下载 `LumaFilm.ipa` → 连手机并信任 → 打开 iloader → 登录 Apple ID（密码 + 双重认证）→「导入 IPA」选 `LumaFilm.ipa` → 安装。

仓库地址：<https://github.com/Ayeyiy/LumaFilm>；当前最新发布 [`v1.0.30`](https://github.com/Ayeyiy/LumaFilm/releases/tag/v1.0.30)（build 41）。

**v1.0.30 要点**：**片边**改为新样式并默认开启——黑底片基、橙色边字（右侧顺时针竖排：帧号 + `KODAK` / `PORTRA 400` 两块 + 下一帧号，左侧 28%/70% 两颗三角与 `⊢` 标记），135 / 120 两画幅，胶片条右侧有常驻「片边」开关（格式面板里仍可选画幅与日期戳）；**拍摄记录改为以系统相册为源**：冲洗保存时记录成片资产的 `localIdentifier`，网格小图与详情原图都通过 PhotoKit 从相册读取（禁用联网：iCloud 优化存储时本地是什么版本就读什么），详情支持双指/双击放大；用户在相册删掉成片后记录同步消失，App 自身任何清理都不删除相册资产；不再在沙盒存第二份图或缩略图。

**v1.0.27 要点**：新增「48 MP 模式」——在格式面板选 48 MP ProRAW 时会话输入切到物理主摄（变焦变成主摄数码变焦 1×/2×/4×/8×），选回 12 / 24 MP、标准格式、HDR 或前摄即切回虚拟多摄无缝变焦；拍照提速：12 MP 标准 `.speed`、12 MP ProRAW 与 48 MP 用 `.balanced`、仅 24 MP 融合保留 `.quality`，启用响应式拍摄（前后张重叠）与快速拍摄优先，快门在曝光完成（`didCapturePhotoFor`）即解锁，并预分配下一张的拍摄资源；拍摄记录网格改成显示整幅胶片成片（600 px 全幅预览、3:4 卡片），不再用 150 px 方形缩略图。

**v1.0.26 要点**：修复 v1.0.25 的启动闪退（虚拟多摄不支持 48 MP 档，写 48 MP 到 `AVCapturePhotoOutput.maxPhotoDimensions` 会抛异常；现已把分辨率一律夹到当前 `activeFormat` 支持的 12 / 24 MP，48 MP 暂不可选，其余同 v1.0.25）。

**v1.0.25 要点**：新增**米白主题**（设置 → 外观，配色取自 LumaFilm 标志：米白底 `#F1E9D8` + 陶土橙 `#B9663F` + 雾蓝 `#6C99AC`，可切回「暗房」深色）；快门左下角改为**拍摄记录**（只收录冲洗后的成片，两列网格，冲洗中显示「正在冲洗」，原片只在系统相册）；拍照等待大幅缩短（传感器出帧后快门即解锁，冲洗在后台串行执行，成片与原片一次写入相册）；虚拟多摄下恢复 ProRAW **48 MP** 选项（按当前物理镜头自动降级到其支持的最大档）；玻璃按钮去掉系统交互抢占（点击不再时灵时不灵）；胶片条改为纯文字液态玻璃胶囊。

**v1.0.23 要点**：修复 `.cube` 解析——数据行 `R G B` 只有 3 列，解析器却按 4 列（`DOMAIN_MIN 0 0 0` 的写法）去读，导致从 v1.0.2 到 v1.0.17 所有胶片 LUT 其实**从未被加载**（这也是那段时间反复改 LUT 色彩空间 / Metal 通道却「没有任何变化」的原因）。现在 LUT 查表由 `Core/Render/CPUColorLUT.swift` 在 **sRGB 编码域**用 CPU 三线性完成（与 `.cube` 定义、离线 Python 参考逐值一致，不经过 Core Image 的色彩管理）；印相 LUT 会把中间灰提亮约 1 档（Portra 400：sRGB 128 → ≈193），所以套胶片时默认带 **−0.9 EV** 曝光补偿（只作用于有 LUT 且强度 > 0 的路径，0% 仍是原片）；胶片质感（颗粒 / 光晕 / 暗角）改为暗房手动开启。同时包含：ProRAW 线性→sRGB 解码、强度逐级混合、色板胶片条、HDR 开关、RAW 解码器（自动 / LibRaw / Apple）与色彩空间（自动 / sRGB / Display P3）设置。

### 方式 B：Mac + Xcode 直接构建

**环境要求**：macOS + Xcode 15（或更新，推荐 Xcode 16 / 26）、iOS / iPadOS 17.0+ 真机或模拟器。

1. 用 Xcode 打开 `LumaFilm.xcodeproj`，Scheme 选择 `LumaFilm`。
2. 真机运行：在 target → Signing & Capabilities 里选择你的开发团队，并把 `PRODUCT_BUNDLE_IDENTIFIER`（默认 `com.lumafilm.app`）改成自己的唯一标识。
3. 运行。首次进入相机页会请求相机权限；首次保存或首次在「设置 → 照片图库访问」点「开启完全访问」时请求照片图库的完全访问权限（`NSPhotoLibraryUsageDescription` + `.readWrite`，系统弹窗里选择「完全访问」即可；之后可随时在 设置 → 隐私与安全性 → 照片 中改回「受限访问」）。
4. 模拟器可以浏览界面与导入照片，但**没有摄像头**（相机页会显示不可用提示）。

命令行构建（模拟器，无需签名）：

```bash
xcodebuild -project LumaFilm.xcodeproj -scheme LumaFilm \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

如果新增 / 重命名了 Swift 文件或资源，重新生成工程（纯 Python，不依赖 XcodeGen）：

```bash
python3 Tools/gen_xcodeproj.py           # 重写 project.pbxproj 与共享 scheme
python3 Tools/gen_xcodeproj.py --check   # 只检查工程是否与磁盘一致
```

也附带了一份等价的 `project.yml`（XcodeGen 格式）供习惯声明式配置的开发者使用；仓库里已提交的 `.xcodeproj` 是主工程。

---

## 项目结构

```
LumaFilm/
├─ App/                        入口与全局协调
│  ├─ LumaFilmApp.swift        @main
│  ├─ AppModel.swift           跨标签共享模型；转发子模型变更；持久化取景配置
│  └─ RootView.swift           四个标签：相机 / 暗房 / 胶片 / 设置；前后台启停相机会话
├─ Core/
│  ├─ LUT/
│  │  ├─ CubeLUT.swift         .cube 解析（数据行 R G B 三列）、域重采样、三线性采样
│  │  ├─ LUTModels.swift       FilmLook / LUTManifest / UserLUT / ResolvedCubes
│  │  └─ LUTLibrary.swift      内置清单 + 导入 LUT 目录、缓存、收藏、色带采样
│  ├─ Render/
│  │  ├─ LookSettings.swift    全部可调参数（Codable / 容错解码 / 范围钳制）
│  │  ├─ ColorSpaceSetting.swift  RAW 解码器 / 色彩空间设置与解析
│  │  ├─ RenderPipeline.swift  纯函数 Core Image 管线（几何→色彩→LUT→影调→质感）
│  │  ├─ CPUColorLUT.swift     CPU 三线性 LUT 查表（sRGB 编码域，确定性）
│  │  ├─ LUTRenderer.swift     Metal 3D 纹理 LUT 通道（备用，设置页显示状态）
│  │  ├─ HDRFusion.swift       三帧包围 HDR 融合（CIColorKernel）
│  │  ├─ RenderService.swift   共享 Metal 加速 CIContext、预览 / 成片渲染
│  │  ├─ PhotoExporter.swift   JPEG / HEIC / PNG 编码与相册写入
│  │  └─ ThumbnailProvider.swift  LUT 实时缩略图渲染与缓存
│  ├─ Presets/Presets.swift    LookPreset（.lumafilm）与 PresetStore
│  └─ Support/                 L10n（中 / 英）、Theme（配色）、AppDirectories
├─ Features/
│  ├─ Camera/                  CameraModel（AVFoundation）、Metal 取景预览、
│  │                           PreviewFrameStore、CaptureProcessor、CameraScreen
│  ├─ Editor/                  EditorModel（历史 / 预览调度）、EditorScreen、
│  │                           EditorPanels（6 个工具面板）、ExportSheet
│  ├─ Looks/                   LooksScreen（胶片库）、卡片与详情页
│  ├─ Settings/                SettingsScreen、LicensesScreen
│  └─ Shared/Components.swift  色带、图标按钮、参数滑块、Toast、分享面板等
├─ Resources/
│  ├─ LUTs/*.cube              13 枚烘焙好的 33³ sRGB LUT
│  ├─ LUTManifest.json         胶片元数据、SHA-256、色带、烘焙参数
│  ├─ Assets.xcassets          AppIcon、AccentColor、LaunchBackground
│  ├─ Licenses/                GPLv3、SPEKTRAFILM_LICENSE（CC BY-SA 4.0）、第三方声明
│  └─ PrivacyInfo.xcprivacy
└─ Info.plist

Tools/                         构建与校验脚本（见下）
docs/preview.html              离线胶片效果对照页（含 docs/looks/*.jpg 渲染样张）
```

---

## 渲染管线

`RenderPipeline` 是纯函数集合：同一份代码驱动取景预览、暗房预览、LUT 缩略图与全分辨率导出。`CIContext` 使用 Core Image 标准的**扩展线性 sRGB 工作空间**（输入画面是 sRGB 编码的显示参考值，由 Core Image 解码进线性工作空间）；胶片 `.cube` 按 sRGB → sRGB 烘焙，查表由 `CPUColorLUT` 在 **sRGB 编码域**用 CPU 三线性完成（见下方「LUT 应用」）；输出按「色彩空间」设置编码为 sRGB 或 Display P3。像素相关的半径（颗粒、光晕）按 `长边 / 1600` 归一化，所以 1280 px 预览与 4032 px 成片观感一致。

```
输入 CIImage
  │  几何：顺时针旋转 90°×n → 水平翻转 → 按画幅比例居中裁剪（原点归零）
  │  取景时先经 CILanczosScaleTransform 缩到长边 ≤1440 px
  ├─ 曝光            CIExposureAdjust(inputEV)
  ├─ 色温 / 色调     CIColorMatrix 通道增益（R×1+0.16w，G×1+0.10t−0.02|w|，B×1−0.16w）
  ├─ 主胶片 LUT      曝光偏置 CIExposureAdjust(−0.9 EV) → CPUColorLUT：CIContext 写成 sRGB 字节 → CPU 三线性查表（红最快）→ 按强度与底图混合（0% 跳过、100% 完整风格）
  ├─ 叠加 LUT        （可选）同上
  ├─ 对比度 / 饱和度 CIColorControls（黑白时饱和度 0 并 +0.06 对比度）
  ├─ 高光 / 阴影     CIHighlightShadowAdjust(highlightAmount 1−0.6h, shadowAmount 0.55s)
  ├─ 自然饱和度      CIVibrance
  ├─ 褪色            CIToneCurve 五点曲线（提黑 + 高光渐缓）
  ├─ 锐化            CISharpenLuminance
  ├─ 光晕            CIColorMatrix 提取亮度 → 阈值偏移 → 截断 → 高斯模糊 → 暖色加权 → CIColorKernel 显式与底图相加
  ├─ 颗粒            CIRandomGenerator → 单通道 → 高斯柔化 → 灰色居中重映射 → CISoftLightBlendMode
  ├─ 暗角            CIRadialGradient(白→灰) → CIMultiplyBlendMode
  └─ 输出            sRGB 编码 → CGImage → JPEG / HEIC / PNG
```

几个实现要点：

- **LUT 应用**：`.cube` 按 Adobe 规范烘焙为 sRGB → sRGB（数据行 `R G B` 三列、红变化最快）。`RenderPipeline.applyLUT` 把查表交给 `Core/Render/CPUColorLUT.swift`：先用 `CIContext.createCGImage(…, format: .RGBA8, colorSpace: sRGB)` 把前段图（曝光 / 色温之后）变成确定的 8-bit **sRGB 编码字节**并重绘进显式 RGBX 缓冲，再在 CPU 上逐像素三线性查表（`index = ((b·N + g)·N + r)·3`，与 `.cube` 定义及离线 Python 参考逐值一致），按 `level` 与底图混合（`src·(1−level) + graded·level`，多核分带并行），结果写成 sRGB 标注的 `CGImage` → `CIImage` 回到后段滤镜。查表不经过 Core Image 的色彩管理、`CIColorCube` 或 Metal 纹理，所以「线性值 / sRGB 值喂错」这类问题从根上不存在。强度 0% 直接跳过（逐像素原图）；查表失败时返回原图，不会退到在错误域里查表。印相 LUT 会把中间灰提亮约一档（Portra 400：sRGB 128 → ≈193），`applyLUT` 在查表前先做 `CIExposureAdjust(−0.9 EV)`；偏置在 LUT 步骤内部，0% 时不生效，所以「原片」始终是原始曝光。`Core/Render/LUTRenderer.swift` 的 Metal 3D 纹理通道保留作备用，设置页显示其状态（当前主路径不使用它）。
- **实时取景**：`AVCaptureVideoDataOutput`（BGRA）在独立队列把最新 `CVPixelBuffer` 写入线程安全的 `PreviewFrameStore`；`MTKView` 每帧取快照 → 构建管线 → `CIContext.render(_:to:commandBuffer:bounds:colorSpace:)` 等比适配绘制。UI 侧的配置（LookSettings + 已解析的 `ResolvedCubes` 值类型）也在同一把锁下更新，渲染线程不触碰任何 UI 对象。视频输出连接固定为**旋转 0 / 不镜像**（始终交付传感器原生缓冲），竖屏旋转与前置镜像改由 `PreviewFrameStore.orientation` 按**每帧实际缓冲形状**下发：后摄横向缓冲 `.right`；前摄旧机型横向缓冲 `.leftMirrored`，iPhone 17 / Air / 17 Pro 的 Center Stage 前置（竖向安装的方形传感器，原生缓冲就是竖向/方形）只做镜像 `.upMirrored`，不再按老机型硬套 90° 旋转；取景渲染器与实时胶片缩略图各自 `.oriented(...)` 后再进管线——`AVCaptureConnection` 上的旋转 / 镜像在会话因换镜头或前后摄切换重配时会随连接重建而丢失，这正是切镜头预览旋转错位、前置画面横倒的根因；前后摄切换时方向变化会丢弃旧帧，避免用新方向画旧帧。前置 ProRAW 按原始缓冲形状设置照片连接旋转（竖向传感器 0°、横向传感器 90°；标准 HEIC / JPEG 仍由系统传感器方向补偿保持旧机型方向并走 90°），避免竖向前置 RAW 被误转 90°。固定挡位变焦走 `ramp(toVideoZoomFactor:withRate:)` 约 0.15 s 平滑过渡（无极拖动仍直接写 `videoZoomFactor`），减少同一镜头 1× ↔ 2× 硬跳时传感器重设曝光 / 读出的顿挫。预览渲染用 `PreviewFrameStore.generation`（帧、Look、方向变化时递增）跳过重复帧：60 Hz 显示链路只在真正有新帧时重绘一次，不再对同一缓冲反复跑完整管线。变焦读数与挡位拆到独立的 `ZoomReadout`，捏合 / 拖动只重绘 `CameraZoomBar`，不会触发整屏（胶片条、取景器包装层、顶栏）重算。切换物理镜头时复用缓存的 `AVCaptureDeviceInput`，省去每次换镜头重新打开设备的耗时。取景采集向系统请求**预览尺寸缓冲**（`deliversPreviewSizedOutputBuffers`，约为屏幕大小；照片输出不受影响，成片仍按 12 / 24 / 48 MP 全分辨率拍摄），取景管线缩放改用双线性 `transformed` 并把长边限制到 1280（与 3× 屏取景窗物理像素接近），每帧不再对 4K 源做 Lanczos 重采样；胶片条每轮只缩一次小栅格再套用各风格，显著降低 GPU 与内存带宽占用，消除取景掉帧与操作卡顿。胶片条横向滚动区固定高度，不再在 VStack 里贪占取景窗的空间，取景窗恢复到 3:4 大尺寸。
- **拍照冲洗**：快门时把「当时的 LookSettings + 已解析 LUT + 输出偏好」封装成 `CaptureRequest` 交给 `CameraModel`。开启 `preferRAW` 且当前镜头支持 ProRAW 时，用 `AVCapturePhotoSettings(rawPixelFormatType:)` 只请求 RAW（无损 DNG）；否则沿用 HEIC / JPEG 拍摄。`PhotoCaptureProcessor` 实现 `didFinishProcessingPhoto`（按 `isRawPhoto` 分流 RAW / 已处理数据）与 `didFinishCaptureFor`（请求全部完成后再交付），`CaptureProcessor` 再用 `CIRAWFilter(imageData:identifierHint:)`（DNG）或 `CIImage(data:options: [.applyOrientationProperty: true])`（HEIC / JPEG）解码 → 全分辨率渲染 → 编码 → `PHPhotoLibrary` 写入（可选追加原始 DNG / 直出文件）。取景预览与成片各用各自的 LUT 实例，切换胶片不影响已按下快门的照片。
- **机内 HDR 融合**：`CaptureModel.captureHDRBracket` 在 `sessionQueue` 上用 `AVCapturePhotoBracketSettings(rawPixelFormatType: 0, processedFormat: [AVVideoCodecKey: codec], bracketedSettings: [−2, 0, +2 EV])` 发起包围拍摄（不写 `flashMode` / `photoQualityPrioritization`，包围设置不支持这些属性；按 `isLensStabilizationDuringBracketedCaptureSupported` 启用镜头防抖；`maxBracketedCapturePhotoCount < 3` 时返回明确错误）。`BracketCaptureProcessor` 在 `didFinishProcessingPhoto` 收齐 3 帧后于 `didFinishCaptureFor` 交付。`RenderService.fuseHDR` → `HDRFusion.fuse`：解码三帧 → `CIAreaAverage` 均值排序（最暗→最亮）→ `VNTranslationalImageRegistrationRequest` 在 900 px 缩略图上配准 −2 / +2 EV 帧并缩放回全分辨率 → `CIColorKernel`（`hdrFuse`）按 gamma 中灰高斯权重 + 高光截断 / 近黑惩罚混合线性辐亮度（−2 EV ×4、+2 EV ×0.25）→ 0.8 以下恒等、以上 `0.8 + 0.2·(1−e^(−0.9·over))` 的肩部 + gamma 0.94 轻微提亮。`CaptureProcessor.developBracket` 把融合帧送入原有 `RenderPipeline` 全分辨率冲洗、编码保存，回看图同样降采样成片。
- **暗房导出**：`EditorModel.load(data:)` 用 `PhotoExporter.imageUTI(of:)` 识别导入文件的 UTI；若为 DNG / RAW，就把原始字节写到 `Application Support/LumaFilm/Exports/original-<uuid>.dng`（只存磁盘、不常驻内存，启动与切换照片时清理旧文件）。`ExportSheet` 两个开关相互独立：成片走 `PhotoExporter.renderEncodeAndSave`（渲染 → 编码 → `PHAssetCreationRequest.addResource(.photo, data:)`）；原始文件走 `saveFileToPhotoLibrary`（`addResource(.photo, fileURL:uniformTypeIdentifier:)`，系统直接读文件写入相册，不经过 Core Image 也不重新编码）。两者使用同一 `creationDate`，相册里按时间相邻排列。
- **暗房预览调度**：`EditorModel` 为每次修改安排一个可取消的 `Task`（约 12 ms 去抖）；取消的旧任务不会覆盖新预览；滑块拖动用 `beginInteraction / endInteraction` 合并为一步撤销。
- **对比手势**：`SpatialTap`/`MagnifyGesture`（iOS 17）用于缩放，对焦框由 `MTKView` 的 `touchesEnded` 提供坐标；竖屏预览（u, v）到传感器坐标的映射为 `(v, 1−u)`。

---

## 配方文件（`.lumafilm`）

配方是 UTF-8 JSON，例如：

```json
{
  "schema" : 1,
  "app" : "LumaFilm",
  "id" : "0F5C5E0E-6D0B-4C3A-9D1E-6B2E5B8A7C11",
  "name" : "夏夜街头",
  "createdAt" : "2026-12-30T08:00:00Z",
  "settings" : {
    "primaryLookID" : "vision500t",
    "primaryIntensity" : 1.0,
    "secondaryLookID" : "user:6E0B1B0E-2A55-4C2F-9E58-1E0D5E1A9B77",
    "secondaryIntensity" : 0.35,
    "exposure" : 0.25,
    "contrast" : 0.1,
    "highlights" : 0.2,
    "shadows" : 0.15,
    "fade" : 0.12,
    "warmth" : 0.05,
    "tint" : 0.0,
    "saturation" : 0.0,
    "vibrance" : 0.1,
    "monochrome" : false,
    "sharpen" : 0.1,
    "grain" : 0.28,
    "grainSize" : 0.35,
    "halation" : 0.38,
    "halationThreshold" : 0.7,
    "halationRadius" : 0.5,
    "vignette" : 0.2,
    "rotationQuarterTurns" : 0,
    "flipHorizontal" : false,
    "aspectRatio" : "original"
  }
}
```

- `primaryLookID` / `secondaryLookID`：内置胶片用 id（如 `portra400`），导入的 LUT 用 `user:<UUID>`，`null` 表示原片。
- 解码是容错的：缺失或未知字段回落到中性值，导入后所有数值会被钳制到合法范围；找不到的 LUT 引用会被忽略而不会让配方失效。

---

## 工具脚本（`Tools/`）

> 工作区里的 `research/`（克隆的 spektrafilm / SpektraCam 参考仓库与样张）和 `build/`（烘焙缓存、对照拼图）都已在 `.gitignore` 中排除，属于本地开发草稿，可随时删除；交付所需的一切都在 `LumaFilm/`、`LumaFilm.xcodeproj/`、`Tools/` 与 `docs/` 中。

| 脚本 | 作用 |
|------|------|
| `look_catalog.py` | 内置 13 枚胶片的唯一数据源（id、文案、film / print 组合、默认曝光微调） |
| `bake_looks.py` | 调用 spektrafilm 的 LUT 生成器烘焙全部 `.cube`，写入 `LumaFilm/Resources/LUTs/` 与 `LUTManifest.json`（含 SHA-256、色带、烘焙参数） |
| `lut_io.py` / `eval_looks.py` | `.cube` 读取与三线性应用；样张对照拼图与亮度统计 |
| `make_docs.py` | 生成 `docs/preview.html` 与 `docs/looks/*.jpg` 效果样张 |
| `make_icon.py` | 生成 1024×1024 的 `AppIcon.png` |
| `gen_xcodeproj.py` | 从磁盘文件生成 `LumaFilm.xcodeproj`（`--check` 校验是否最新） |
| `verify_project.py` | 静态体检：Swift 括号 / 导入 / 重复类型、Info.plist、资源、LUT 清单与 SHA、pbxproj 引用完整性 |
| `syntax_check_swift.py` | 用 tree-sitter 解析全部 Swift 文件，报告语法错误（需 `pip install tree_sitter tree_sitter_swift`） |

### 重新烘焙 LUT

内置 LUT 已随仓库提交，**运行应用不需要重新烘焙**。只有想调整胶片阵容、分辨率（如 65³）或曝光锚点时才需要：

```bash
# 1) 准备 spektrafilm（需要 Python 3.13 环境，按其 README 安装依赖）
git clone https://github.com/andreavolpato/spektrafilm.git
cd spektrafilm && git checkout 3bb2c2d2801ff68b92019cf1dbcbb133d60832bc
pip install -e .

# 2) 回到本仓库，用装了 spektrafilm 依赖的解释器运行
python Tools/bake_looks.py --spektrafilm-dir ../spektrafilm
python Tools/bake_looks.py --spektrafilm-dir ../spektrafilm --only portra400 --force   # 只重烤一枚
python Tools/bake_looks.py --help                                                       # 分辨率 / 自定义目录等
python Tools/make_docs.py                                                               # 刷新对照页
```

- 脚本通过 TOML `--from spec.toml`（而不是 `--stops-above-gray`）传参：参考实现里该命令行参数的 `argparse dest` 与 TOML 字段名不一致，会被静默丢弃，脚本已绕开这个坑并留有注释。
- **曝光锚点用上游默认（不传 `--stops`）**：spektrafilm LUT creator 对 sRGB 输入解析为 `stops_above_midgray = 4.0`（增益 2.88）。此前版本曾手动改成 `2.47`（原生线性锚点）再在 App 内用 `defaultExposure`（+0.10 / +0.25 EV）做补偿，结果把 sRGB 画面的阴影压进胶片趾部，成片 / 缩略图整体发暗、暗部发青，与参考项目（SpektraCam）按默认参数渲染的结果不一致；现已全部改回上游默认锚点，并移除全部自定义曝光微调。
- 重烤后记得更新 `look_catalog.py` 里对应的文案，并运行 `python Tools/verify_project.py` 校验清单与文件是否一致。

---

## 校验

在 Windows / Linux / macOS 上都可以运行（不需要 Xcode）：

```bash
pip install pillow numpy tree_sitter tree_sitter_swift   # verify 需要 pillow；syntax_check 需要 tree-sitter
python Tools/verify_project.py        # 静态体检
python Tools/syntax_check_swift.py    # Swift 语法解析
python Tools/gen_xcodeproj.py --check # 工程文件是否最新
```

当前仓库的状态：28 个 Swift 文件（约 7 400 行）、13 枚 LUT、工程文件与磁盘完全同步，以上检查全部通过。

> **诚实的说明**：本项目是在 Windows 环境里编写与生成的，本机没有 Xcode / Swift 编译器，因此**尚未经过真实的 `xcodebuild` 编译与真机运行**。已经完成的是：tree-sitter Swift 语法解析（0 错误）、静态体检（导入完整性、类型重名、括号平衡、资源 / 清单 / SHA / pbxproj 引用一致），以及对 AVFoundation / Core Image / SwiftUI API 签名的人工核对。首次在 Xcode 打开时如果遇到个别类型推断或 SDK 可用性差异，通常只需按提示小改；也欢迎把编译输出贴回来，我可以据此继续修正。

---

## 已知限制

- **构建验证**：Windows 本地只跑静态门禁（语法 / 工程一致性）；iOS 构建由 GitHub Actions 的 macOS 运行器完成（`xcodebuild`），真机验证走 iloader 自签安装。
- **反转片未内置**：原因见上；可通过导入 `.cube` 使用。
- **仅竖屏**：为保证取景、旋转与对焦映射的一致性，iPhone 与 iPad 都锁定竖屏（`UIRequiresFullScreen`）。
- **LUT 模式面向 sRGB 编码信号**：相机 HEIC / JPEG 与导入照片会由 Core Image 自动转换到 sRGB 后套用 LUT；不支持把 Log / HDR 素材按 log 解码后套用（需要的话请先用转换 LUT 或导入已转 sRGB 的素材）。
- **ProRAW 的机型限制**：只有 iPhone 12 Pro 及后续 Pro 机型的受支持镜头（主摄，部分机型长焦）能拍 ProRAW；超广角、长焦（视机型）、前置镜头与 iPad / 非 Pro 机型会自动回退到标准 HEIC / JPEG 拍摄，顶部的 `ProRAW` 徽标会变成灰色「标准」。Bayer RAW（非 Pro 机型）未做单独适配。
- **ProRAW 闪光灯为 12 MP**：ProRAW 支持闪光灯（`AVCapturePhotoSettings(rawPixelFormatType:)` 同样写入 `flashMode`，与系统相机一致，闪光融合走 12 MP 管线）。分辨率按选择栏的档位请求（`CaptureRequest.targetMegapixels`，0 = 最大档）：`闪光 关闭` 时 ProRAW 12 / 48 MP 均可；`闪光 开启` 时强制 ProRAW 12 MP 档（4032×3024，徽标显示 `ProRAW 12`，DNG 约 25 MB）；`闪光 自动` 仍按所选档位请求，系统判定不闪光时按所选档交付、触发闪光时由管线降为 12 MP。标准拍摄提供 12 / 24 MP 两档（`24 MP` 为多帧融合档，48 MP 档位保留给 ProRAW）。
- **HDR 的限制**：机内 HDR 仅支持标准（HEIC / JPEG）格式且固定 **12 MP**（`AVCapturePhotoBracketSettings` 使用 12 MP 最小档）；不支持闪光灯（包围拍摄与闪光互斥，系统会抛异常），开启 HDR 时闪光会被锁为关闭；不支持与 ProRAW 同用（48 MP DNG 不参与包围）；取景器实时预览不显示 HDR 效果，融合只在按下快门后的成片 / 回看中生效；−2 / 0 / +2 EV 三帧顺序曝光，若拍摄时有明显运动（行人、树叶、手抖幅度过大）可能出现轻微重影，Vision 平移配准只补偿整帧平移、不处理局部运动；高光回收上限约 2 档（基准曝光下已完全溢出的极亮区域仍为白）。
- **照片图库权限**：LumaFilm 以读写级别声明相册权限（只保留 `NSPhotoLibraryUsageDescription`，不再声明 `NSPhotoLibraryAddUsageDescription`）。按 Apple 的 PhotoKit 规则，同时声明两个键并只请求 `.addOnly` 会让系统把应用归为「仅添加照片」，系统设置里就不会出现「完全访问」选项；现在保存成片与原始文件走同一个 `.readWrite` 授权，首次保存会弹出「允许完全访问 / 受限访问 / 不允许」三选一；选「完全访问」后系统设置中的 照片 → LumaFilm 会显示 `无 / 受限访问 / 完全访问`，可在应用内「设置 → 权限 → 照片图库访问」查看当前状态或打开系统设置。受限访问下保存成片仍然可用（新照片自动加入受限选择），只是应用只能读取你选定的照片。
- **暗房导出原始文件的前提**：只有导入的照片本身是 RAW / ProRAW DNG 时才有「原始文件」选项；从相册选图若被系统转码成 JPEG / HEIC，就无法再取回 DNG，建议从「文件」导入原始 DNG。
- **ProRAW 开发方式**：DNG 通过 `CIRAWFilter` 以默认（as-shot）观感解码后再进入 LUT 管线，等同于「相机直出的观感 + 胶片 LUT + 质感」；未暴露 RAW 的白平衡 / 曝光 / 降噪等参数。ProRAW 文件较大（约 10–40 MB/张），连拍与保存比标准拍摄慢。
- **裁剪为居中裁剪**：不支持拖动裁剪框与自由角度校正（提供 90° 旋转、水平翻转与 6 种画幅比例）。
- **导出为 8 位 SDR**：JPEG / HEIC / PNG，不含 16 位 TIFF；不写回 EXIF / GPS（位置信息一律不写入）。关于「JPEG 无损」：JPEG 是有损编码标准，这里的「无损画质」指 ImageIO 的最高质量 quality 1.0、不做额外降质；严格无损请选择 PNG，原始 ProRAW DNG 本身则是无损压缩。
- **LUT 查表在 CPU 上**：取景路径每帧要做一次 `createCGImage` 读回 + 全幅三线性（1280 长边，多核并行），预览可能因此掉帧；后续可把 Metal 3D 纹理通道修好后加回当加速。
- **颗粒为像素级随机噪声**：按长边归一化半径，但不模拟染料云团的多层结构（这属于 spektrafilm 全流程的范畴，LUT 无法承载）。
- **运行内存**：全分辨率导出 4800 万像素级照片时会占用较多内存，导出面板提供 4096 / 2048 px 长边选项。
- **本地化**：简体中文与英文内联双语（`L("中文", "English")`），随系统首选语言切换。

---

## 许可与致谢

- **应用代码**：GNU General Public License v3.0（见 [`LICENSE`](LICENSE)）。任何衍生作品需同样以 GPLv3 开源。
- **内置胶片 LUT 与 spektrafilm 配置**：Creative Commons Attribution-ShareAlike 4.0（CC BY-SA 4.0），作者 **Andrea Volpato**。完整许可与署名要求见 [`LumaFilm/Resources/Licenses/SPEKTRAFILM_LICENSE.txt`](LumaFilm/Resources/Licenses/SPEKTRAFILM_LICENSE.txt)；应用内「设置 → 开源许可与致谢」同样可读。LUT 由 [spektrafilm](https://github.com/andreavolpato/spektrafilm)（commit `3bb2c2d`）的 LUT 生成器烘焙，请勿移除每个 `.cube` 文件头部的版权与许可注释。
- **工作流与产品设计参考**：[runzeni/SpektraCam](https://github.com/runzeni/SpektraCam)（GPLv3）。LumaFilm 未包含 SpektraCam 的源码或资源，Swift 代码为本项目从零编写；其「取景器实时胶片 + 配方可在相机中复用 + `.cube` 管理」的思路与相机兼容性策略值得致谢。
- **文档样张**：`docs/looks/` 与 `README` 中的对照图由 [Lorem Picsum](https://picsum.photos) 提供的 Unsplash 照片渲染而来，仅用于展示，不随应用分发。
- 第三方声明全文见 [`LumaFilm/Resources/Licenses/ThirdPartyNotices.txt`](LumaFilm/Resources/Licenses/ThirdPartyNotices.txt)。

---

## 后续可以做的事

- 补充真机截图；根据真机表现微调颗粒 / 光晕强度与默认配方（当前胶片质感默认关闭，需要在暗房手动开启）。
- Bayer RAW（非 Pro 机型）拍摄；ProRAW 的手动显影控制（白平衡 / 曝光 / 降噪滑杆）与 48 MP ProRAW 尺寸选项。
- 自由裁剪框、透视校正；自定义配方二维码分享（SpektraCam 的 Formula Card 思路）。
- 用 spektrafilm 运行时在设备上直接做「胶片 + 相纸」双 LUT 分离烘焙，提供更强的风格化预设。
