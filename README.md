# LumaFilm · 流光胶片

![release](https://img.shields.io/github/v/release/Ayeyiy/LumaFilm?label=release)
![platform](https://img.shields.io/badge/platform-iOS%2017%2B-blue)
![license](https://img.shields.io/github/license/Ayeyiy/LumaFilm)

LumaFilm（流光胶片）是一款面向 iPhone / iPad 的**胶片模拟相机与 LUT 暗房**应用，使用 SwiftUI、AVFoundation、Core Image 与 Metal 原生开发，完全离线运行。

取景器实时叠加胶片 3D LUT，按下快门即可得到胶片印相风格的成片（可选片边）；也可以把相册或文件里的照片导入暗房，进行非破坏式调色与导出。

![app icon](LumaFilm/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png)

> 快速预览 13 枚胶片在样张上的效果：用浏览器打开 [`docs/preview.html`](docs/preview.html)。

## 主要特性

### 相机 · 实时胶片取景
- **所见即所得**：采集帧经 Metal 实时渲染，取景与成片使用同一条渲染管线。
- **无缝变焦**：后摄使用虚拟多摄设备，0.5×–长焦全程通过 `videoZoomFactor` 切换物理镜头，无重配黑帧；提供 0.5× / 1× / 2× / 4× / 8× 等固定挡位，支持拖动连续变焦与触感刻度。
- **实时 LUT**：胶片 `.cube` 在 sRGB 编码域用 CPU 三线性查表完成，避开 Core Image 色彩管理的域偏移；强度 0–100% 逐级混合，0% 为原片、100% 为完整风格。
- **曝光补偿**：胶片印相 LUT 会提亮中间灰约 1 档，套胶片时默认在查表前施加 −0.9 EV 补偿（不影响 0% 原片），仍可用 EV 滑块微调。
- **镜头选择（老镜头光学模拟）**：与胶片颜色独立。取景左上「镜头」胶囊可选 标准镜头 / Helios 44-2 58mm f/2（八羽怪，蔡司 Biotar 58/2 仿制，双高斯 6 片 4 组、8 片光圈）/ Classic 50mm f/1.4；模拟桶形畸变、横向色散、场曲边缘柔化、自然暗角、炫光发灰，以及**旋焦散景**——边角柔化改用 mip 金字塔按半径取模糊级别（光斑是柔和圆斑，不再有点采样鬼影/织纹），旋焦只把亮点/光斑沿圆周旋转拉成彗星状弧带（中间调与暗部保持结构不变），越靠边越强、中心保持清晰（无深度图：按到画面中心的距离近似焦外，对着树叶缝隙光/串灯/夜景灯光最明显）。**主体保护**（仅在选了带旋焦的光学镜头时启用；只用 LUT / 标准镜头保持原来的取景与成片路径，不跑分割）：Vision 人像分割把识别到的人物保持清晰、不参与旋转（背景照常旋转），取景约 8 Hz 后台更新、带时间平滑，不牺牲三摄无缝变焦与 48MP ProRAW。取景在 CPU 字节通道里两段完成（光学 + 旋焦）并与胶片查表合并（预览路径不含自定义 Metal，只有一次 GPU→CPU 读回）；成片与导出优先走 GPU 两段光学 pass（首次使用与 CPU 参考做像素自检，不一致自动回退 CPU）。
- **倒计时拍照**：快门行右侧定时按钮循环 关 → 3 秒 → 10 秒，取景显示大号倒计时，期间再按快门/硬件键取消；切前摄会取消倒计时。
- **前置镜头镜像**：前置取景右上角圆钮开关（默认开，所见即所得）；开启时前置取景与保存的前置成片同步镜像，关闭则都不镜像；后置不受影响。
- **自动对焦与主体跟踪**：原生元数据检测（人脸 / 人体 / 猫狗，iOS 26+ 含猫狗头）驱动对焦锁定，优先级 人脸 > 人体 > 猫狗，取景器以琥珀框标出锁定主体；点按对焦优先 2.5 秒；前摄镜像已修正。换镜头 / 切前后摄自动回中；不使用系统的主体区域变化监控（其自带的 AF/AE 重置会在对焦稳定约 2 秒后让画面抽动一下）；快门等待对焦稳定（最多 0.3 秒，异步不阻塞）；主体锁定完全由原生元数据检测驱动，统一使用软件跟随（连续 AF 微调焦点，不重新触发全行程扫描，检测帧节流至约 20 Hz；快速移动时加快跟随、静止时不碰镜头，5% 以内漂移完全不动对焦点；不启用 iOS 27 系统级连续 AF 跟踪，避免其在无主体场景下自行重新对焦导致画面抽动/闪烁）；锁定切换快速且带轻微滞后（人优先且需连续命中两帧防抖、旧主体消失 0.30 秒后才降级、丢失 0.45 秒释放）；点按对焦完成后保持锁焦，不按定时切回连续 AF；锁屏取景同样支持点按对焦。
- **拍摄格式**：默认 ProRAW，顶部格式徽标可切换 ProRAW / 标准、12 / 24 / 48 MP（48 MP 在 ProRAW 与标准 HEIC/JPEG 下都提供，选中会切到物理主摄）。
  - **ProRAW 48 MP 模式**：选择 48 MP 时会话输入切到物理主摄（变焦为主摄数码变焦），选回 12 / 24 MP 即恢复虚拟多摄。
  - **标准格式**：12 / 24 MP HEIC / JPEG。
- **RAW 解码器**：设置中可选 自动 / LibRaw / Apple 解码（内置 LibRaw 0.21.4 与系统 `CIRAWFilter` 互为回退）。
- **色彩空间**：自动 / sRGB / Display P3，决定成片与导出文件的编码与嵌入空间。
- **片边**：成片可带胶片片边（135 / 120），黑底片基、橙色边字（品牌 + 胶片名）、当前帧号与下一帧号、左侧起始标记，可选日期戳；默认开启，格式面板「片边」分区可开关并选择画幅与日期戳。
- **拍摄记录**：快门左下角进入，以**系统相册为源**——只记录成片资产的 `localIdentifier`，网格小图与详情原图均通过 PhotoKit 读取（不强制联网，iCloud 优化存储时本地是什么版本就读什么）；详情支持双指缩放与双击放大。在相册删除成片后记录同步消失；App 不会删除相册中的任何资产。
- **快门响应**：曝光完成即解锁快门，后台串行冲洗；成片与原片在同一次相册事务中写入。
- **相机控制键启动与快门**：通过 `CameraCaptureIntent`（`LumaFilmCaptureIntent`）注册为相机控制的启动目标，并内置 Locked Camera Capture 扩展（`LumaFilmCapture`，`com.apple.securecapture`）；在 设置 → 相机 → 相机控制 → 启动相机 中可选择 LumaFilm。**锁屏时按 Camera Control 直接进入 LumaFilm 拍摄界面**（无需解锁）：实时套用当前胶片与强度、按快门或全按 Camera Control / 操作按钮 / 音量键拍照，成片（含 ProRAW / 片边等当前拍摄设置）直接写入相册；右上角「LumaFilm」按钮才需要面容 ID / 解锁进入完整 App。解锁状态下按 Camera Control 直接进入主 App 取景并由硬件键触发快门。锁屏拍摄界面与 App 相机页同一套设计（`Palette` 配色，随 App 的暗房 / 米白主题切换；圆角取景框、玻璃胶囊、胶片条、EV 滑杆、风格强度面板、圆形变焦档），另有闪光灯、3/10 秒定时、片边画幅 135/120；左下角缩略图可打开**本次会话拍摄的成片**（左右滑动、双指缩放，仅锁屏本次会话，退出即清空记录，照片仍在系统相册），完整相册与 App 拍摄记录需解锁后查看

### 暗房 · 非破坏式编辑
- 从相册或文件导入 JPEG / HEIC / PNG / TIFF 及 ProRAW / 相机 RAW DNG。
- **配方 / 胶片 / 光效 / 色彩 / 质感 / 裁剪** 六组工具：主 LUT 与第二 LUT 独立强度、曝光 / 对比度 / 高光 / 阴影 / 褪色 / 色温 / 色调、饱和度 / 自然饱和度 / 锐化 / 黑白、颗粒 / 光晕 / 暗角、居中裁剪 / 旋转 / 翻转。
- 撤销 / 重做 30 步、按住看原片。
- **导出**：成片（JPEG / HEIC / PNG，原始尺寸或 4096 / 2048 px）与原始文件（RAW DNG 逐字节写出）可分别或同时保存到相册，不写入位置信息。
- **配方**：保存为命名配方，支持 `.lumafilm` JSON 导入 / 分享，自动剔除失效 LUT 引用。

### 胶片库
- 13 枚内置胶片（人像 / 日常 / 风光 / 电影），基于 [spektrafilm](https://github.com/andreavolpato/spektrafilm/tree/3bb2c2d2801ff68b92019cf1dbcbb133d60832bc)（commit `3bb2c2d`）的光谱数据烘焙。
- 支持导入 2–65 点纯 3D `.cube`（`TITLE` / `DOMAIN_MIN` / `DOMAIN_MAX` / `LUT_3D_INPUT_RANGE` 均可读，自定义域自动重采样到 `[0,1]³`），可重命名、删除、收藏；收藏的胶片排在取景器胶片条最前。

### 主题与隐私
- **外观主题**：暗房（深色暖灰 + 琥珀）与米白（取自 LumaFilm 标志的米白底 + 陶土橙 + 雾蓝），设置 → 外观切换，底栏 / 状态栏 / 启动背景同步。
- **隐私**：应用内无网络请求代码，无第三方 SDK；LUT、配方与设置仅存本机；照片仅在按下快门或导出时写入相册。附带 `PrivacyInfo.xcprivacy`。

## 系统要求

- iPhone 运行 **iOS 17.0 或更高**；在 iOS 26 上使用系统 Liquid Glass 材质，旧系统自动回退为实色样式。
- 构建工具：Xcode 26（iOS 26 SDK）/ macOS 26。

## 安装

### 方式 A：iloader 自签安装（推荐，无需 Mac）

GitHub Actions 在 macOS 运行器上编译出未签名的 `LumaFilm.ipa`，在 Windows 上通过 [iloader](https://github.com/nab138/iloader) 登录自己的 Apple ID 签名并经 USB 安装。免费账号签名有效期 7 天，到期覆盖安装即可续签。

1. **下载 IPA**：前往 [Releases](https://github.com/Ayeyiy/LumaFilm/releases/latest) 下载最新 `LumaFilm.ipa`（当前 [`v1.0.55`](https://github.com/Ayeyiy/LumaFilm/releases/tag/v1.0.55)，build 66），或使用仓库内 `dist/LumaFilm.ipa`。
2. **准备环境**：安装 Apple 移动设备驱动（Microsoft Store「Apple 设备」或 iTunes）；iPhone 解锁并「信任」电脑；开启 **开发者模式**（设置 → 隐私与安全性 → 开发者模式）。
3. **打开 iloader**：`dist/sideload-iloader/iloader-windows-x64.exe`（v2.4.9，官方 Release 原文件；同目录 `.sig` 为发布校验文件）。
4. **登录 Apple ID**：输入邮箱、密码与双重认证验证码。
5. **安装**：选择「导入 IPA」→ `LumaFilm.ipa`，等待重签、登记设备并安装完成。
6. **首次打开**：若提示「不受信任的开发者」，到 设置 → 通用 → VPN 与设备管理 → Apple Development（你的 Apple ID）→ 信任；按提示授予相机与相册权限（相册选择「完全访问」）。

> 说明：旧版 Impactor / plumesign（`dist/sideload-impactor/`）在 Apple 2026-12-25 登录接口变更后持续报 `-20970`，已不再使用，请统一使用 iloader v2.4.9 及以上版本（v2.4.8 及以下自 2027-01-01 起会再次报 `-20970`，无解，必须升级）。

完整步骤、常见报错（`-20970` / `-29004` / `developerservices2.apple.com` 等）与续签说明见 **[`docs/INSTALL-IPA.md`](docs/INSTALL-IPA.md)**。

### 方式 B：Mac + Xcode 构建

1. 用 Xcode 26 打开 `LumaFilm.xcodeproj`，Scheme 选择 `LumaFilm`。
2. 在 target → Signing & Capabilities 选择开发团队，并按需修改 `PRODUCT_BUNDLE_IDENTIFIER`（默认 `com.lumafilm.app`）。
3. 选择 iOS 17+ 真机运行。首次进入相机页请求相机权限，首次保存请求相册完全访问权限（`.readWrite`）。
4. 模拟器可浏览界面与导入照片，但没有摄像头。

命令行校验与出包（模拟器，无需签名）：

```bash
xcodebuild -project LumaFilm.xcodeproj -scheme LumaFilm \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

新增 / 重命名 Swift 文件或资源后，重新生成工程：

```bash
python3 Tools/gen_xcodeproj.py           # 重写 project.pbxproj 与共享 scheme
python3 Tools/gen_xcodeproj.py --check   # 仅检查工程是否与磁盘一致
```

## 内置胶片（13 枚，33³ sRGB → sRGB）

全部由 `spektrafilm-lut` 以 `1lut` 拓扑按上游默认参数烘焙（sRGB 输入 `auto` 曝光锚点：白点落在胶片 +4.0 档，线性增益 2.88），为中性光谱渲染，`defaultExposure = 0`；套胶片时叠加统一的 −0.9 EV 曝光补偿。颗粒、光晕、暗角等质感默认关闭，可在暗房按需开启。

| id | 胶片 | 类型 | 负片 → 相纸 / 正片 |
|----|------|------|-------------------|
| `portra400` | Kodak Portra 400 | 人像 | `kodak_portra_400` → `kodak_portra_endura` |
| `portra160` | Kodak Portra 160 | 人像 | `kodak_portra_160` → `kodak_portra_endura` |
| `portra800` | Kodak Portra 800 | 人像 | `kodak_portra_800` → `kodak_supra_endura` |
| `portra800push1` | Kodak Portra 800 Push +1 | 人像 | `kodak_portra_800_push1` → `kodak_supra_endura` |
| `gold200` | Kodak Gold 200 | 日常 | `kodak_gold_200` → `kodak_portra_endura` |
| `ultramax400` | Kodak Ultramax 400 | 日常 | `kodak_ultramax_400` → `kodak_portra_endura` |
| `c200` | Fujifilm C200 | 日常 | `fujifilm_c200` → `fujifilm_crystal_archive_typeii` |
| `pro400h` | Fujifilm Pro 400H | 人像 | `fujifilm_pro_400h` → `fujifilm_crystal_archive_typeii` |
| `xtra400` | Fujifilm Superia X-TRA 400 | 日常 | `fujifilm_xtra_400` → `fujifilm_crystal_archive_typeii` |
| `ektar100` | Kodak Ektar 100 | 风光 | `kodak_ektar_100` → `kodak_supra_endura` |
| `vision500t` | Kodak Vision3 500T | 电影 | `kodak_vision3_500t` → `kodak_2383` |
| `vision250d` | Kodak Vision3 250D | 电影 | `kodak_vision3_250d` → `kodak_2383` |
| `vision50d` | Kodak Vision3 50D | 电影 | `kodak_vision3_50d` → `kodak_2383` |

> 内置不含反转片（Velvia / Provia / Ektachrome / Kodachrome）：spektrafilm 的 LUT 生成器仅支持「负片 → 相纸 → 扫描」链路，反转片需以 `.cube` 形式自行导入。

## 技术架构

### 渲染管线

`RenderPipeline` 为纯函数集合，同一份代码驱动取景预览、暗房预览与全分辨率渲染。最终成片的处理顺序：

1. **几何**：方向、裁剪、旋转、翻转；
2. **色彩与影调**：曝光、对比度、高光 / 阴影、褪色、色温 / 色调、饱和度、锐化、黑白；
3. **胶片 LUT**：主 LUT → 第二 LUT。印相 LUT 提亮中间灰，查表前先施加 −0.9 EV 曝光偏置；查表由 `CPUColorLUT` 在 sRGB 编码域完成（`CIContext` 渲染为 8-bit sRGB 字节 → 逐像素三线性查表 → 按强度与底图线性混合），不经过 `CIColorCube` 或 Metal 纹理；
4. **质感**：颗粒、光晕（`CIColorKernel` 显式相加）、暗角；
5. **片边**（可选）：在胶片管线之后合成，因此片基 / 边字 / 标记不参与胶片调色。

`CIContext` 工作空间为 Core Image 标准的扩展线性 sRGB，输出按「色彩空间」设置编码为 sRGB 或 Display P3。

### 项目结构

```
LumaFilm/
├─ App/                    入口、全局模型（主题 / 设置 / 持久化）
├─ Core/
│  ├─ LUT/                 CubeLUT 解析、清单、导入 LUT 与缓存
│  ├─ Render/              RenderPipeline、CPUColorLUT、FilmEdgeComposer、
│  │                       RenderService、PhotoExporter、ColorSpaceSetting
│  ├─ Presets/             .lumafilm 配方模型与存储
│  └─ Support/             L10n、Theme（暗房 / 米白动态调色板）
├─ Features/
│  ├─ Camera/              CameraModel（AVFoundation / 虚拟多摄）、取景渲染、
│  │                       CaptureProcessor、RollArchive（PhotoKit）、CameraScreen
│  ├─ Editor/              暗房编辑与导出
│  ├─ Looks/               胶片库
│  ├─ Settings/            设置与许可
│  └─ Shared/              通用组件
├─ Resources/              13 枚 LUT、清单、资源与许可
└─ Info.plist
Tools/                     工程生成与静态校验脚本
docs/                      安装指南、交接文档、离线效果对照页
```

### 构建与校验

- `Tools/gen_xcodeproj.py`：从磁盘扫描源码 / 资源生成 `project.pbxproj` 与共享 scheme；`--check` 校验一致性。
- `Tools/syntax_check_swift.py`：Swift 语法静态检查。
- `Tools/verify_project.py`：工程与资源一致性校验。
- `.github/workflows/ios-ipa.yml`：push / tag 触发云端构建，产物为未签名 `LumaFilm.ipa`，`v*` tag 自动发布到 GitHub Release。

## 已知限制

- 主体保护目前用 Vision 人像分割（只保护人物）；非人主体（宠物、物品）与多人物场景的遮挡边界仍可能被旋到，后续可叠加前景实例蒙版或深度。
- 取景预览的胶片 LUT 与复古镜头光学（含旋焦）都在 CPU 上完成（sRGB 三线性查表 + 两段镜头字节通道，每帧一次 GPU→CPU 读回），预览路径不再使用自定义 Metal 通道（v1.0.49/v1.0.50 的 Metal 3D 纹理预览在真机上整屏发黑，已回滚）；成片与导出同样走 CPU 胶片查表，镜头优先 GPU 两段光学 pass（自检失败回退 CPU）。镜头旋焦没有深度/对焦分离，按到中心的距离施加、中心保持清晰，故对焦主体若偏在画面边缘也会被轻微旋化。预览处理长边 1024 px，可在 `PreviewRenderer.previewMaxDimension` 调整。
- 48 MP 模式下会话输入为物理主摄，变焦为主摄数码变焦（1× / 2× / 4× / 8×）。
- 标准格式 24 MP 需多帧融合（`.quality`），快门耗时高于 12 / 48 MP。
- 拍摄记录依赖系统相册：用户在相册删除成片后，App 内对应记录同时移除。

## 许可与致谢

- LumaFilm 以 **GPLv3** 开源，见 `LICENSE`。
- 胶片 LUT 由 [Andrea Volpato 的 spektrafilm](https://github.com/andreavolpato/spektrafilm/tree/3bb2c2d2801ff68b92019cf1dbcbb133d60832bc)（commit `3bb2c2d`）按公开光谱数据烘焙，数据遵循 **CC BY-SA 4.0**，见 `LumaFilm/Resources/Licenses/SPEKTRAFILM_LICENSE.txt`。
- 相机取景、配方与 LUT 工作流参考了开源项目 [runzeni/SpektraCam](https://github.com/runzeni/SpektraCam)。
- RAW 解码内置 [LibRaw](https://www.libraw.org/) 0.21.4（LGPL-2.1 / CDDL），见 `LumaFilm/Resources/Licenses/LIBRAW_LICENSE.txt`。
- `dist/sideload-iloader/` 为 [nab138/iloader](https://github.com/nab138/iloader) 官方 Release v2.4.9 原文件，许可见该目录。
