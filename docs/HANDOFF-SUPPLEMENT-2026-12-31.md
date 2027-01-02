# LumaFilm 补充交接 · 2026-12-31 · v1.0.17 之后（暗部发黑 / 胶片 LUT 反复 8 版未解决）

**状态：未解决。**
v1.0.10 → v1.0.17 连续 8 个版本都在修同一现象（取景与成片整体死黑、暖色发红、强度无变化、暗房无 LUT 效果），真机每次都反馈「还是黑 / 没变化」。
**从本交接起，停止在 LUT 域、色彩空间上继续猜；先拿到设备诊断读数，再按 §6 的判定树改。**
上一份契约（协作规则、验收清单、历史台账）在 `docs/HANDOFF-ACCEPTANCE.md`，本文只补这次没解决的问题。

| 项 | 值 |
|----|----|
| 基线 | `e0086f0`（main，**v1.0.17 / build 28**） |
| 仓库 | `Ayeyiy/LumaFilm`（Windows 无本地 Xcode，所有 iOS 构建只能走 GitHub Actions） |
| 项目路径 | `C:\Users\zhang\WorkBuddy\2026-12-30-14-57-56` |
| 用户素材 | `C:\Users\zhang\OneDrive\桌面\`（`IMG_0741.DNG` 原图 / `IMG_0742.PNG` 取景 / `IMG_0743.JPG` 成片） |
| 真机 | iPhone 17 Pro（ProRAW 48 MP，Center Stage 前置） |
| 当前产物 | `dist/LumaFilm.ipa` = v1.0.17，9,634,071 B，SHA-256 `e964c25a2ff41042d7dd0dfd7c89945309b10675cfebfc28bb04ce7547eef3a3` |

---

## 1. 现象（用户原话，按时间）

| 反馈版本 | 用户原话 / 可观察事实 |
|----------|----------------------|
| v1.0.10 | 「Portra 400 暗光暖色仍压黑发红」「强度 100% / 25% / 0% 调节没反应不变化」「胶片条缩略图发黑」「HDR 多帧打开后无法关闭」 |
| v1.0.11 | 「还是死黑，没有任何变化，强度改成 0 也是死黑没变化」；给出 `IMG_0728.DNG` + `IMG_0727.JPG` |
| v1.0.12 | 「手机上并没有生效还是死黑」「预览画面和拍摄的成片都是死黑」 |
| v1.0.13 | 「实时预览还是黑的，没生效，暗房里是反着来的一直是原图没有 LUT 的效果」（`IMG_0732.PNG` / `IMG_0731.PNG`） |
| v1.0.14 | 「v1.0.12 的时候都正确解码了，可是一装机就不生效，为什么」 |
| v1.0.15 | 「还不对」；给出 `IMG_0741.DNG` / `IMG_0742.PNG` / `IMG_0743.JPG` |
| v1.0.17 | 「你还是没改好，补充交接吧」 |

**成片量化（v1.0.15 用户的 `IMG_0743.JPG`，对照 `IMG_0741.DNG` 用 rawpy 解出的底图）**
- 成片均值 R 40.6 / G 34.3 / B 31.5；**47.1% 像素为纯 0**；最大值 157。
- 同期取景截图 `IMG_0742.PNG` 同样暗。
- rawpy 对同一 DNG 解码 mean ≈ (112, 106, 94)，曝光正常。

**最重要的两条定性事实**
1. **每个版本的现象几乎完全一样**（用户原话「没有任何变化」）——修复没有在任何一环产生可见效果。
2. **强度 0% 也黑**——而 0% 时 LUT 代码根本不执行（见 §5）。

---

## 2. 八轮修复：假设 → 改动 → 真机结果

| 版本 / build | commit | 这一版的假设 | 实际改动 | 真机结果 |
|---|---|---|---|---|
| v1.0.10 (21) | `3966e8d` | Core Image 的 `CILinearToSRGB*` 被并入色彩管理失效 → 换自定义 `CIColorKernel` 夹住 `CIColorCube`；强度改 kernel 内混合；删实时缩略图；HDR 改单开关；加 LibRaw + 解码器/色彩空间设置 | 见台账 | 仍黑、强度仍无变化 |
| v1.0.11 (22) | `6cbd626` | `CIColorCube` 要读 sRGB 值 → 把 **CIContext 工作空间改成 gamma 编码 `extendedSRGB`**；强度改 `CIColorMatrix` + `SourceOver` | `ColorSpaceResolver.workingSpace = extendedSRGB` | 仍黑；且这是后来被认定为「引入回归」的一版 |
| v1.0.12 (23) | `c9397aa` | ① RAW 线性输出被当 sRGB 显示；② ProRAW 默认 boost/ltm 二次压黑；③ 0% 强度被持久化 | 加 `rawDisplayContext`（线性→sRGB）；ProRAW 影调标定；启动时把 <2% 强度恢复 `defaultIntensity` | 仍黑 |
| v1.0.13 (24) | `b9d228d` | 设备上 `CIColorCube` 的查表域与预期不同 → 启动探针实测 4 种域模型并自动重烘焙 | `LUTDomain.swift` + `AdaptedCubeCache` | 探针显示「sRGB 直通（无需校正）」，**取景仍黑、暗房一直原图无 LUT** |
| v1.0.14 (25) | `4683f4e` | 2³ 合成探针不可信 → 用真实 `portra400` 33³ 立方体、分成片/取景两条路径探针 | 重写 `LUTDomain.swift`；取景帧均值诊断 | 仍黑（细节见台账） |
| v1.0.15 (26) | `c51cedb` | 不再依赖 `CIColorCube` 色彩管理 → 自写 Metal 3D 纹理查表通道 | 新增 `LUTRenderer.swift`（BGRA8 纹理 → 全屏 MSL 采样 3D LUT → 按强度 mix）；删除 `LUTDomain.swift` | 仍黑（成片统计见 §1） |
| v1.0.16 (27) | `e302b8e` | 运行时编译 shader 失败/`rgba32Float` 不可线性过滤 → 构建期编译 + `rgba16Float` | `LUTShaders.metal` 进 Sources；`rgba16Float` 3D 纹理；`LUTRenderer.statusText` 进设置页 | 无独立反馈 |
| v1.0.17 (28) | `26b0d6d` | v1.0.11 的 gamma 工作空间让整条链路被 gamma 解码一次 → 恢复 `extendedLinearSRGB` + 加管线自检 | 工作空间恢复线性；`RenderService.pipelineSelfTestSummary` 进设置页 | **用户：「你还是没改好」** |

产物明细见 §9。

---

## 3. 当前一帧的路径（代码地图，v1.0.17）

**取景（每帧，`PreviewRenderer.draw`）**
```
AVCaptureVideoDataOutput（BGRA, `PreviewFrameStore.submit`)
  → CIImage(cvPixelBuffer:, options: [.colorSpace: sRGB]).oriented(...)
  → RenderPipeline.processPreview(maxDimension: 1280, commandBuffer: cb)
      process: normalize → applyGeometry → applyColor → applyEffects
        applyColor: exposure(CIExposureAdjust)
                  → warmth/tint(通道增益)
                  → primary LUT: applyLUT → LUTRenderer.apply(image, cube, level, cb)
                  → secondary LUT（同上）
                  → contrast/saturation(CIColorControls) → highlights/shadows
                  → vibrance → fade(CIToneCurve) → sharpen
        applyEffects: halation → grain → vignette
  → aspect-fit 变换 → composited(over 不透明画布)
  → context(for: sRGB).render(composed, to: drawable.texture, commandBuffer: cb, colorSpace: sRGB)
```

**成片（`CaptureProcessor`）**
```
RenderService.decode(data:)
  RAW → Apple: CIRAWFilter.outputImage（场景线性） → rawDisplayContext（线性工作空间→sRGB）createCGImage → CIImage(cgImage:)
      或 LibRaw: LibRawBridge.decode(data) → UIImage 16bit sRGB → CIImage
  → RenderService.shared.photo → RenderPipeline.process（同 applyColor/applyEffects，commandBuffer = nil）
  → context(for: active).createCGImage(format: .RGBA8, colorSpace: active.output)
```

**CIContext**：`RenderService.makeContext(device:output:)` → `.workingColorSpace = extendedLinearSRGB`，`.outputColorSpace = sRGB | displayP3`。`RenderService` 与 `PreviewRenderer`、`LUTRenderer` 各自持有一份（device 都是 `MTLCreateSystemDefaultDevice()`）。

**LUT 通道（`LUTRenderer.apply`）**
1. `context.render(normalized, to: sourceTexture(bgra8Unorm), commandBuffer: cb, bounds:, colorSpace: sRGB)` → 纹理内是 sRGB 编码字节。
2. `LUTShaders.metal`：`lumaLUTVertex` 全屏三角形；`lumaLUTFragment` 采样 `source`，`coord = (rgb*(N-1)+0.5)/N`，采样 `rgba16Float` 3D 纹理（`filter::linear`、`address::clamp_to_edge`），`mix(base.rgb, graded, strength)`。
3. 返回值 `CIImage(mtlTexture: outputTexture, options: [.colorSpace: sRGB])` 回到后段图。
4. `apply` 返回 nil 时（Metal 不可用）回退 `CIColorCube`（**在线性工作空间下会把线性值喂给 cube，观感上就是压黑发红**）。

**设置页诊断（`SettingsScreen` → 「解码与色彩」卡 / 「取景器」卡）**
- `当前生效：<sRGB|Display P3>（屏幕…广色域 P3）`
- `胶片 LUT 通道：<LUTRenderer.shared.statusText>`（正常应为「Metal 3D 纹理（正常）」；否则「Core Image 回退（<unavailableReason>）」）
- `管线自检（灰阶 64/128/192 → 原片 / Portra 400）：<summary>`（期望 `64·128·192 / 101·193·214`）
- `取景帧原始均值 R·G·B`（每 24 帧 16×16 采样；正常室内应约 60–140，个位数说明相机帧本身是暗的）

---

## 4. 假设账本

**已有证据否定（不要再在这些方向反复修）**

| 假设 | 否定依据 |
|---|---|
| LUT 数据 / 烘焙参数错 | Python 参考渲染与离线对照图正确；13 枚 cube 解包哈希与清单一致（v1.0.8 重烘后一直未变） |
| 强度混合公式错 | 三版实现（`CIColorMatrix`+`SourceOver` → kernel 内混合 → MSL `mix`）现象不变 |
| `CIColorCube` 查表域问题 | v1.0.13/14 设备探针实测报「sRGB 直通」，v1.0.15 起彻底绕开 `CIColorCube`，**仍黑** |
| 探针 / 自适应重烘焙能解决 | v1.0.13、v1.0.14 两版专做这个，真机无变化；v1.0.15 已删除 `LUTDomain.swift` |
| 着色器语法错导致运行时静默失败 | v1.0.16 改为构建期编译（语法错会让 CI 失败）+ `rgba16Float`，现象未变 |
| 工作空间 gamma 编码导致暗一档（v1.0.17 的修复） | 用户仍反馈「没改好」——**但尚未确认装机版本号，需先排除安装未更新** |

**尚未排除（按可能性排序）**

1. **`LUTRenderer.isAvailable == false`：实际一直在跑 `CIColorCube` 回退。** v1.0.17 恢复线性工作空间后，回退路径恰好＝线性值查表＝压黑发红。可能原因：`default.metallib` 没进 app bundle、`lumaLUTVertex/lumaLUTFragment` 符号名不符、pipeline 创建失败。**验证只差一行字**（设置 →「胶片 LUT 通道」）。
2. **相机取景帧本身就是暗的 / 是线性值**（`videoSettings`、像素格式或 HDR 格式问题）。「取景帧原始均值 R·G·B」可直接判定。
3. **取景与成片是两条独立的问题**（成片走 `RenderService.decode` → ProRAW 解码仍暗；取景帧 feed 暗）。两类图都黑不等于同一根因。
4. **覆盖安装没有真正更新二进制**（连续 8 版现象一模一样值得花 1 分钟排除：设置 → 关于 的版本号应为 `1.0.17 (28)`）。
5. **暗房路径单独坏**：`EditorModel` → `RenderService.shared.previewImage(source:)`；v1.0.13 反馈「暗房一直是原图没 LUT」。

---

## 4b. 外部建议核对（2026-12-31 晚，来自用户转述的一份诊断意见）

对方提了两条：**① 输入与 LUT 预期不匹配（预览流是线性/Log；LUT 可能是 Log 的）**、**② 伽马/线性搞错 + 通道顺序（RGBA/BGRA/RGB 错位）**。在代码里逐条核对的结果：

| 说法 | 核对 | 结论 |
|---|---|---|
| 预览流可能是线性/Log | `CameraModel.swift:538`：`videoSettings = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA]`（8-bit BGRA 显示参考帧）；`PreviewRenderer` 用 `CIImage(cvPixelBuffer:, options: [.colorSpace: sRGB])` 打 sRGB 标签 | **不成立** |
| LUT 可能是给 Log 做的 | `LumaFilm/Resources/LUTs/portra400.cube` 头部：`Input: sRGB (cctf on)` / `Output: sRGB (cctf on)`；`Tools/bake_looks.py` 写死 `input_color_space = "sRGB"` / `output_color_space = "sRGB"` | **不成立** |
| 预览流与 ProRAW 是两条链路被混用 | 代码里本来就分开：取景 = `CVPixelBuffer` → `processPreview`；成片 = `RenderService.decode` → `photo` | 成立（但两条都黑，不是混淆导致） |
| 伽马/线性搞错 | **确实踩过**：v1.0.11–v1.0.16 把 `CIContext` 工作空间设成 gamma 编码 `extendedSRGB`；v1.0.17 已改回 `extendedLinearSRGB`，LUT 查表挪进自写 Metal pass（sRGB 字节进 → sRGB 字节出） | 方向对，但**设备是否生效未验证**（缺设置页截图） |
| 通道顺序错位 | `CubeLUT.rgb` = 3 分量、`index = ((b*n+g)*n+r)*3`（红最快）→ `LUTRenderer.lutTexture` 3D 纹理 `x=r,y=g,z=b` → `lumaLUTFragment` 的 `coord=(rgb*(N-1)+0.5)/N`；源/目标纹理都是 `bgra8Unorm`，CI 与 Metal 各自处理；`sampledMeanRGB` 的 B/G/R 索引也对 | **不成立**（逐行一致） |

**这两条都解释不了的三件事**（所以仍按 §5/§6 走取证据）：
1. 「强度 0% 也黑」——0% 时 `applyLUT` 直接 `return image`，LUT、通道顺序、纹理域全都不参与。
2. 「成片 47% 像素为纯 0、max 157」——域错位只会偏色发灰、饱和度爆炸，不会把 47% 像素压成纯 0。
3. 「8 个版本现象一模一样」——v1.0.17 改了工作空间也无变化。

---

## 5. 最有力的一条线索：0% 强度也黑

`RenderPipeline.applyLUT` 第一行：

```swift
let level = CGFloat(min(max(intensity, 0), 1))
guard level > 0.001 else { return image }   // 0% 直接原样返回，LUT 一行都不执行
if let rendered = LUTRenderer.shared.apply(...) { return rendered }
```

用户 v1.0.11 反馈「强度改成 0 也是死黑」⇒ **黑不可能只由 LUT 造成**（除非「0%」从未真正到达渲染，见 §7.1）。
这解释了为什么 8 轮改 LUT 域 / 工作空间都没有可见变化：**作用点可能根本不在发黑的环节上**。

---

## 6. 下一步：先取诊断，再按判定树改

### 6.0 零成本二分（先做这个，一句话就能定方向）

让用户在胶片条里选**「原片」**（`primaryLookID = nil`，或把强度拉到 0% 且**不退出 App**）拍一张、看取景：

- **原片也黑** ⇒ 根因不在 LUT（`applyLUT` 整个不执行），只可能在解码 / 输入输出编码 / 相机 feed / 成片导出 → 直接查 §6.2 的「原片读数」与「取景帧均值」两行。
- **原片正常、套胶片才黑** ⇒ 根因确实在 LUT 通道 → 查 §6.2 的「胶片 LUT 通道」「Portra 读数」两行。

### 6.1 请用户提供（可直接照发）

> 麻烦发两样东西，先不用改别的：
> 1. 设置 → 关于 页面截图（确认版本号是 1.0.17 (28)）。
> 2. 设置 → 「解码与色彩」整张卡片 + 滑到「取景器」那一行的截图——要看到「胶片 LUT 通道：…」「管线自检：…」「取景帧原始均值 R·G·B：…」这三行文字。
> 3. 再拍一张成片（原图 + 成片最好都给我）。

同时问一句：发黑的场景是**标准拍摄**（HEIC/JPEG）还是 **ProRAW**，还是两者都黑。

### 6.2 判定树

| 诊断观察 | 结论 | 下一步动作 |
|---|---|---|
| 关于里版本 < 1.0.17 (28) | 装机未更新 | 用 iloader 覆盖重装，重新看现象 |
| `胶片 LUT 通道：Core Image 回退（…）` | Metal 通道没建起来，跑的是 `CIColorCube` 回退；线性工作空间下必然压黑 | 看括号里的 `unavailableReason`：`default.metallib missing` → 查 pbxproj 是否把 `LUTShaders.metal` 编进 target、app bundle 里有没有 `default.metallib`；`shader functions missing` → 查函数名；`pipeline: …` → 查管线和像素格式 |
| `管线自检` 的**原片**读数 ≠ `64·128·192` | 问题与 LUT 无关：输入编码或输出编码环节 | 查：输入的 `CIImage` 是否被标成 sRGB（取景为 `CVPixelBuffer` 标记）、`makeContext` 的 working/output、`createCGImage` 的 `colorSpace` |
| 原片对、Portra ≠ `101·193·214` | LUT 步骤（`LUTRenderer` 纹理 / 坐标 / strength / `cubes.cube(for:)` 是否拿到 cube） | 查 `LUTRenderer.lutTexture(for:)`、`apply` 的 `params`、`ResolvedCubes` |
| 两行都对，但取景仍黑 | 自检（`commandBuffer: nil`，CGImage 输入）正常，真实取景（共享 `commandBuffer`，CVPixelBuffer 输入）异常 | ① A/B：取景路径改 `LUTRenderer.apply(..., commandBuffer: nil)`（内部自建 buffer + `waitUntilCompleted`）；② 查 `CIImage(mtlTexture:)` 坐标朝向；③ 看「取景帧原始均值」 |
| `取景帧原始均值` 个位数 / 十几（正常室内 60–140） | 相机 feed 本身暗 | 查 `CameraModel` 的 `videoSettings` / 像素格式（是否 10-bit HDR 格式被当 BGRA 用）/ 实际输出 |
| 取景正常、只有成片黑 | 成片路径（`RenderService.decode` / `photo` / 导出） | 分支查 `decodeWithAppleRAW` 的 `rawDisplayContext`、`photo` 的 `context`、`PhotoExporter` 写入色彩标签 |

**原则：一版只改一个变量；每次出包后只请用户回一张设置页截图 + 一句话现象。** 不要再一版里同时改三件事（这是前 8 版反复失效的直接原因之一）。

---

## 7. 本轮读代码新发现（未改动代码）

1. **`AppModel.swift:66-68` 每次启动都把持久化强度 <2% 改回 `defaultIntensity`。**

   ```swift
   if let id = loaded.primaryLookID, loaded.primaryIntensity < 0.02 {
       loaded.primaryIntensity = library.look(for: id)?.defaultIntensity ?? 1.0
   }
   ```

   用户把强度调到 0% 后只要退出重进就变回 100%。这是「强度 0% 没效果」的直接原因之一（用户以为 0% 生效，实际重启后又是 100%）。**应改为只迁移一次**（`UserDefaults` 布尔标记，迁移后置位）。**P1，与黑图无关，独立修。**

2. **过时注释会误导下一任**（代码已是线性工作空间 + Metal 通道，注释还写 gamma 编码 sRGB + `CIColorCube`）：
   - `RenderPipeline.swift` L7–10（顶部）
   - `ColorSpaceSetting.swift` L85–93（`ResolvedColorSpaces` 文档）
   - `RenderService.swift` L134–144（`makeContext` 文档）
   - `CameraPreviewView.swift` L88–91（`context(for:)` 前注释）

3. **取景路径跨 CIContext 共用一个 `MTLCommandBuffer`**：`PreviewRenderer` 的 `context`（`RenderService.makeContext`）与 `LUTRenderer` 自己的 `context` 都把命令编进同一个 `cb`，中间夹着 `buffer.makeRenderCommandEncoder`。理论上可行，**但从未在设备上验证过**；这是「自检正常、取景仍黑」时第一嫌疑。建议做 A/B（见 §6.2）。

4. `LUTRenderer.apply` 每次调用新建两张与帧同尺寸的 `bgra8Unorm` 纹理（取景 1280 长边），无池化——性能隐患，非正确性问题。

5. `RenderService.pipelineSelfTestSummary` 是 `static let`，首次访问时只求值一次；输入是 CGImage、`commandBuffer: nil`，**与真实取景路径（CVPixelBuffer + 共享 cb）不完全同路**，读数只具参考性。

6. v1.0.13/14 的探针结论「sRGB 直通（无需校正）」是在 `extendedSRGB` 工作空间下测的，对当前代码没有复用价值。

7. `PreviewRenderer` 里 `inputColorSpace = sRGB` 给 `CVPixelBuffer` 打标签；`CIImage(mtlTexture:)` 返回时同样用 `.colorSpace: sRGB`。这两处是「值域」假设，若设备相机 feed 实际是线性/广色域，需按 §6.2 第 6 行处理。

---

## 8. 若继续改代码，建议顺序

1. 修 §7.1（强度迁移），独立提交、独立出包。
2. 按 §6.2 判定树定位后**只改一条链路**，并把 `unavailableReason` 原文显示在设置页（`statusText` 已包含，确认没被截断）。
3. 若需要更强的设备侧证据：加一个**取景器角标诊断**——在取景画面角落画 64/128/192 小灰条，并把当前帧处理前/后的中心像素 (R,G,B) 显示成一行小字。比让用户翻设置页可靠（用户已两次没有提供设置页截图）。
4. 出包后更新 `README.md`、`docs/HANDOFF-ACCEPTANCE.md` 台账、`.workbuddy/memory/YYYY-MM-DD.md`。

---

## 9. 本轮产物（v1.0.10 → v1.0.17，均已推 main + tag + CI success + `dist/LumaFilm.ipa` 已替换并解包核对）

| 版本 (build) | commit | CI run (macos-26) | IPA 大小 | SHA-256 |
|---|---|---|---|---|
| v1.0.10 (21) | `3966e8d` | 52909848292 | 9,617,959 B | `85ef5f5eff44cb7e0c14af90491fff0b99f3547c7f880d1e28b3924cec39c464` |
| v1.0.11 (22) | `6cbd626` | 52912158609 | 9,616,786 B | `f7d1effcdaddab84836fd7a7343e24cfa5cf3338563e15b841ce3a5335ce73a0` |
| v1.0.12 (23) | `c9397aa` | 52915418248 | 9,617,520 B | `91118dfe964f621473fbb7350780573ec3e6c0bcb65bdefb524ca3e99d25605b` |
| v1.0.13 (24) | `b9d228d` | 52918084728 | 9,626,772 B | `bc2d8fd432004488d346ae4671a3f76291fbde90adc6ca3df01b6a86ca5ca221` |
| v1.0.14 (25) | `4683f4e` | 52921248830 | 9,633,691 B | `8bcd805a7303ebae2c09561f4b7f7d280540a8d65145366cdb0a1af64d4a8976` |
| v1.0.15 (26) | `c51cedb` | 52923933918 | 9,625,944 B | `8a4dbbe815a56d6cc8d5b71a9dc5d4e562f69f8058f8172a1d7b773ffdc7aa5a` |
| v1.0.16 (27) | `e302b8e` | 52925542452 | 9,632,094 B | `a975b4eb8563d52200984acc4c8314eed3eacedbb328b6ff2250a589c53dd741` |
| v1.0.17 (28) | `26b0d6d` | 52926200227 | 9,634,071 B | `e964c25a2ff41042d7dd0dfd7c89945309b10675cfebfc28bb04ce7547eef3a3` |

构建期踩过的坑（别再踩）：`CIContext` 没有 `render(_:to:bounds:colorSpace:)`，要 `render(_:to:commandBuffer:bounds:colorSpace:)` + commit/wait；`MTLTextureDescriptor` 没有 `texture3DDescriptor` 工厂方法，手工设 `textureType/.rgba16Float/.width/.height/.depth/.mipmapLevelCount`；`gen_xcodeproj.py` 的文件排序要用 `casefold()`（Windows 大小写不敏感、Linux 敏感）。

---

## 10. 构建 / 发布流程

1. 版本号：`Tools/gen_xcodeproj.py` 顶部 `MARKETING_VERSION` / `BUILD_NUMBER`（当前 `1.0.17` / `28`）+ `project.yml` 的 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` 同步。
2. 三门禁：`python Tools/syntax_check_swift.py`、`python Tools/verify_project.py`、`python Tools/gen_xcodeproj.py --check`。
3. commit → `git tag v1.0.18` → push main + tag → `.github/workflows/ios-ipa.yml`（macos-26）。
4. `build/watch_run.py` 等结果 → API 取 `LumaFilm.ipa` 覆盖 `dist/LumaFilm.ipa` → 解包核对 `Info.plist` 版本号、`default.metallib`、13 枚 LUT。
5. 同步 `README.md`、`docs/HANDOFF-ACCEPTANCE.md` 台账、`.workbuddy/memory/YYYY-MM-DD.md`。
6. 安装：Windows 侧 `iloader v2.4.8` 覆盖安装（免签 7 天）。

---

## 11. 遗留（与本问题无关，别丢）

- 跨物理镜头切换延迟、HDR 运动重影、取景不显示 HDR 实时效果、24MP 标准闪光可能降 12MP。
- `docs/HANDOFF-ACCEPTANCE.md` 的全部签署栏 / 「已同步给对方」栏留空。
- 未跟踪文件 `基于参考项目制作ios相机lut软件.miora`（未提交）。
- iloader 偶发卡 `developerservices2.apple.com`。

---

## 12. 续接记录（2026-12-31，诊断版 build 28）

### 当前真机证据（以 IMG_0750.PNG 为准）

- 已确认安装版本：`1.0.17 (28)`。
- 取景帧原始均值：`R 123 · G 114 · B 101`（这张截图对应的室内场景亮度正常；此前 IMG_0749 的均值为 R48/G48/B42，仅代表当时较暗场景，不能据此认定相机 feed 普遍偏暗）。
- LUT 通道文案：`Core Image 线性 LUT（当前）`。
- 自检：原片正确；cube 显示 **未解析**；0% / 50% / 100% 三组结果都与原片一致。
- 用户明确反馈三档实时预览均不随强度变化。
- IPA 已确认包含 `Payload/LumaFilm.app/LUTs/portra400.cube`（1,428,502 B）和 `LUTManifest.json`；manifest 内 id 为 `portra400`、file 为 `LUTs/portra400.cube`。因此「LUT 资源没打进 IPA」已排除。
- 离线从 Portra 400 表计算灰阶输入 64/128/192 的红通道约为 101/193/214；LUT 数据不是恒等表。

### 根因定位状态

故障现在收敛到 **`LUTLibrary.cube(for:)` 的运行时加载链**：manifest 已加载（设置页列出 13 枚内置胶片），资源存在于 IPA，但 `cube(for: "portra400")` 返回 nil。应用此前用 `try? CubeLUT(contentsOf:)` 静默吞掉错误，无法区分 Bundle URL 查找失败与 CubeLUT 解析失败。

不要再改 LUT 色彩空间、强度混合公式或 Metal 采样算法，除非新的运行时证据指向这些环节。最新提交 `9fc48e4` 增加 `lastCubeLoadDiagnostic`，下一版设置页应显示 `Bundle URL missing` 或具体 `.cube` 解析错误。根据这条实际错误修复 `fileURL(forLUTID:)` / `CubeLUT.init(contentsOf:)`，并在修复后让自检显示 `cube=33³` 与红通道 `101·193·214`，且 0% / 50% / 100% 输出逐档变化。

### 近期尝试与结论

| commit | 改动 | 结果 |
|---|---|---|
| `3542aef` | 预览 LUT pass 使用独立 command buffer | 用户真机反馈无变化；已由 `b3f3bff` 撤回，不要重做 |
| `d2ffd83` | 将 sRGB LUT 预转换为线性域，改用 `CIColorCube` | 真机仍无效；自检证明 cube 未解析，因此这次色彩域改动并未触及根因 |
| `3650b17` | 自检显示 cube 解析状态 / 尺寸 / LUT 灰阶采样；状态文案改为 Core Image 当前路径 | 构建成功，IPA 已更新；IMG_0750 首次明确显示 `cube=未解析` |
| `9fc48e4` | 记录 Bundle URL 或 CubeLUT 解析错误到设置页 | 已推送；Actions run `52934506109` / run 61 当时排队中。构建成功后下载更新 `dist/LumaFilm.ipa`，安装后读取完整错误 |

### 下一步（按顺序）

1. 跟踪 Actions run `52934506109`；成功后下载 `LumaFilm-ipa` artifact，覆盖 `dist/LumaFilm.ipa` 并校验 hash / bundle 版本。
2. 覆盖安装 iPhone，读取设置页 `cube=未解析（…）` 后的具体内容。
3. 修复被诊断明确指向的 URL / 文件解析问题；加入静态或构建期资源完整性校验，避免再次静默返回 nil。
4. 重新构建并真机确认：cube 解析成功、100% 红通道约 `101·193·214`、50% 为原片与全 LUT 之间、0% 等于原片、实时预览亮度正常。
5. 更新本节结果及验收台账。未完成真机验证前不要标记修复完成。

### 纠正旧交接内容

- §6.2 的旧判定树写的是 v1.0.17 Metal 通道；现在实际路径是 Core Image 线性 LUT，`LUTRenderer.statusText` 与当前 `RenderPipeline.applyLUT` 不再代表真实活跃通道。
- §7 中「共享 command buffer 是第一嫌疑」已由真机 A/B 否定并撤回。
- §8 的「先修 0% 强度持久化迁移」与本次 LUT 未解析根因无关；不要把它当当前阻塞优先项。
- 当前活跃阻塞不是配色推测，而是取景 / 自检解析 cube 失败；必须先拿 `lastCubeLoadDiagnostic` 的真机原文。


---

## 13. v1.0.18：根因确认 —— `.cube` 数据行解析把 3 列当 4 列（2026-12-31 19:30）

### 真凶

`CubeLUT.swift` 的 `default:` 分支解析数据行时调用了 `Self.vector(tokens, line:)` —— 这个函数是给 `DOMAIN_MIN 0 0 0` / `DOMAIN_MAX 1 1 1` 这类「关键字 + 3 个数」的 4-token 行写的：`guard tokens.count >= 4`，然后读 `tokens[1] / tokens[2] / tokens[3]`。
而 `.cube` 的数据行是 `R G B` **3 个 token**（`"0.000000 0.000000 0.000000".split()` → 3 个）。于是**第一行数据就 `throw invalidRow(1)`** → `CubeLUT(contentsOf:)` 抛错 → `LUTLibrary.cube(for:)` 返回 nil → **从 v1.0.2 到 v1.0.17，所有胶片 LUT 从未被应用过**。

这解释了全部「诡异」现象：

| 现象 | 解释 |
|---|---|
| v1.0.10→v1.0.17 连续 8 版「没有任何变化」 | LUT 一直加载失败，改的 LUT 域 / 工作空间 / Metal 通道全是没被执行到的代码 |
| 诊断版 IMG_0750 `cube=未解析`、0/50/100% 都等于原片 | 同上 |
| 「各胶片几乎无差别」（v1.0.7 起） | 同上，只剩 grain / halation / vignette 起作用 |
| 暗房「一直是原图没有 LUT 效果」 | 同上 |
| IPA 里确实有 `Payload/LumaFilm.app/LUTs/portra400.cube`（1,428,502 B） | 资源没问题，是解析器的问题 |
| 离线 Python 参考一直正确 | Python 走的是 `Tools/lut_io.py`，不是 Swift 的 `CubeLUT` |

（v1.0.17 版本里「线性工作空间被 gamma 解码」的推断、以及「Metal 通道回退」的推断，都不是这个问题的根因；它们只是在从未被执行的路径上折腾。）

### 改动（`9ba1ca7`，**v1.0.18 / build 29**；CI run `52955233002` success；IPA 9,637,500 B，SHA-256 `7e76ee252d5c0f238cdd165b32f7d25d2305c93f856d30cefe32dba29a4f5baf`）

1. `CubeLUT` 数据行按 3 列解析：`tokens[0..2]` 为 R/G/B（`DOMAIN_MIN/MAX` 仍用 `vector`）。
2. `RenderPipeline.applyLUT` 改为 **CPU 三线性查表**（新增 `Core/Render/CPUColorLUT.swift`）：
   `createCGImage(…, colorSpace: sRGB)` 取 8-bit sRGB 字节 → 逐像素三线性（红最快，与 `.cube` 定义 / `CubeLUT.sampleTable` / Python 参考同算法）→ 按强度 mix → sRGB 标记的 `CGImage` → `CIImage`。
   不再走 `CIColorCube`、不再走 Metal 3D 纹理、不用 commandBuffer；查表失败时返回**原图**（绝不回退到线性域喂 cube 的旧路径）。多核 `concurrentPerform`。
3. `RenderService.srgbContext`（CPU 查表用的 sRGB 输出 context）。
4. `AppModel`：0% 强度迁移改为只做一次（`develop.intensityMigrationDone`）。
5. 设置页：`胶片 LUT 通道：CPU sRGB 三线性查表（Metal 备用：…）` + 新增 `LUT 加载：…`（`LUTLibrary.lastCubeLoadDiagnostic`）。
6. 过时注释修正（`RenderPipeline` 顶部、`ResolvedColorSpaces`、`makeContext`、`PreviewRenderer`）。

### 离线复核

按修正后的解析算法（3 列）+ 三线性在 `portra400.cube` 上复算灰阶 64/128/192 的红通道：**101 · 193 · 214** ✓，与自检期望一致。

### 待真机验证（v1.0.18 / 29）

- 设置 → 关于：`1.0.18 (29)`。
- 设置 → 解码与色彩 → `LUT 加载：portra400.cube: loaded 33³`；自检 `cube=33³ 表红值 101·193·214`；`0%` = 原片、`50%` 介于、`100%` 提亮发灰。
- 取景：套 Portra 400 后画面明显提亮、暗部发灰（不再压黑发红）；强度 0/25/50/75/100% 逐级变化；暗房点胶片即时生效。
- 风险提示：CPU 查表在取景路径每帧要做一次 `createCGImage` 读回 + 全幅三线性（1280 长边），可能掉帧；先保正确性，若确认画面正确再考虑把 Metal 通道加回来。


---

## 14. v1.0.19–v1.0.21：修复解析后的连锁问题（2026-12-31 19:50）

### v1.0.19（build 30，`89ba6f9`）

`CPUColorLUT` 的 mix 里 `graded`（0…1）忘了 ×255：level=100% 时输出落在 0…1 被量化成全黑（v1.0.18 真机「100% 全黑」）。改为 `graded * level * 255`；50% → `0.5·src + 0.5·graded·255`。离线：Portra 400 灰阶 64/128/192 在 100% 应得 R 101/193/214、50% 应得 83/161/203、0% 原值。

### v1.0.20（build 31，`1bae7bd`）

「套 LUT 0% 也黑」：0% 时 `applyLUT` 直接返回原图，套 LUT 与「原片」的唯一差别只剩选胶片时自动带上的 grain 0.16 / halation 0.22 / vignette 0.08 → 把 `LookSettings.cameraDefault` 与 `cameraLook(bySelecting:)` 里的这三项清零（胶片质感改为暗房里手动开），并加一次性迁移 `develop.filmTextureOffV1020`。

### v1.0.21（build 32，`0373564`，9,638,810 B，SHA-256 `8853e6fcd844df32758b7843fae4050c589c3e12cbf93dde3651157298b65da8`）

四个只读子智能体并行审查后的汇总修复：

| 来源 | 发现 | 修复 |
|---|---|---|
| 状态/加载链 | v1.0.20 的迁移只改了内存 `loaded`（init 里赋值不触发 `didSet`），flag 却置了 true → 旧 blob 的 grain/halation/vignette 下次启动原样回来 | 换新 key `develop.filmTextureOffV1020b`，迁移后先 `persistCameraSettings()` 再置 flag；同时清 `secondaryLookID` |
| 状态/加载链 | 胶片条点「已选中」的同一条胶片也会调 `chooseLookForCamera(id)`，把强度重置回 `defaultIntensity`（1.0） | `cameraLook` 同 look 保留当前 `primaryIntensity`（0% 不会被弹回 100%） |
| 质感滤镜 | `applyHalation` 用 `CIAdditionCompositing` + glow alpha=1；若设备上该混合是按 alpha 加权而非纯加，整幅会被 glow 取代（几乎全黑） | 换成 `CIColorKernel` 显式 `base.rgb + max(glow.rgb, 0)`，不再依赖混合模式语义 |
| LUT 解析 | 非 0..1 `DOMAIN_MIN/MAX` 的自定义 cube 重采样时把域值当单位坐标喂给 `sampleTable` | 先换算回单位坐标（内置 13 枚 0..1 不受影响） |
| 诊断 | 自检 `read()` 假设 `createCGImage(.RGBA8)` 的字节序与紧凑行距 | 重绘进显式 RGBX 缓冲再读 |

其余三个子智能体结论（CPU 字节算法 / 取景色彩链路 / grain·vignette）：在 v1.0.19 修复后**未发现**会让画面变黑的确定 bug；取景硬编码 sRGB 标签在默认（未开广色域，BT.709）下成立，风险留记（以后开 P3 需读 `CVImageBufferGetColorSpace`）。

### 待真机验证（v1.0.21 / 32）

- 设置 → 关于 `1.0.21 (32)`；设置 → 解码与色彩 `LUT 加载：portra400.cube: loaded 33³`、自检 `cube=33³ 表红值 101·193·214`，0% 原值 / 50% 中间 / 100% 101·193·214。
- 胶片条套 Portra 400：取景与成片明显提亮发灰；0% = 原片、25/50/75/100% 逐级变化；点同一条胶片不重置强度。

---

## 15. v1.0.22（build 33，`cff7cc7`）：套胶片默认曝光 −0.9 EV

**真机确认**：v1.0.21 后「可以正常显示了」，LUT 路径终于通了。
**新反馈**：室内套胶片画面过曝约 +0.8~+1 EV，手动把曝光拉到 −0.8~−1 才正常。

原因：spektrafilm 的印相 LUT 本身会把中间灰提亮（Portra 400 把 sRGB 128 → ≈193，约 +0.6 EV，再加其余通道 ≈ 一档），而 `cameraDefault` 原来还给 `+0.1 EV`。

改动：`LookSettings.filmExposureBias = -0.9`；`cameraDefault.exposure` 用它；`cameraLook(bySelecting:)` 选新胶片时 `exposure = look.defaultExposure + filmExposureBias`；一次性迁移 `develop.filmExposureBiasV1022`（仅当持久化 exposure ≥ −0.05，即用户没主动减过曝光时改为 −0.9，并写回磁盘）。自检读数不受影响（自检用 exposure 0）。

产物：v1.0.22 IPA 9638393 B，SHA-256 `63b372d59bff58f1ac6859f81d2856e4438b3612e56da3388cd023706c0732cd`，`dist/LumaFilm.ipa` 已替换。

---

## 16. v1.0.23（build 34，`9e18562`，run `52960973418` success）：曝光偏置移入 LUT 步骤

v1.0.22 把 −0.9 EV 写进 `exposure` 滑块，副作用：强度 0% 时仍带 −0.9 EV，0% 不再等于原片。

v1.0.23 修正：`LookSettings.filmExposureBias = -0.9` 只作用于 `RenderPipeline.applyLUT`（有 LUT 且强度 > 0 时对输入先 `CIExposureAdjust(-0.9)` 再查表）；0% 直接返回未曝光的原图。`cameraDefault.exposure` / `cameraLook` 恢复为 0 / `look.defaultExposure`；一次性迁移 `develop.filmExposureBiasV1023` 把 v1.0.22 写入的 −0.9 EV 撤销回 0（仅当 exposure 仍为 −0.9±0.06）。自检 50%/100% 组自动抵消 −0.9（读数仍 101·193·214），0% 组不变。

产物：IPA 9,639,130 B，SHA-256 `41f09f00186117a529fc0fc835b5c371ccd69e92645d13edaf1933491c1513db`，`dist/LumaFilm.ipa` 已替换并解包含 1.0.23 (34)。

---

## 17. 结案（2026-12-31 20:15）

用户真机确认 v1.0.23：**「OK 了」。** 胶片 LUT 取景与成片显示正常、室内曝光正常、0% 为原片、强度逐级生效。
`docs/HANDOFF-ACCEPTANCE.md` 台账已登记「真机验收通过」并将 `v1.0.23` 里程碑标为已验收。

遗留（非阻塞，留给后续版本）：不同胶片的 LUT 提亮斜率可能不同（可按 look 调 `defaultExposure`）；CPU 查表在取景路径每帧一次 `createCGImage` 读回 + 全幅三线性，可能掉帧（确认后再优化或把 Metal 通道修好加回）；取景色彩标签硬编码 sRGB（开广色域前需读 `CVImageBufferGetColorSpace`）；HDR 重影、镜头切换延迟等既有项。

---

## 18. v1.0.24（build 35）：体验与性能批次

`v1.0.23` 验收通过后的下一批改动（此前都在工作区未构建，`1c23165` 为本地存档提交）：

| 项 | 改动 |
|---|---|
| 取景 CPU LUT 提速 | `CPUColorLUT.apply` 由 `createCGImage` + `CGContext.draw` 两次全幅拷贝改为一次 `CIContext.render(_:toBitmap:rowBytes:bounds:format: .RGBA8, colorSpace: sRGB)` 直接进字节缓冲 |
| HDR 运动重影 | `HDRFusion` 增加分块运动掩码：256 px 代理上 16×16 tile 的 NCC（基线 0 帧 vs ±2 EV 帧），不一致的 tile 生成掩码传给 `hdrFuse` kernel，运动处只用 0 EV 基准帧（无重影），静止处保持多帧 HDR |
| 镜头切换延迟 | `CameraModel` 抽出 `applyPhotoOutputMaxDimensions()` 并入切镜头 / ProRAW 重启用配置块，一次切换 1 次 `begin/commitConfiguration`（原 2–3 次） |
| 取景框去液态玻璃 | look 徽章、变焦条（`ZoomControl` 的读数/挡位圆、去掉 `GlassEffectContainer`）改实色（`solidPill` 等修饰符，`Theme.swift`）；其余（顶栏、强度面板、chips、± 按钮、各 sheet）玻璃全部保留 |
| 变焦条改原生相机样式 | `ZoomControl` 改为圆形挡位（38 pt），选中琥珀实心圆 / 未选半透明黑圆；拖动或停在两挡之间时最近圆显示实时倍率并高亮 |
| 按钮点击可靠性 | EV ± 与强度 ± 的点击区从 28/30 pt 扩到 38 pt + `contentShape`；强度 chips 整块 `contentShape`；`setPrimaryIntensity` 容差改严格比较 |
| 虚拟多摄（后摄） | `discoverLenses(.back)` 优先返回**一个**虚拟设备（`.builtInTripleCamera` → `.builtInDualWideCamera` → `.builtInDualCamera` → `.builtInWideAngleCamera`），挡位共用该 device（id `uniqueID#factor`）；`applyZoom` 同 device 只设 `videoZoomFactor`（点按 ramp / 拖动直写），不再 `reconfigureInput`；`rawZoom(forDisplay:lens:)` 处理「虚拟设备 raw 相对最广 constituent」换算；`cappedStops` 按 `maxAvailableVideoZoomFactor × base` 裁剪挡位 |

产物：v1.0.24 IPA 9,644,001 B，SHA-256 `851ce38771317cd6769e959936fc2cd4d3f658cfa6b51f983433fe3da7bbd50b`，版本 1.0.24 (35)，`dist/LumaFilm.ipa` 已替换。

真机待验证：虚拟多摄下的 0.5×–长焦无缝变焦、ProRAW/48MP/闪光/HDR、对焦、EV、前后摄切换；HDR 运动场景重影改善；取景帧率。若虚拟多摄有异常可回滚到 `1c23165`（独立物理镜头 + 单次 session 重配）。

---

## 19. v1.0.25（build 36，`7b38d9a`，run `52971616245` success）：主题 / 拍摄记录 / 拍照提速 / 48MP

`v1.0.24` 真机反馈「变焦可用目前没发现问题」，另报「按钮点击失效要多点几次」「ProRAW 下 48MP 是灰的」。本轮一次性打包：

| 项 | 改动 |
|---|---|
| 玻璃按钮点击 | `makeGlass` 不再调用 `Glass.interactive()`（iOS 26 的交互式玻璃会抢触摸，叠在其上的 SwiftUI Button 偶发吞点击）；`glassPill/Circle/RoundedRect` 三个分支加整块 `contentShape(Rectangle())`；EV ± 与强度 ± 的点击区 38 pt；`setPrimaryIntensity` 严格比较 |
| ProRAW 48 MP | 虚拟多摄的 `activeFormat.supportedMaxPhotoDimensions` 只报 24 MP → `captureSpec()` 改为读物理主摄（`.builtInWideAngleCamera`）的 supported 列表，12/24/48 选项回来；`usableDimension()` 按 `currentPhysicalDevice()`（<0.95× 超广 / ≥ 长焦挡 长焦 / 其余主摄）各自 `supportedMaxPhotoDimensions` 校验，不支持则降级到该镜头最大档；新增 `physicalBackDevices()` 缓存 |
| 拍照等待 | `isCapturing` 只在「按下快门 → 帧到位」为 true；冲洗（RAW 解码 → 全幅渲染 → 编码 → 相册）进后台**串行链** `enqueueDevelop`，新状态 `isDeveloping`（缩略图上小转圈）；`PhotoExporter.savePairToPhotoLibrary` 把成片 + 原片放进同一次 `performChanges` 提交；`CaptureProcessor.develop/developBracket` 增加 `rollID` 并在保存前 `RollArchive.write` |
| 拍摄记录 roll | 新增 `Features/Camera/RollArchive.swift`：`Application Support/LumaFilm/Roll/` 存 `<id>.jpg`（成片缩到长边 1600）、`<id>-thumb.jpg`（150 px）、`roll.json`，上限 60 条（超出删最旧）；`CameraModel.roll: [RollItem]`（`developing/ready/failed`），`review(for:)` 按需读盘；`CameraScreen` 的快门左下角改为打开 `CaptureRollSheet`（两列 `LazyVGrid`，冲洗中显示「正在冲洗」占位、失败显示「冲洗失败」，点开成片详情 `CaptureReviewSheet` 标题改「成片」）；**只收录成片，原片/DNG 只在系统相册** |
| 胶片条 | 只显示文字、去掉色块 swatch；按用户要求恢复液态玻璃（`glassPill`，选中 = 琥珀着色玻璃 + `onAccent` 字，未选 = 普通玻璃），条高 40；`LookSwatch` 仍用于暗房/胶片页 |
| 米白主题 | `AppTheme`（`.dark` 暗房 / `.cream` 米白，`colorScheme`）+ `ThemeColors` 动态 `UIColor`；`Palette` 全部 token 改为动态色，新增 `onAccent`（强调色上的文字：暗房近黑 / 米白暖白）、`canvas`、`finderText/finderSecondary/finderFill/finderStroke`（取景器/照片上浮层固定浅字）；`ThemeChrome.apply()` 设置 `UITabBarAppearance`；`AppModel.theme` 持久化 `ui.theme`；`LumaFilmApp` 用 `app.theme.colorScheme` 设 `preferredColorScheme`；`RootView` 去掉固定 `.dark`；`Info.plist` 移除 `UIUserInterfaceStyle=Dark` 与 `UIStatusBarStyle`；`LaunchBackground` 加 light 变体（米白 `#F1E9D8`）；设置页新增「外观」卡（`themeCard` 带 `previewHexes` 色板预览）；全局把琥珀底上的 `Palette.ink` 前景换成 `Palette.onAccent`，取景器浮层文字换 `finderText/Secondary`，暗房画布用 `Palette.canvas` |

**米白色值（取自 logo 截图采样）**：底 `#F1E9D8`、卡片 `#FAF5E9`、raised `#EAE1CD`、raisedHigh `#DFD4BD`、主文字 `#101519`、次文字 `#5B5448`、三级 `#8A8172`、强调（陶土橙）`#B9663F`、深强调 `#97502F`、点缀（雾蓝）`#6C99AC`、danger `#C0492F`、onAccent `#FBF6EC`；logo 原色：近黑 `#101519`、紫 `#4A4360`、陶土 `#B9663F`、桃 `#E8BA8A`、雾蓝 `#7AA3B5`、米白 `#ECE4D6`。

产物：v1.0.25 IPA 9,730,940 B，SHA-256 `fca201b9f27635ca5bf3bd9116c2adf86388fd39c8b057abd209ad54bad1d2e0`，版本 1.0.25 (36)，`dist/LumaFilm.ipa` 已替换；解包含 13 枚 LUT、`default.metallib`、`RollArchive` / `CaptureRollSheet` / `AppTheme` / `正在冲洗` / `米白` / `onAccent` / `virtualLenses` / `CPUColorLUT`。

真机待验证：
- 设置 → 关于 `1.0.25 (36)`；设置 → 外观切「米白」→ 全部页面 + 底栏 + 状态栏变米白，切回「暗房」恢复，重启保持；玻璃按钮（格式面板 / 强度 chips / EV ± / 胶片条 / 外观卡）外观不变且一击即中。
- 相机：ProRAW 48 MP 在 1× / 0.5× / 长焦位可选并出 48 MP（若某镜头不行会降级到其最大档；若 `AVCapturePhotoSettings` 在虚拟设备下直接报错，把报错文字发来，预案是「虚拟设备以自身 activeFormat 最大档为准」）；连按快门不再等冲洗；缩略图小转圈 → 冲洗完成更新；拍摄记录两列网格、冲洗中「正在冲洗」、点开成片 / 分享、不出现原片、重启保留（上限 60）。
- 已知风险：`UIUserInterfaceStyle` 移除后深色主题由 `preferredColorScheme` 驱动；若个别系统控件/键盘在暗房主题下色彩不对再调。取景器内浮层（徽章、变焦圆、缩略图转圈）刻意固定浅字，不随米白主题变深。

---

## 20. v1.0.26（build 37，`1a4796c`，run `52973506317` success）：修 v1.0.25 启动闪退

**崩溃日志**（用户提供 `LumaFilm-2026-12-31-212414.ips`，1.0.25 / 36）：`EXC_CRASH / SIGABRT`，`objc_exception_throw` 来自 `-[AVCapturePhotoOutput setMaxPhotoDimensions:]`，调用栈 `CameraModel.configureSession()` → `closure #1 in prepareAndRun()`（`com.lumifilm.camera.session` 队列）。asi：`abort() called`。

**根因**：v1.0.25 为了让 ProRAW 48 MP 回来，把 `captureSpec()` 的分辨率列表改成读**物理主摄**的 `supportedMaxPhotoDimensions`（含 8064×6048＝48 MP），并在 `configureSession()` 里把 48 MP 写进 `photoOutput.maxPhotoDimensions`。但会话输入是**虚拟多摄**（`.builtInTripleCamera`），它的 `activeFormat.supportedMaxPhotoDimensions` 只列到 24 MP（5712×4284）；AVFoundation 对 `maxPhotoDimensions` 的 setter 会校验该列表，不在列表里就抛 `NSException` → abort，安装后第一次打开、相机一配置就闪退（启动画面是新的浅色 `LaunchBackground`，所以看起来是「米白背景闪一下就没」）。
Apple DTS 论坛也确认：48 MP 档只存在于**物理广角设备**的格式里（虚拟设备没有含 48 MP 的格式），所以只要输入是虚拟多摄就拿不到 48 MP。

**修复（`CameraModel.swift`）**：
- `captureSpec()` 回到 `activeDevice.activeFormat.supportedMaxPhotoDimensions`（虚拟多摄 → 12 / 24 MP；48 MP 在选择虚拟多摄时不可选，即回到 v1.0.24 的档位）。
- 新增 `activeSupportedDimensions()` 与 `clampedPhotoOutputMaxDimensions(_:)`：精确匹配 → 否则取不超过请求值的最大档 → 否则最小档。
- `usableDimension()`、`configureSession()` 的上限写入、`applyPhotoOutputMaxDimensions()`、`syncPhotoOutputMaxDimensions()` 全部经过该夹取；任何地方都不会再把不支持的尺寸交给 `AVCapturePhotoOutput` / `AVCapturePhotoSettings`。
- 删除不再使用的 `physicalBackDevices()` / `currentPhysicalDevice()` / `backPhysicalDevices`。

**遗留 / 选择**：当前「无缝变焦（虚拟多摄）」与「48 MP ProRAW（需物理主摄设备）」在 AVFoundation 层面二选一。v1.0.26 选的是前者（最高 24 MP ProRAW / 24 MP 标准）。若要 48 MP，需要做「48 MP 模式」：在格式面板选 48 MP 时把会话输入切到物理主摄（变焦退回主摄的数码变焦），选回 12 / 24 MP 或切到前后摄时再切回虚拟多摄——待用户决定是否要做。

产物：v1.0.26 IPA 9,732,393 B，SHA-256 `e2ed4c0fd23a87f0cbd6301469b45b0b90c45598973229dccd48805d3ffe7783`，版本 1.0.26 (37)，`dist/LumaFilm.ipa` 已替换；解包含 13 枚 LUT、`default.metallib`、`clampedPhotoOutputMaxDimensions` / `RollArchive` / `CaptureRollSheet` / `AppTheme` / `virtualLenses` / `CPUColorLUT`。

真机待验证：覆盖安装 v1.0.26 能正常启动；设置 → 关于 `1.0.26 (37)`；米白 / 暗房主题、外观卡、拍摄记录、玻璃按钮、拍照提速、变焦无缝等 v1.0.25 的其余改动照常；格式面板 48 MP 显示为不可选（符合预期）。

---

## 21. v1.0.27（build 38，`16dbcfd`）：48 MP 模式 / 拍照提速 / 拍摄记录全幅成片

### 1) 48 MP 模式（物理主摄输入）

- `CameraModel` 新增 `mainHighResOption`（物理主摄 `activeFormat.supportedMaxPhotoDimensions` 里 > 30 MP 的档，即 8064×6048；无 48 MP 主摄为 nil）与计算属性 `offeredRawOptions`（当前设备档位 + 48 MP 主摄档 + 24 MP 虚拟多摄档，保证两种模式下 12/24/48 都可选）。
- `setHighResolutionMode(_:)`：`wants48MPMode = preferProRAW && !hdrEnabled && rawMegapixelsChoice == 48 && cameraPosition == .back`，由 `CameraScreen` 在 `onAppear` / `onChange` 调用。进入时 `reconfigureBackLenses()` 把后摄输入切到物理主摄（`physicalMainLens()` 返回单镜头列表，`digitalZoomStops` = 1×/2×/4×/8× 按 `maxAvailableVideoZoomFactor` 裁剪，当前倍率夹进新范围并保号，例如 4× 变主摄 4× 数码变焦、0.5× 退回 1×）；退出（选 12/24、切标准、开 HDR、切前摄再切回等）切回虚拟多摄，`lenses` / `zoomStops` / `maxZoomFactor` / `zoomFactor` / `zoomReadout` 一并发布。
- 默认（未点选 48 MP）仍走虚拟多摄（`effectiveRawMegapixels` 的回退用 `camera.rawResolutionOptions.last`，不被新增的 48 选项带偏）；`toggleCamera` / `configureSession` / `switchTo` 都按 `highResolutionMode` 选 `backLenses(...)` 与对应 stops。

### 2) 拍照提速（冲洗仍后台串行）

- 每次请求的质量优先级按尺寸选（WWDC 2026 "Implement high resolution photo capture"）：12 MP 标准 → `.speed`；12 MP ProRAW、48 MP（单帧，`balanced` 即可出 48 MP）→ `.balanced`；24 MP（多帧融合，只有 `.quality` 能给）→ `.quality`。
- `configureSession` 里打开 `isResponsiveCaptureEnabled`（若 `isResponsiveCaptureSupported`，前后张重叠：上一张进入处理后即可拍下一张）与 `isFastCapturePrioritizationEnabled`（若支持；连拍时把质量档自适应降到 balanced）。两者 iOS 17.0+。
- 快门解锁点提前：`PhotoCaptureProcessor` 新增 `onCaptureStage`，在 `photoOutput(_:didCapturePhotoFor:)`（曝光完成）即 `isCapturing = false`，不再等 `didFinishCaptureFor`；`isCapturing` 仍作为失败兜底在完成回调里清零。
- 新增 `preparePhotoCapture(preferRAW:targetMegapixels:)` 调 `photoOutput.setPreparedPhotoSettingsArray([预置 settings])` 预分配高分辨率管线（尺寸 + 优先级与后续实际请求一致）；`CameraScreen` 在格式面板相关值变化、进入/退出 48MP、`onAppear` 时调用 `prepareCapturePipeline()`。

### 3) 拍摄记录网格显示整幅胶片成片

- `RollArchive.write(review:id:)` 改为内部生成整幅预览 `makeThumbnail(from:)`（长边 600、保持原始比例，不再 150 px 方形中心裁切）；`CaptureProcessor` 两处调用同步。
- `RollCell` 卡片改 3:4，图片 `scaledToFit()`，显示完整成片；点开仍是 1600 px 成片详情。
- `CameraModel.loadRollFromArchive()` 加载旧记录时若缩略图短边 < 400（旧 150 px 方形），从归档的 1600 px 成片重建全幅预览并覆盖。

产物：v1.0.27 IPA 9,745,016 B，SHA-256 `a812519174f0bc4113a254683ea532b0e062a7933f8378a5e99833a2f2c88b36`，版本 1.0.27 (38)，`dist/LumaFilm.ipa` 已替换；解包含 13 枚 LUT、`default.metallib`、`setHighResolutionMode` / `preparePhotoCapture` / `offeredRawOptions` / `onCaptureStage` / `makeThumbnail` / `clampedPhotoOutputMaxDimensions` / `RollArchive` / `AppTheme`。

真机待验证：
- 设置 → 关于 `1.0.27 (38)`；格式面板 → ProRAW 下 48 MP 可选；点 48 MP：取景轻微切一次（输入换到主摄），变焦条变 1×/2×/4×/8×（主摄数码变焦）；拍一张应得 48 MP ProRAW；点 12 或 24 → 切回虚拟多摄、变焦条回到 0.5×–8×；标准格式 / HDR / 前摄不触发 48MP 模式。
- 拍照手感：ProRAW 12 MP 与 48 MP 快门明显更快（曝光完成即解锁）；24 MP 融合仍偏慢（仅 `.quality` 可出 24 MP，属预期，想要更快选 12 或 48）；连按快门可重叠；`最近 12 MP 标准 .speed` 画质略降。
- 拍摄记录：网格显示整幅成片（3:4，不再方形裁切），旧记录缩略图会自动重建；点开 1600 px 成片正常。
- 回归：v1.0.25/26 的米白主题、变焦无缝、玻璃按钮、外观卡、HDR、前后摄切换。

---

## 22. v1.0.28 → v1.0.30：片边（新样式 + 默认开启）与相册为源的拍摄记录

### v1.0.28（build 39，`3c76345`）/ v1.0.29（build 40，`24734d5`）
初版「片边」：`Core/Render/FilmEdgeComposer.swift`（从公开规格独立实现，无第三方代码/数据）+ `CaptureRequest.filmEdge`，格式面板「片边」分区（开关 / 135·120 / 日期戳）。v1.0.29 收窄了上下留边。

### v1.0.30（build 41，`4596e77`，run `52989443236` attempt 3 success；前两次 attempt 因 macOS runner 排队 15 分钟被取消）

**片边重做（对照清晰参考图）**
- 近黑片基渐变（`#131314`→`#09090A`），橙色边字 `#E7814B`；无齿孔、无画幅描边、直角画幅；去掉右下角规格标签。
- 竖幅：右边带顺时针旋转 90°（自上而下读）——帧顶 6.7% 当前帧号；画幅 65% 处两块 `品牌` / `胶片名`（1.75 字高间距，开启日期时上移到 55%、日期 0.85 字号带橙光放在 90%）；帧底边印下一帧号（`46`）。左边带 28% / 70% 两颗向下橙色三角 + 第二颗下方 `⊢` 小标记。
- 横幅：对等横向条（帧号左上、下一帧号右上、品牌+胶片名居中、底边两颗向右三角 + `⊢`）。
- 品牌来自 `FilmLook.brand`（`KODAK` / `FUJIFILM`），名称来自 `FilmLook.name`（`PORTRA 400`）；「原片」单块 `LUMAFILM 400`。
- 片边改为**默认开启**（`capture.filmEdgeEnabled = true`）；胶片条行最右加常驻「片边」小胶囊开关（琥珀 = 开）；画幅 / 日期戳仍在格式面板。

**拍摄记录（roll）改为以系统相册为源**
- `PhotoExporter.savePairToPhotoLibrary` 返回成片资产的 `localIdentifier`；`CaptureProcessor.Outcome.assetIdentifier` → `RollItem.assetIdentifier` → `roll.json` 只存该 id。
- 不再往沙盒写第二份图 / 缩略图 / `-thumb.jpg`，也不再使用 NSCache；旧（≤ v1.0.30）记录继续从沙盒文件读取，旧的 `-thumb.jpg` 加载时清理。
- `RollArchive` 增加 PhotoKit 访问：`requestImage(assetID:targetSize:)`（网格 1000px、快门 300px、详情预览 1600px）、`requestFullImage(assetID:)`（`PHImageManagerMaximumSize` + `resizeMode .none`，失败回退 2400px）、`aliveAssetIDs(_:)`、`canReadLibrary`。全部 `isNetworkAccessAllowed = false`：iCloud 优化存储时本地是什么版本就读什么。
- 网格 `RollPreviewImage(item:maxPixel:)` 与详情 `CaptureReviewSheet(item:)` 改为从相册读；详情先显示 1600px 预览再换全分辨率原图，`ZoomableImageView`（`UIScrollView`）支持双指缩放至适配尺寸的 6×、平移、双击切换适配 / 2.5×。
- 相册是唯一事实来源：用户删掉相册里的成片 → 记录同步消失。三处校验：启动 `loadRollFromArchive` 批量 `aliveAssetIDs`；`PHPhotoLibraryChangeObserver`（`CameraModel` 注册，`photoLibraryDidChange` → `pruneDeletedRollAssets`）；`CaptureRollSheet.onAppear`。
- App 内任何清理都不动相册：全项目无 `PHAssetChangeRequest.deleteAssets`；超出 60 条只丢索引条目（及旧版遗留沙盒文件）；卸载 App 也不影响相册。
- 移除 `CapturedReview` 与 `CameraModel.review(for:)`，详情直接用 `RollItem` 元数据。

产物：v1.0.30 IPA 9,819,274 B，SHA-256 `933066a2f839095853f849d34f7ec996fb175e939cccefef8e87365e49f96009`，版本 1.0.30 (41)，`dist/LumaFilm.ipa` 已替换；解包含 13 LUT、`default.metallib`、`FilmEdgeComposer` / `filmEdgeChip` / `assetIdentifier` / `pruneDeletedRollAssets` / `ZoomableImageView` / `PHPhotoLibraryChangeObserver` / `requestFullImage`。

真机待验证：
- 格式面板 / 胶片条右侧「片边」默认亮起；拍一张（ProRAW 12MP 或标准）→ 相册成片与拍摄记录都带新片边（黑底、橙色竖排帧号 + 品牌/胶片名 + 下一帧号、左侧双三角）；关闭「片边」再拍 → 无片边。
- 拍摄记录网格：小图清晰（来自相册成片原图），点开可双指缩放原图、分享为全分辨率；在系统相册删除某张成片 → 回到 App 拍摄记录该条消失；开启 iCloud 优化存储时本地版本照常显示（不强制下载）。
- 原片 / DNG 在相册保留且不受 App 操作影响；旧（v1.0.29 及之前）记录仍能显示。
- 片边默认开启后单张成片画布尺寸增加（135 竖幅约 +9% 宽、+4% 高，上限 6000 长边），48MP ProRAW 冲洗时间略增属预期。

---

## 23. v1.0.31（build 42，`26d64dc`，run `52995891503` success）：修详情缩放初始比例 + 去掉重复片边按钮

真机反馈（v1.0.30）：
1. **拍摄记录 → 成片详情打开时只显示原图一角、比例不对**：`ZoomScrollView` 初始 `zoomScale = 1`（= 原图像素 1:1），`layoutSubviews` 只处理了 `zoomScale < fit` 的情况（`if zoomScale < fit - 0.001 { zoomScale = fit }`），而 1 > fit，永远不会缩到适配比例 → 大图（如 4000+ px 的带片边成片）按 1:1 像素显示被裁掉。修复：`ZoomScrollView` 记录未变换的 `imageSize`（缩放时 `imageView.frame` 会被 UIScrollView 改掉）、`hasFitted` / `fittedBoundsSize`；每次换图或 bounds 尺寸变化时强制 `zoomScale = fit`（整幅可见），再用 `imageSize * zoomScale` 居中；`setImage` 先重置 `transform`。双指最大 `max(fit*6, 1.0)`（大图可看到 1:1 像素），双击在适配与 2.5× 间切换。
2. **片边快捷胶囊多余**：胶片条右侧的「片边」小按钮删除（格式面板 / PRORAW 面板已有完整「片边」分区），`controls` 恢复为 `EV → 胶片条 → 快门`。默认开启与格式面板开关保持不变。

产物：v1.0.31 IPA 9,808,184 B，SHA-256 `cf68324644229e40747f546d5fee3fab301bf0a6907412e5a3ae5f6013aa417c`，版本 1.0.31 (42)，`dist/LumaFilm.ipa` 已替换；解包含 `ZoomScrollView` / `fittedBoundsSize` / `FilmEdgeComposer` / `assetIdentifier`、13 LUT、`default.metallib`；`filmEdgeChip` 已不存在。

待真机：拍摄记录点开成片整幅按比例显示、双指可放大到 1:1、双击切换；相机页胶片条右侧不再有片边按钮，格式面板内片边开关/画幅/日期照常。

---

## 24. v1.0.32（build 43，`47b9a25`，run `52999069589` success）：Locked Camera Capture 扩展（相机控制键启动）

需求：让 LumaFilm 像 Instagram / Lumi 400 一样出现在 iPhone 16+ 的「设置 → 相机 → 相机控制 → 启动相机」列表，按 Camera Control 快速启动。

机制（Apple 唯一公开路径，无 Info.plist 开关或 entitlement 可直接注册）：主 App 必须内嵌一个 **Locked Camera Capture 扩展**（ExtensionKit，扩展点 `com.apple.securecapture`），且 App 已获相机权限，系统才会把 App 列入启动列表。

改动：
- 新增 `LumaFilmCapture/`（独立扩展目标 `LumaFilmCapture`，bundle id `com.lumafilm.app.capture`，iOS 18+）：
  - `Info.plist`：`EXAppExtensionAttributes.EXExtensionPointIdentifier = com.apple.securecapture`（Xcode 16 模板同款，`GENERATE_INFOPLIST_FILE=YES` 合并）。
  - `LumaFilmCaptureExtension.swift`：`@main struct LumaFilmCaptureExtension: LockedCameraCaptureExtension` → `LockedCameraCaptureUIScene { session in CaptureLaunchView(session:) }`；视图出现即调用 `session.openApplication(for: NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture))` 打开主 App（锁屏时系统先要求认证）；失败时显示「打开 LumaFilm」按钮重试。
  - `CaptureCameraView.swift`：`AVCaptureSession`（后置主摄）+ `AVCaptureVideoPreviewLayer` + `AVCaptureEventInteraction`（AVKit）保持扩展存活（系统会在数秒内终止没有活跃相机视图 / 未请求相机权限的拍摄扩展），按 Camera Control 或按钮重试打开主 App。
- `Tools/gen_xcodeproj.py`：支持第二目标 `LumaFilmCapture`（`com.apple.product-type.extensionkit-extension`，产品 `wrapper.extensionkit-extension`）、`Embed ExtensionKit Extensions` CopyFiles 阶段（`dstSubfolderSpec = 16`、`dstPath = "$(EXTENSIONS_FOLDER_PATH)"`、`RemoveHeadersOnCopy`）、目标依赖 / 容器代理、扩展构建配置（`APPLICATION_EXTENSION_API_ONLY=YES`、`SKIP_INSTALL=YES`、iOS 18.0、`INFOPLIST_KEY_CFBundleDisplayName="LumaFilm 拍摄"` 等）。
- `.github/workflows/ios-ipa.yml`：校验 `LumaFilm.app/Extensions/LumaFilmCapture.appex` 存在；打包时先对 appex `codesign --force --sign -` 再签主 App；`plutil -lint` 增加扩展 Info.plist。
- `Tools/verify_project.py` / `Tools/syntax_check_swift.py`：扫描范围加入 `LumaFilmCapture/`，校验 pbxproj 含扩展目标与嵌入阶段。

产物：v1.0.32 IPA 9,847,739 B，SHA-256 `22cc753cd3a0767d84342213fe557e5604f02aed16713396db1b29b9329652a6`，版本 1.0.32 (43)，`dist/LumaFilm.ipa` 已替换；解包含 `Payload/LumaFilm.app/Extensions/LumaFilmCapture.appex`（Info.plist：`com.lumafilm.app.capture`、`EXExtensionPointIdentifier=com.apple.securecapture`、`NSCameraUsageDescription`、显示名「LumaFilm 拍摄」；二进制 213,712 B，含 openApplication / CaptureEvent 符号）。

真机验证：
- 用 iloader 覆盖安装 v1.0.32（内嵌扩展需一并签名；若 iloader 报扩展 profile / 签名错误，把报错发来）。
- 打开一次 LumaFilm 并授予相机权限 → 设置 → 相机 → 相机控制 → 启动相机 应出现 LumaFilm（若未出现，退出设置重开或重启手机再试）。
- 选 LumaFilm 后按 Camera Control：扩展短暂显示实时取景并自动跳入 LumaFilm 主界面；锁屏时先面容 ID / 解锁。未自动跳转时可点「打开 LumaFilm」。

---

## 25. v1.0.33（build 44，`359c126`，run `53005186958` success）：补 `CameraCaptureIntent` —— 修「启动相机」列表不显示 LumaFilm

真机反馈（v1.0.32）：安装后 设置 → 相机 → 相机控制 → 启动相机 里没有 LumaFilm。

根因：v1.0.32 只内嵌了 Locked Camera Capture 扩展（`Extensions/LumaFilmCapture.appex`，负责设备锁定/按键时被系统拉起并承接，再 `openApplication(for:)` 跳进主 App），但**没有任何 App Intents**。iOS 18.2+ 的「启动相机」列表由系统从主 App 二进制里的 `CameraCaptureIntent` 元数据生成（`Metadata.appintents/extract.actionsdata` 中 `systemProtocols = ["com.apple.link.systemProtocol.CameraCapture"]`），并不是从 `com.apple.securecapture` 扩展是否存在推导的。解包 v1.0.32 IPA 确认其中没有 `Metadata.appintents`，App 源码里也没有任何 `CameraCaptureIntent`，所以系统没有可列出的条目——与 iloader 签名、扩展 Info.plist（与 Apple AVCam 样例一致，只有 `EXAppExtensionAttributes`）、设置缓存都无关。

改动：
- 新增 `Shared/LumaFilmCaptureIntent.swift`（同一份文件同时编进主 App 与 `LumaFilmCapture` 扩展两个目标，零 App 内部依赖）：
  - `struct LumaFilmCaptureIntent: CameraCaptureIntent`（`@available(iOS 18.0, *)`，主 App 部署目标仍为 iOS 17.0；扩展目标本身 18.0）：`typealias AppContext = LumaFilmCaptureContext`（`lookID: String?`）、`title = "LumaFilm"`、`description`、`@MainActor perform()` 返回 `.result()`。
  - 解锁状态按 Camera Control：系统在 App 内执行该意图并打开 LumaFilm 取景（元数据 `openAppWhenRun = true`，由框架自动设置）；锁屏状态仍由拍摄扩展承接再 `openApplication(for:)` 进 App。
  - Apple 要求 `CameraCaptureIntent` 同时包含在 App 目标、拍摄扩展目标（以及 Control Widget 扩展目标，若以后添加 Control Center / 锁屏控件）。
- `Tools/gen_xcodeproj.py`：新增共享源码目录 `Shared/`（`SHARED_DIR_NAME`）；同一 `PBXFileReference` 生成 App / 扩展两份 `PBXBuildFile`，分别加入两个目标的 Sources 阶段；顶层 `Shared` 群组 id 用独立 key（`uid("group-top", ...)`，避免与 `LumaFilm/.../Shared` 嵌套群组撞 id）。
- `Tools/verify_project.py` / `Tools/syntax_check_swift.py`：扫描范围加入 `Shared/`；校验共享源码进入两个目标、`Shared/LumaFilmCaptureIntent.swift` 存在且声明 `CameraCaptureIntent`。
- `.github/workflows/ios-ipa.yml`：打包前新增步骤校验 `LumaFilm.app/Metadata.appintents` 存在且包含 `LumaFilmCaptureIntent`（缺失直接失败，防止再发出没有意图元数据的包）。
- `project.yml` 同步版本号与 `Shared` 源；README / INSTALL-IPA 版本号与常见问题更新。

产物：v1.0.33 IPA 9,864,490 B，SHA-256 `5181d33818e47c97cd684a0b5235e5c7525225a48444b444291bc2125e06f3b1`，版本 1.0.33 (44)，`dist/LumaFilm.ipa` 已替换（首次 tag 运行 `53002830301` 在 macOS runner 排队 15 分钟被取消，重推 tag 后 run `53005186958` 2m49s success）。解包核对：
- `Payload/LumaFilm.app/Metadata.appintents/extract.actionsdata`：`actions.LumaFilmCaptureIntent`，`systemProtocols = ["com.apple.link.systemProtocol.CameraCapture"]`，`identifier = "LumaFilmCaptureIntent"`，`fullyQualifiedTypeName = "LumaFilm.LumaFilmCaptureIntent"`，`isDiscoverable = true`，`openAppWhenRun = true`，`availabilityAnnotations` iOS 18.0；主二进制含 `LumaFilmCaptureIntent` 符号。
- `Payload/LumaFilm.app/Extensions/LumaFilmCapture.appex`（`com.lumafilm.app.capture`，`EXExtensionPointIdentifier = com.apple.securecapture`）同样带 `Metadata.appintents`（含 `CameraCapture` 系统协议）与意图符号；主 App `Info.plist` 1.0.33 (44)、`MinimumOSVersion 17.0`。
- 13 枚 LUT、`default.metallib`、`_CodeSignature` 齐全。

真机验证：
- iloader 覆盖安装 v1.0.33（需已授予 LumaFilm 相机权限）。
- 打开一次 LumaFilm → 退出 → 设置 → 相机 → 相机控制 → 启动相机（单按 / 双按）→ 列表应出现 LumaFilm；若没有，退出设置重开或重启手机再看。
- 选 LumaFilm 后按 Camera Control：解锁时直接进入 LumaFilm 取景；锁屏时先面容 ID / 解锁，由拍摄扩展承接后跳入 LumaFilm。
- 若仍不出现：提供 设置 → 关于 显示的版本号（应为 1.0.33 (44)）与实际现象。

---

## 26. v1.0.34（build 45，`57174c0`，run `53006791974` success，被 v1.0.35 取代）→ v1.0.35（build 46，`3081b87`，run `53007633712` success）：Camera Control 硬件快门 + 启动后落到取景页

真机反馈（v1.0.33）：按键可以启动 LumaFilm，但没法拍照。

根因（两处）：
1. **主 App 从未接入硬件拍摄事件**：`CameraScreen.capture()` 只绑定在屏幕快门按钮上，App 内没有 `onCameraCaptureEvent` / `AVCaptureEventInteraction`，进入 LumaFilm 后按 Camera Control（或操作按钮 / 音量键）系统不会触发任何拍摄。
2. **启动落点**：`CameraCaptureIntent.perform()` 之前是空实现；拍摄扩展的 `openApplication(for:)` 交接带 `NSUserActivityTypeLockedCameraCapture`，App 也未处理。热启动时若 App 之前停在暗房 / 胶片 / 设置页后台，从相机控制键进来会停在原标签页且相机 session 处于 stop 状态，同样拍不了。

改动：
- `CameraScreen`：`import AVKit`；根视图挂 `.cameraControlCaptureEvent(isEnabled: camera.status == .running && app.tab == .camera)`（`View` 私有扩展内 `if #available(iOS 18.0, *)` 调 `.onCameraCaptureEvent(isEnabled:action:)`，iOS 17 为 no-op）；事件 `phase == .ended` → `captureFromCameraControl()`：`app.tab == .camera`、`camera.status == .running`、`!camera.isCapturing`、`!showRoll`、`!showPresets` 才调用 `capture()` —— 与屏幕快门同一路径（同一 `CaptureRequest`、片边帧号、ProRAW/HDR 设置、`capturePhoto` 内触感）。单 handler 同时覆盖 primary（Camera Control / 操作按钮 / 音量下）与 secondary（音量上），取景页音量键也作快门。
- `Shared/LumaFilmCaptureIntent.swift`：新增不带 iOS 18 限制的 `LumaFilmCameraControlLaunch`（`pendingKey = "camera.pendingCameraControlLaunch"`、`didRequestNotification = "com.lumafilm.app.cameraControlLaunch"`）；`perform()` 写入 `UserDefaults` 标记并 post 通知后返回 `.result()`。App Intents 元数据保持 `systemProtocols = CameraCapture`。
- `AppModel`：`handleCameraControlLaunch()`（`tab = .camera` + `camera.start()`）、`consumeCameraControlLaunch()`（读标记、清除、切换）。
- `RootView`：`.onAppear`、`scenePhase == .active`、`.onReceive(didRequestNotification)` 三处消费标记；`LockedCaptureHandoffModifier` 在 iOS 18+ 用 `.onContinueUserActivity(NSUserActivityTypeLockedCameraCapture)` 把拍摄扩展交接路由到 `handleCameraControlLaunch()`。
- **弱链接修正（v1.0.35）**：主 App 部署目标 17.0 但 `RootView` 引用 iOS 18 的 `LockedCameraCapture`，v1.0.34 产物里该框架被强链接（`LC_LOAD_DYLIB`），iOS 17 真机会在启动时 `dyld: Library not loaded` 崩溃。`gen_xcodeproj.py` 给 App 目标 `OTHER_LDFLAGS` 增加 `-weak_framework LockedCameraCapture`（所有使用点都在 `#available(iOS 18.0, *)` 内）。v1.0.35 解包核对为 `LC_LOAD_WEAK_DYLIB`（`_AVKit_SwiftUI` 本身已是弱链接）。

产物：
- v1.0.34（build 45）`57174c0`，run `53006791974` success，IPA 9,877,555 B，SHA-256 `4be22543bcf16f2508eb8e870582d8f02f5103e8e7bf9286e16c72736c859266` —— 因强链接问题被 v1.0.35 取代，未进 dist。
- v1.0.35（build 46）`3081b87`，tag `v1.0.35`，run `53007633712` success（排队约 6 分钟），IPA 9,877,640 B，SHA-256 `ad6aa812a60838f72c58c969546d037bd158c447df1ee487cdbf3014617df641`，已替换 `dist/LumaFilm.ipa`；解包核对 1.0.35 (46)、`Metadata.appintents` 仍含 `LumaFilmCaptureIntent`（`systemProtocols = com.apple.link.systemProtocol.CameraCapture`、`openAppWhenRun = true`）、App 二进制含 `camera.pendingCameraControlLaunch` / `onCameraCaptureEvent` / `LumaFilmCaptureIntent`、`LockedCameraCapture` 为 `LC_LOAD_WEAK_DYLIB`、扩展 `com.lumafilm.app.capture` 1.0.35 (46)。

真机验证：
- iloader 覆盖安装 v1.0.35（设置 → 关于 应为 `1.0.35 (46)`）。
- 按键启动 LumaFilm 后（解锁直进 / 锁屏认证后进），在取景页全按 Camera Control → 应拍照并冲洗（与点屏幕快门一致：片边、ProRAW/HDR、拍摄记录、相册成片）。
- 操作按钮 / 音量键在取景页也应能拍；拍摄记录 / 配方面板打开时按硬件键不误拍。
- 若 App 之前停在暗房 / 设置页后台，再从相机控制键启动应自动回到相机标签页并恢复取景；锁屏路径（扩展交接）同样。
- iOS 17 设备启动应正常（弱链接）。

---

## 27. v1.0.36（build 47，`2dfdad4`，run `53083241592` success）：拍摄扩展成为真正的锁屏拍摄体验（不解锁即可拍照入相册）

需求（用户）：原生相机可以在锁屏时被调用；LumaFilm 做到「锁屏不解锁直接拍，拍完再决定是否解锁进 App」。（v1.0.32–35 的扩展只是显示预览后立刻 `openApplication` 要求面容 ID 进主 App，锁屏状态下拍不了。）

做法：把主 App 的相机与胶片管线复用进 `LumaFilmCapture` 扩展，扩展内自带完整取景 / 快门 / 渲染 / 存相册：

- **`LumaFilmCapture/LockedCaptureView.swift`（新；替换旧 `CaptureLaunchView`，删除 `CaptureCameraView.swift`）**：
  - 复用 `CameraModel` + `PreviewFrameStore` + `CameraPreviewView`（Metal 渲染）+ `RenderPipeline`：取景实时套用当前胶片 LUT / 强度 / 效果；拍摄走与 App 相同的 `CaptureRequest`（ProRAW / 标准 / HDR 包围 / 片边 / 输出格式 / 保留原片 / 旋转裁剪等设置），`CaptureProcessor` 渲染后经 `PhotoExporter.savePairToPhotoLibrary` 直接写入系统相册（锁屏状态 PhotoKit 允许写），并记录到扩展容器内的 roll。
  - 屏幕快门 + 硬件快门：`.onCameraCaptureEvent(isEnabled: camera.status == .running)`（iOS 18+，扩展部署目标即 18.0），`phase == .ended` 触发 `capture()`；Camera Control 全按 / 操作按钮 / 音量键均可拍。拍摄中按钮转圈禁点；`isDeveloping` 显示「正在冲洗…」，成片入相册后提示「已存入相册」；`camera.errorMessage` 直接提示。
  - 顶栏：左侧胶片名 + 强度（如 `Portra 400 · 100%`），右侧「LumaFilm」按钮 → `session.openApplication(for: NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture))`：锁屏时系统先要面容 ID / 解锁再进主 App，取消则继续留在锁屏拍摄。底栏：居中快门，右侧前后摄切换。
  - 相机未授权 / 不可用时显示说明 + 「打开 LumaFilm」按钮；`.task { await start() }` 先读 intent appContext（look + 拍摄偏好）再 `camera.start()`；`.onDisappear` 停会话。
  - 扩展目标现有 `default.metallib`（`LUTShaders.metal` 一起编译），LUT 走 CPU 三线性主路径（沿用 App 现行管线）。
- **`AppModel.syncLockedCaptureContext()`**：把当前 `cameraSettings`（JSON 编码）与 `LumaFilmCapturePreferences`（`capture.outputFormat` / `preferProRAW` / `rawMegapixels` / `standardMegapixels` / `keepOriginal` / `hdrEnabled` / `filmEdgeEnabled` / `filmEdgeGauge` / `filmEdgeDate` / `filmEdgeFrame`）写入 `LumaFilmCaptureIntent.updateAppContext(...)`；在 `cameraSettings.didSet`、`AppModel.init` 末尾、`CameraScreen.onAppear` 与 `lockedCapturePrefsSignature` 变化时调用（App 与扩展容器隔离，appContext 是唯一共享通道，≤4KB）。
- **`Shared/LumaFilmCaptureIntent.swift`**：新增 `LumaFilmCapturePreferences`（Codable/Sendable）与 `LumaFilmCaptureContext { lookSettingsJSON: Data?, preferences }`（默认值 `= nil`；`LumaFilmCaptureContext` 不再限定 iOS 18，`CameraCaptureIntent` 仍 `@available(iOS 18.0, *)`）。intent `perform()` 不变（解锁直进 App 时设 pending 标记 + 通知）。
- **共享源码进扩展（`Tools/gen_xcodeproj.py`）**：新增 `CAPTURE_SHARED_APP_SOURCES`（21 个 App 源码：L10n / AppDirectories / Theme / CubeLUT / LUTModels / LUTLibrary / LookSettings / CPUColorLUT / ColorSpaceSetting / FilmEdgeComposer / HDRFusion / LUTRenderer / LUTShaders.metal / PhotoExporter / RenderPipeline / RenderService / CameraModel / CaptureProcessor / PreviewFrameStore / CameraPreviewView / RollArchive）以同一 `PBXFileReference` 额外加一份 capture `PBXBuildFile`；扩展 `Resources` 复制 `LUTManifest.json`（独立文件引用 `../LumaFilm/Resources/LUTManifest.json`）与 `LUTs` 文件夹引用（`../LumaFilm/Resources/LUTs`）；扩展构建配置加 `SWIFT_ACTIVE_COMPILATION_CONDITIONS = "CAPTURE_EXTENSION"`。
- **`CAPTURE_EXTENSION` 编译门控**：`ColorSpaceSetting.prepareOnMain()` 跳过 `UIApplication.shared`（扩展内固定 sRGB）；`RenderService.decodeWithLibRaw` 返回 nil（扩展不编 LibRaw C++，ProRAW / DNG 走 Apple `CIRAWFilter`）。
- **`verify_project.py`**：校验 `CAPTURE_SHARED_APP_SOURCES` 每个文件进入两个目标 Sources、`LUTManifest.json` / `LUTs` 两个 bundle 都带、pbxproj 有 `CAPTURE_EXTENSION`。**CI**：打包前校验 appex 内含 `LUTManifest.json` 与 13 枚 `.cube`。
- README / INSTALL-IPA 功能说明与版本号更新（锁屏免解锁拍摄用法）。

产物：v1.0.36 IPA 18,136,015 B（比 v1.0.35 大 ~8.3 MB：扩展自带 13 枚 LUT、metallib 与相机/渲染代码），SHA-256 `d62164ea5d3de4e48052045cce7c0f43fd53bc4ae5d2c6fb17456a1af2adb674`，版本 1.0.36 (47)；解包核对：
- App `com.lumafilm.app` 1.0.36 (47)、minOS 17.0、`LockedCameraCapture` 仍为 `LC_LOAD_WEAK_DYLIB`、`Metadata.appintents` 含 `LumaFilmCaptureIntent`（`systemProtocols = com.apple.link.systemProtocol.CameraCapture`）。
- 扩展 `Extensions/LumaFilmCapture.appex`（`com.lumafilm.app.capture` 1.0.36 (47)、minOS 18.0、`EXExtensionPointIdentifier = com.apple.securecapture`）：`LumaFilmCapture` 1,379,808 B、`default.metallib`、`LUTManifest.json`、`LUTs/` 13 枚 `.cube`、`Metadata.appintents`；二进制含 `CaptureRequest` / `CPUColorLUT` / `FilmEdgeComposer` / `LumaFilmCaptureIntent` 符号。

真机验证：
- iloader 覆盖安装 v1.0.36（关于应显示 `1.0.36 (47)`），确认 App 已获相机权限、相册权限（首次保存时若未授权会提示打开 App）。
- **锁屏状态**（熄屏/锁屏、避开面容）按 Camera Control → 直接进入 LumaFilm 拍摄界面（不弹面容 ID）：取景带当前胶片 LUT / 强度；点屏幕快门或全按 Camera Control（音量键 / 操作按钮同样）→ 「正在冲洗…」→「已存入相册」→ 相册出现成片（按当前 ProRAW/HDR/片边/格式设置；原片一并保存）；可连续拍多张、可切前后摄。
- 拍完点右上角「LumaFilm」→ 面容 ID / 解锁 → 进入完整 App（相机页）；取消认证则留在拍摄界面。
- 相机页 / 暗房 / 设置页后台时锁屏再按按钮，同样进入锁屏拍摄界面。
- 解锁状态下按 Camera Control 仍直接进主 App 取景，硬件键拍照同 v1.0.35。

---

## 28. v1.0.37（build 48，`8288e8a`，run `53087614670` success）：锁屏界面补「本次拍摄相册」+ 原生常用控件

需求（用户）：在 v1.0.36 锁屏免解锁拍摄的基础上，做我列出的两条——① 左下角最近一张缩略图 + 本次拍摄查看（点开全屏、左右滑动、双指缩放，退出扩展后本次记录清空但照片仍在相册）；② 拍摄中更多原生控件（闪光灯、前后摄、变焦、EV、定时器、切胶片、胶片强度、画幅）。

改动（仅扩展 `LumaFilmCapture/`，App 与渲染管线不动）：
- **`LockedSessionGallery.swift`（新）**：
  - `LockedShotThumbnail`：左下角缩略图，从相册成片资产读（`RollArchive.requestImage(aspectFill)`，禁网），缺省回退 `reviewImage` / `thumbnail`。
  - `LockedShotImage` + `LockedZoomImageView` / `LockedZoomScrollView`：全屏成片，`RollArchive.requestFullImage`（禁网、无占位则回退 2400px），双指缩放（fit 起始、最大 `max(fit*6, 1)`）+ 双击 2.5×（沿用 App `ZoomScrollView` 逻辑）。
  - `LockedSessionGallery`：`TabView(.page)` 左右滑动，左上关闭、顶部 `n / N` 计数、右上「LumaFilm」解锁按钮，底部说明「本次拍摄 · 完整相册与拍摄记录需解锁后查看」。只展示本次会话 `phase == .ready` 的成片（系统仅允许锁屏读本次会话写入相册的资产）。
- **`LockedCaptureView.swift`（重写，360→约 700 行）**：
  - 顶栏左「胶片 · 强度」胶囊变为按钮 → 展开 `lookPanel`：横向胶片 chips（原片 + 13 枚内置）与强度滑杆（0–100%）；选片逻辑照搬 App `cameraLook(bySelecting:from:)`（换片套默认强度/曝光、同片保留强度、纹理归零），锁屏内改动仅本次会话有效（不写回 App）；实时 `camera.syncPreview`。
  - `toolRow`：闪光灯（`cycleFlash`，HDR 时禁用变灰）、EV ±0.1 步进（`setExposureBias`，超 ±2 由模型夹取，非零显示琥珀色）、定时拍照（关 → 3 s → 10 s，倒计时大字，再按快门/硬件键取消，倒计时结束自动 `capture()`）、片边画幅 135/120 切换（写 `preferences.filmEdgeGauge`）。
  - `LockedZoomBar`：独立观察 `camera.zoomReadout` 的变焦档位胶囊（`zoomStops`，点按 `setZoom(stop, snapLens: true)`，当前档琥珀高亮）；预览上另外加 `MagnifyGesture` 双指变焦。
  - 底栏：左「最近成片缩略图」按钮（无成片时变灰占位）→ 打开本次会话相册；中快门；右前后摄切换（切换前取消倒计时）。
  - 硬件快门 `onCameraCaptureEvent` 与屏幕快门共用 `shutter()`：打开相册时忽略；倒计时中取消；定时开启时先倒计时。`readyItems` 变空自动关闭相册；`readyCount` 增加提示「已存入相册」。
  - 版本 1.0.36→v1.0.37（build 48），`project.yml` 同步。
- README / INSTALL-IPA：版本号与锁屏控件/相册说明更新（-20970 FAQ 行区分 v1.0.36 与 v1.0.37）。

产物：v1.0.37 IPA 18,247,499 B，SHA-256 `7302de9e7d3583a0c9ea41ff111c7cc5d1190d8010ad7c1549472fda3736db4d`，版本 1.0.37 (48)，`dist/LumaFilm.ipa` 已替换；解包核对：App `com.lumafilm.app` 1.0.37 (48) minOS 17.0、`LockedCameraCapture` 仍 `LC_LOAD_WEAK_DYLIB`、意图元数据 `CameraCapture` 正常；扩展 `com.lumafilm.app.capture` 1.0.37 (48) minOS 18.0，13 枚 LUT + `LUTManifest.json` + `default.metallib`，二进制 1,937,024 B，含 `LockedSessionGallery` / `LockedZoomScrollView` / `LockedZoomBar` / `LockedShotThumbnail` 符号。

真机验证：
- iloader 覆盖装 v1.0.37（应为 `1.0.37 (48)`）；锁屏按 Camera Control 进入拍摄界面。
- 拍 1–2 张 → 左下角出现最新成片缩略图 → 点击进入本次会话相册：左右滑动、双指缩放、双击放大、`n / N` 计数、左上关闭；退出扩展后重进记录清空但系统相册仍有照片。
- 顶栏胶片胶囊 → 展开胶片列表与强度滑杆：换胶片取景实时变化、滑杆调节强度、点「原片」回到无 LUT；改完仅本次会话有效（解锁进 App 后仍为 App 原设置）。
- 工具行：闪光灯切换图标（HDR 开启时置灰）；EV ± 使取景明暗变化并可拍出；定时选 3s/10s 后按快门出现倒计时并可取消/自动拍；画幅 135/120 切换成片片边画幅（片边开启时）。
- 变焦：点档位切换 0.5×/1×/2×…、双指捏合变焦、前后摄切换后档位随镜头更新。
- 无回归：锁屏拍摄成片仍带当前胶片/片边/ProRAW/HDR 设置；解锁路径与硬件快门同 v1.0.36。

---

## 29. v1.0.38（build 49，`0c5ecf5`，run `53090164085` success）：锁屏拍摄界面按 App 相机页重做（跟随暗房 / 米白主题）

真机截图反馈：锁屏拍摄界面纯黑底 + 半透明黑胶囊，跟应用内相机页不是一套设计（用户：「界面能美化吗，像应用内那样的」）。

改动（仅扩展界面 + 主题同步，不碰拍摄/渲染逻辑）：
- **主题同步**：`LumaFilmCaptureContext` 新增 `theme: String?`（`AppTheme.rawValue`，`"dark"` / `"cream"`）；`AppModel.syncLockedCaptureContext()` 写入 `theme.rawValue`，`theme.didSet` 也调用同步。`LockedCaptureView` 根视图 `.preferredColorScheme(theme.colorScheme)`，全部改用 `Palette` 动态 token（画布 / 卡片 / 文字 / 琥珀 / onAccent / hairline），暗房与米白主题下都与 App 一致；`Palette.ink` 画布与 Metal 取景底色 `#0C0C0F` 无缝。
- **布局对齐 App `CameraScreen`**：`VStack { topBar / viewfinder / controls }`，`Palette.ink` 背景；取景框按拍摄画幅 `fittedSize`（复用 App 的 `viewfinderAspect` 规则：旋转 + 裁切比）居中、圆角 24 + `Palette.hairline` 描边（原先全屏 letterbox 黑底消失）；硬件快门 `onCameraCaptureEvent`、双指变焦、倒计时、状态条保留在取景框内。
- **顶栏**：左 — 胶片胶囊（琥珀圆点 + `Portra 800 · 100%` + 滑杆图标，`glassPill`，仅选中胶片时显示，同 App 的 look 徽章）；右 — 「LumaFilm」解锁胶囊改为琥珀填充 `onAccent` 文字（主操作）。点击胶片胶囊打开风格强度面板。
- **控件区（取景框下方，App 同款顺序）**：
  - `exposureRow`：`EV` 小标 + 圆形玻璃 ± 按钮（28/38）+ 琥珀滑杆（-2…+2）+ 等宽读数（非零变琥珀），照搬 App。
  - 胶片条：`LookStrip` 同款横向 chips（原片 + 13 枚，34pt 高，选中琥珀填充 `onAccent`，其余 `raised` 玻璃胶囊），自动滚到当前胶片。
  - 工具行（锁屏自有，同 App 组件）：闪光灯圆形玻璃按钮（开启 = 琥珀；HDR 时 0.35 置灰）、定时胶囊（关 = 圆形图标；3s/10s = 琥珀填充胶囊）、片边画幅胶囊（135 中性；120 琥珀 = 「改动即琥珀」约定；片边关闭时 0.35）。
  - `shutterRow`：左 `raised` 圆角 13 缩略图框（`hairlineStrong` 描边，冲洗中叠 26pt 转圈，同 App）；中快门 78/62（`Palette.textPrimary`，拍摄中 `textTertiary` + `onAccent` 转圈）；右圆形翻转按钮（`glassCircle`，19pt 图标，50pt 热区）。
- **变焦条**：`LockedZoomBar` 重写为 App `CameraZoomBar` 同款圆形档位（38pt 圆、8 间距、`finderFill`/`finderStroke`、选中琥珀 + `onAccent`、档间显示实时值），并移植 `ZoomStopScale` 的对数标尺拖动微调（`LockedZoomScale` + 过档触感）；仍位于取景框底部 12pt，只观察 `zoomReadout` 避免整页重绘。
- **风格强度面板**：照搬 App `intensityOverlay`——暗幕 0.42 点击关闭；卡片（`glassRoundedRect(24)`、`Palette.surface`、`hairlineStrong`、阴影 26/12）含标题（琥珀点 + 风格强度 + 胶片名 + 18pt 等宽琥珀百分比）、− / 滑杆 / +、0/25/50/75/100% 预设块（10pt 圆角）、说明与琥珀「完成」胶囊。面板打开时屏幕与硬件快门均忽略（`shutter()` guard `!showIntensity`）。
- **状态与提示**：冲洗 / 已存入相册 / 报错改为取景框顶部居中 `solidPill(finderFill/finderStroke)` 胶囊，冲洗时带小转圈；倒计时数字 `Palette.finderText`。
- **权限 / 不可用页**：照 App `statusCard` 风格——`Palette.ink` 画布 + `camera.fill` 图标（`textTertiary`）、「需要相机权限」16 semibold、说明 13 `textSecondary`、琥珀「打开 LumaFilm」胶囊、底部 11pt 提示「在 App 中允许相机权限后，锁屏即可直接拍摄」。
- **本次会话相册（`LockedSessionGallery`）**：照 App 「成片」复核页——`Palette.ink` + 衬线 22pt 标题「本次拍摄」+ 12pt 副标题、玻璃圆形关闭按钮（36）、圆角 18 图片卡片（`TabView` 分页，`LockedShotImage` 背景改为 `Palette.ink` 画布）、顶部 `n / N` 胶囊、底部琥珀 48pt「解锁进入 LumaFilm」按钮；加载圈改琥珀。
- `Tools/gen_xcodeproj.py` / `project.yml` 版本 1.0.38 (49)；README / INSTALL-IPA 同步（锁屏界面说明与 FAQ）。

产物：v1.0.38 IPA 18,341,857 B，SHA-256 `50191c1ea16ac35da356d01458f56e8e13790ecaae0c52beb2f02033339c5597`，版本 1.0.38 (49)，`dist/LumaFilm.ipa` 已替换；解包核对：App `com.lumafilm.app` 1.0.38 (49) minOS 17.0、`LockedCameraCapture` 仍 `LC_LOAD_WEAK_DYLIB`、`Metadata.appintents` 含 `LumaFilmCaptureIntent`（CameraCapture）；扩展 `com.lumafilm.app.capture` 1.0.38 (49) minOS 18.0，13 枚 LUT + `LUTManifest.json` + `default.metallib`，二进制 2,408,880 B（含 `风格强度` / `本次拍摄` / `解锁进入 LumaFilm` / `需要相机权限` / `LockedZoomScale` 符号）。

真机验证：
- iloader 覆盖安装 v1.0.38（设置 → 关于 应为 `1.0.38 (49)`）。
- 锁屏按 Camera Control：界面应为 App 相机页风格（暗房主题 = 深色画布 + 圆角取景框 + 玻璃胶囊 + 琥珀点缀；若 App 设为米白主题，锁屏界面应同为米白纸感）。先打开一次 App 让主题同步（切换主题后锁屏生效）。
- 逐项确认：顶栏胶片胶囊 → 风格强度面板（滑杆 / ± / 预设 / 完成）；胶片条切换胶片实时变化；EV 滑杆与 ±；闪光灯 / 定时 3s / 画幅 120；圆形变焦档点按与左右拖动微调、双指变焦；快门 / 翻转 / 左下缩略图 → 本次拍摄相册（滑动、双指缩放、n/N、关闭、琥珀解锁按钮）。
- 无回归：拍摄成片（胶片 / 片边 / ProRAW / HDR）照旧；解锁进 App 路径照旧。

---

## 30. v1.0.39（build 50，`b6693c2`，run `53092740992` success）：HDR 重做 —— 修「没有 HDR 效果 + 雾蒙蒙」

真机反馈（v1.0.38，HDR 开启）：成片没有 HDR 效果，画面像糊了一层雾。

根因（`HDRFusion` 旧融合核）：旧 kernel 用宽峰高斯权重 `exp(-((v-0.5)²)/0.08)` 对三帧加权后归一化到 0 EV 基准曝光（`a*4·wa + b·wb + c*0.25·wc)/sum`）。数学上只要一帧未削波，它重建的辐射度就等于 0 EV 帧；所以除高光/暗部削波处外，结果 ≈ 基准帧原样。旧核仅有两处可见改动：① 末尾 `pow(ld, 0.94)` 把暗部线性提亮（sRGB 10%→11.8%，15%→17.4%）——没有锚定 0，等效加了一层灰；② `cap=0.8 + 0.2*(1-exp(-over*0.9))` 把削波高光压成 ~0.96 的平灰（1.0→0.96 sRGB 约 252→246，大片过曝区变成灰白）。无头模拟（`build/hdr_sim.py`，合成 4 EV 场景三帧 ±2EV 8bit sRGB 量化后跑新旧核）：旧核 vs 基准——墙面 88.3→94.3、暗块 24.7→28.3、天空 236.3→223.9（纯白变平灰），与「没效果 + 雾」完全吻合。

新融合（`LumaFilm/Core/Render/HDRFusion.swift`）：
- **信任度加权**（取代中间灰偏好）：各帧在 gamma 空间算置信度——`(1 - smoothstep(0.94,0.995,max)) * smoothstep(噪声门限)`，削波或近黑即 0。权重：基准帧 `wb = confB + m`；−2 EV 帧 `wa = 1.25 * smoothstep(0.76,0.92,gb) * confA * (1-m)`（基准快削波时接管高光）；+2 EV 帧 `wc = 1.25 * (1 - smoothstep(0.13,0.36,gb)) * confC * (1-m)`（基准接近噪声底时接管暗部）；运动块（NCC 掩码 m→1）退回基准帧防重影。注意 `smoothstep` 边缘序升序（GLSL 对降序未定义）。
- **对齐帧边界**：平移对齐后的 −2EV/+2EV 帧在自身范围外采样为透明（a=0），kernel 用 `step(0.5, alpha)` 逐像素剔除，不再出现移边后黑边压暗；三帧全削波（如高光耀点）回退 `a*4.0`（无 −2EV 帧处回退基准值）。
- **锚定 0 的平滑色调映射**：`mapped = (h + 4.1h²)/(1 + 1.36h + 4.18h²)`（导数恒正、单调）：F(0)=0、F'(0)=1（黑仍黑，无灰雾）；h=0.18→0.227（中段略提亮）、h=0.5→0.56、h=1→0.78、h=2→0.90、h=4→0.95（−2EV 高光头显影成可见渐变，而非削平）；无额外 `pow` 抬暗。
- **局部对比**：`detailKernel` 在色调映射后做小半径 unsharp（半径 = 短边 0.8%，强度 0.15）：`tone + 0.15*(tone - blur)`，clamp 0..1；大半径 1.5% 试过会在建筑/窗框边缘留暗晕，改小半径 + 0.15 后无明显光晕（模拟 `zoom_halo.png` 核对）。
- 模拟对比（`build/hdr_sim.py` + `build/hdr_sim_out/`）：基准 vs 旧 vs 新——新核天空 236→218 且保留渐变、椭圆中段 144→160、墙面 88→96、暗块仍 25.8（不发灰）。CIGaussianBlur 在 `hdrContext` 的 extended linear 工作空间执行，再接 detail kernel，再由 `fuseHDR` 编码 sRGB 进胶片管线。

产物：v1.0.39 IPA 18,343,708 B，SHA-256 `af0af508a7b217aaa2cf64e2fe34b115b3486f6efc5dbd94b32dd2a7683da4d3`，版本 1.0.39 (50)，`dist/LumaFilm.ipa` 已替换；解包核对 App 1.0.39 (50) minOS 17.0、appex 1.0.39 (50) minOS 18.0、意图元数据与 13 LUT 完整；App 与 appex 二进制均含新 kernel 字符串 `hdrDetail` / `4.18`（扩展也编了 HDRFusion）。

真机验证：
- iloader 覆盖安装 v1.0.39（设置 → 关于 应为 `1.0.39 (50)`）。
- 拍摄格式面板开启「HDR 多帧」→ 拍一张亮暗反差场景（如室内朝窗）：成片高光区（窗外）应有渐变与细节而非白成一片/灰膜，暗部更亮且黑位不灰；与关闭 HDR 同场景对比应有明显差别，不再「雾蒙蒙」。
- HDR + 胶片风格：成片仍套当前胶片；检查无重影、无边缘黑边/暗晕（移动物体如手/行人处应退回单帧曝光、不重影）。
- 保留原片开启时，相册里原片仍为 0 EV 基准帧。

---

## 31. v1.0.40（build 51，`619cd3e`，run `53094087723` success）：删除 HDR 模式

需求（用户）：HDR 模式删除，胶片套 HDR 多余。

改动（整条 HDR 链路移除，拍摄/冲洗/锁屏其余逻辑不变）：
- 删除 `LumaFilm/Core/Render/HDRFusion.swift`（v1.0.39 的新融合核与离线模拟脚本只留在本地 `build/`，不进包），`Tools/gen_xcodeproj.py` 的 `CAPTURE_SHARED_APP_SOURCES` 移除该项（扩展共享源 21→20）。
- `CameraModel`：删 `captureHDRBracket`、`developBracketCapture`、`hdrMegapixels`、`RollItem.usedHDR`、`capturePhoto` 的 `useHDR` 分支；删除只为 HDR 关闪光用的 `setFlash(_:)`。
- `CaptureProcessor`：删 `BracketCaptureProcessor` 类、`developBracket(frames:...)`、`CaptureError.hdrUnsupported/hdrFailed`、`CaptureRequest.useHDR`、`Outcome.usedHDR`；`develop(...)` 不再写 `usedHDR`。
- `RenderService`：删 `fuseHDR(_:)` 与 `hdrContext`（extended linear 专用上下文）。
- `CameraScreen`：删 `capture.hdrEnabled` 存储、格式面板 HDR 分区（`hdrSection` / `hdrHint`）、badge 的 "HDR 12"、`summary`/`resolutionHint`/`resolutionChip` 的 HDR 分支、HDR 时锁闪光与 `effectiveFlashSetting` 覆盖、ProRAW 旁 "点按切回并关 HDR" 文案、HDR 格式提示、`lockedCapturePrefsSignature` 中的 `hdrEnabled`、`CaptureReviewSheet.reviewSubtitle` 的 HDR 文案；`prepareCapturePipeline` / `capture()` 恢复为纯 ProRAW/标准两路。
- `RollArchive.Entry` 删 `usedHDR`（旧归档 JSON 多出的 key 自动忽略，不影响历史拍摄记录）；`RollItem` 同步删字段。
- 锁屏扩展：`LumaFilmCapturePreferences` 删 `hdrEnabled`、`AppModel.syncLockedCaptureContext()` 删读取行、`LockedCaptureView` 闪光灯不再因 HDR 置灰、`CaptureRequest` 去掉 `useHDR` 与 HDR 目标像素分支。
- README 功能列表/架构图/已知限制去掉 HDR；INSTALL-IPA 版本号更新。用户机里已存的 `capture.hdrEnabled` 键从此不再被读取（相当于自动关闭）。

产物：v1.0.40 IPA 18,291,473 B，SHA-256 `b33da9a3dff64c157c9fa0d95abc4fc68a23390750e85c257d151b887d5c6eb4`，版本 1.0.40 (51)，`dist/LumaFilm.ipa` 已替换；解包核对：App `com.lumafilm.app` 1.0.40 (51) minOS 17.0、appex `com.lumafilm.app.capture` 1.0.40 (51) minOS 18.0（13 LUT + manifest + metallib + CameraCapture 元数据）；App 与 appex 二进制均不再含 `hdrFuse` / `hdrDetail` / `HDRFusion` / `HDR 多帧` 字符串，IPA 文件列表无 HDRFusion。

真机验证：
- iloader 覆盖安装 v1.0.40（设置 → 关于 应为 `1.0.40 (51)`）。
- 格式面板不再有 HDR 分区（格式 / 分辨率 / 片边 三段）；顶部格式徽标不再出现 "HDR 12"；闪光灯在默认 ProRAW 下可正常切换。
- 之前开过 HDR 的机器：装完直接按单帧拍摄（ProRAW / 标准、12/24/48 MP、闪光灯恢复可用），无 HDR 选项残留。
- 拍摄记录里的旧照片仍能打开（归档兼容），新照片照旧正常。
- 锁屏拍摄界面闪光灯不再显示 HDR 置灰逻辑（行为同 v1.0.38 界面 + v1.0.39 无 HDR）。

---

## 32. v1.0.41（build 52，`09de68a`，run `53097346952` success）：原生主体对焦锁定跟踪 + 对焦可靠性重做

需求（用户）：自动对焦偶尔对不上、要手点物体；要求「加对焦锁定跟踪：识别人就锁定人、车/鸟/小动物也要，但优先人」→ 随后确认「只做原生的（人脸 / 人体 / 猫狗）」，并把此前列的 5 条对焦短板一起做；系统版本 iOS 27，问老系统怎么办。明确「先不构建」后才批准出包。

实现（`CameraModel` 为主，`CameraScreen` / `LockedCaptureView` 界面，新增 `Shared/FocusSubject.swift` 双目标共用）：
- **原生主体检测**：新增 `AVCaptureMetadataOutput`（`metadataQueue` 回调，进 `sessionQueue` 串行处理 `processMetadata`）。订阅 `.face`、`.humanBody`、`.humanFullBody`（iOS 17+）、`.catBody`、`.dogBody`、iOS 26+ `.catHead` / `.dogHead`；每次按 `availableMetadataObjectTypes` 过滤后再赋值（未支持类型会抛异常），`configureSession` 加输出后与 commit 后、`reconfigureInput` 配置块内与 commit 后都调用 `applyMetadataObjectTypes()`。
- **优先级与防抖**：脸 > 人体 > 猫狗；同类取面积最大框；最小面积门槛 脸 0.25% / 人体·动物 1%；同类切换需连续命中 2 次（脸立即生效）；丢失 0.7s 才释放并回到中心连续 AF；点按手动优先 4 秒（`focus(atDevicePoint:)` 记 `lastManualFocusAt` 并清锁定）；框位置/大小 0.45 指数平滑，发布去抖（<0.004 不重绘）。
- **对焦跟随**：锁定新主体时把 `focusPointOfInterest` 移到主体中心并 `.autoFocus` 重新对一次；iOS 27 且 `activeFormat` 支持时启用**系统连续自动对焦跟踪**（`isContinuousAutoFocusTrackingEnabled`，之后仅大幅位移 >10% 且间隔 >0.3s 才重设），旧系统用软件跟随（位移 >2% 且间隔 >0.22s 移动 POI，连续 AF）。为兼容 Xcode 26 / iOS 26 SDK（CI `macos-26` 只有 Xcode 26.6），iOS 27 接口全部用运行时 selector + KVC（先 `responds(to:)` 再 `value/setValue`）。
- **锁定框**：`Shared/FocusSubject.swift` 新增 `FocusSubject`（kind + 竖屏预览归一化 rect）、`FocusSubjectReadout`（只被独立覆盖层观察，不重绘整页）、`FocusSubjectOverlay`（琥珀圆角框 1.6pt，与 `FocusReticle` 同风格）；App 与锁屏取景框都显示；前摄镜像在 `previewRect` / `devicePoint` 里换算。
- **对焦可靠性 5 条**：① `isSubjectAreaChangeMonitoringEnabled = true` + 观察 `AVCaptureDevice.subjectAreaDidChangeNotification`（按设备重新注册，`deinit` 释放），场景突变且距上次点按 >0.6s 时清锁定、回中心连续 AF/AE；② `applyDeviceDefaults` 与切镜头/切前后摄/模式切换时焦点、测光点归中并清状态；③ 点按坐标统一走 `focus(atPreviewUnit:)`，修正前摄镜像（前摄 device=(v,u)，后摄 (v,1-u)）；④ 拍照前 `waitForFocusSettle()`：仅在 `isAdjustingFocus` 时轮询等待，最多 0.4s；⑤ 锁屏取景器加点按对焦 + `LockedFocusReticle`，双指缩放移到点按层上。
- **防抖**：核查后不改——普通照片 `isAutoStillImageStabilizationEnabled` 默认已为 true（自动电子 + OIS），ProRAW 不支持、闪光灯开时系统忽略，预览流不推荐开视频防抖（裁切/延迟）；HDR 的镜头防抖随 HDR 已删。
- 构建中一处编译错误：`if let subjectAreaToken { ... subjectAreaToken = nil }` 简写遮蔽导致赋值报错 → 改名 `if let token = subjectAreaToken` 修正（`09de68a`），重打 tag 后 CI 成功。README 功能列表加入「自动对焦与主体跟踪」。

产物：v1.0.41 IPA 18,337,052 B，SHA-256 `94655d3fb7e3ec208ca55f24edde5783155b9b2f90c0a9ac5c8355d7a47c3f61`，版本 1.0.41 (52)，`dist/LumaFilm.ipa` 已替换；解包核对 App/appex 均含 `FocusSubjectOverlay` 与运行时 selector 字符串 `continuousAutoFocusTrackingEnabled` / `isContinuousAutoFocusTrackingSupported`，appex 另含 `LockedFocusReticle`；13 LUT + manifest + metallib + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖装 v1.0.41（关于应为 `1.0.41 (52)`）。
- 人：对准人 → 取景出现琥珀锁定框（优先脸，其次人体），移动时框与对焦跟随；多人取最近最大；点按某处 4 秒内手点优先，之后自动恢复。
- 猫狗：对准猫或狗 → 出现锁定框并跟随（小/远目标不追属预期）。
- 对焦可靠性：暗处/近拍到远物切换、晃向新场景不再需要手点；按快门时若仍在拉风箱会略等（最多 0.4 秒）；前摄点脸对焦位置正确；锁屏取景点按有琥珀对焦框。
- iOS 27 上系统级连续跟踪生效（跟手更顺滑）；如需验证老系统回退，iOS 26 设备应仍能检测锁定并软件跟随。

---

## 33. v1.0.42（build 53，`dc0b5fa`，run `53098276819` success）：对焦平滑化 —— 修「对焦不丝滑、卡顿明显、反应较慢」

真机反馈（v1.0.41）：开启主体跟踪后对焦不丝滑、卡顿明显、反应慢。排查定位 5 处原因，全部改在 `LumaFilm/Features/Camera/CameraModel.swift`：

1. **跟随每步都在「重新对焦」**：旧 `focusDevice` 在锁定与大幅位移时切 `.autoFocus` 单次扫描，软件跟随每 0.22 s 移动一次 POI（且 `.autoFocus` 分支还会阻止后续写回 continuous，导致点按后永远停在单次锁定）。→ 新 `moveFocusPoint(_:to:minimumShift:)` 只移动对焦点、**始终维持 `.continuousAutoFocus`**，不再触发全行程扫描；跟随阈值放粗为 位移 ≥4.5% 且间隔 ≥0.40 s（系统跟踪模式 ≥8%），小于 3% 的抖动完全不碰镜头。锁定新主体也只移 POI 不切单次对焦。
2. **场景变化通知高频打断**：`subjectAreaDidChangeNotification` 在手持平移/光线变化时极其频繁，旧实现每次都清锁定 + `recenterFocusAndExposure` 归中并切 continuous → 镜头反复回中重拉。→ 限流 1.5 s 一次，且手动窗口 / 主体锁定期间直接忽略。
3. **sessionQueue 被检测帧淹没**：metadata 委托以 30–60 fps 每帧 `sessionQueue.async` → 队列积压，变焦 / 快门 / 配置请求排队，表现为「反应慢」。→ 委托侧节流 70 ms（约 14 Hz）再投递；锁定框主线程发布限流 50 ms（约 20 Hz，出现/消失/换类立即发）。
4. **手动窗口过期后不恢复连续 AF**：点按 4 秒窗口结束后设备仍停在 `.autoFocus`，不再跟随主体。→ 用 `manualWindowActive` 标记，窗口过期时 `restoreContinuousFocus(device)` 切回连续 AF 再恢复跟踪。
5. **快门等待阻塞会话队列**：`waitForFocusSettle` 在 sessionQueue 上 `Thread.sleep` 最多 0.4 s。→ 改为 `captureWhenFocusSettled`：每 40 ms 异步复查 `isAdjustingFocus`，上限 0.3 s，不阻塞队列；会话已停则回滚 `isCapturing`。

产物：v1.0.42 IPA 18,340,300 B，SHA-256 `c3e9a2d393c0ca611d7b4f754c553231f573bba9ca3336235fa644999f8a4818`，版本 1.0.42 (53)，`dist/LumaFilm.ipa` 已替换；解包核对 App 与 appex 均含 `captureWhenFocusSettled` / `moveFocusPoint` / `restoreContinuousFocus` / `lastMetadataDispatchAt` / `FocusSubjectOverlay`，13 LUT 与 CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.42（关于应为 `1.0.42 (53)`）。
- 对准人 / 猫狗缓慢移动：取景应平滑跟焦、不再一顿一顿地拉风箱；静止主体镜头不应反复微调。
- 锁定后平移画面：不再被场景变化通知拉回中心重新对焦。
- 点按对焦后等 4 秒：对焦应自动恢复连续跟随（之前不会）。
- 变焦 / 快门点击响应应比 v1.0.41 跟手（session 队列不再被检测帧占满）。

---

## 34. v1.0.43（build 54，`d12375b`，run `53099082061` success）：主体跟随与锁定切换提速

真机反馈（v1.0.42）：主体快速移动时跟不上、锁定切换太慢。调参（仅 `CameraModel.swift`）：

- **自适应跟随频率**：距上次微调位移 ≥8% 时每 0.10 s 推一次对焦点（最小步进 2%），小位移仍按 0.20 s / 3% 死区，静止主体仍完全不动镜头——快跑的人/宠物跟得上，同时不丢平滑。
- **锁定切换即时**：去掉「换类需连续命中 2 次」（约 140 ms 延迟）。改为优先级判断——更高优先级主体（脸 > 人体 > 猫狗）首次检测即接管；其他类别在当前主体消失（或 0.20 s 未再出现）时立即切换。
- **更短保持**：主体丢失释放 0.7 s → 0.45 s（`subjectDropoutHold`）；手动点按优先窗口 4 s → 2.5 s（`manualFocusWindow`）。
- **更跟手**：锁定框平滑系数 0.45 → 0.7；检测帧节流 70 ms → 50 ms（~20 Hz）。

产物：v1.0.43 IPA 18,340,470 B，SHA-256 `a5682ba7fc6888268dbfecb150d789ad56fa128d5540f7becffdce4e34b90d88`，版本 1.0.43 (54)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.43 (54)，13 LUT + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.43（关于应为 `1.0.43 (54)`）。
- 让主体快速横移（人走动、宠物跑动）：琥珀锁定框与对焦应明显更跟手，不再拖尾。
- 人进入猫狗/人体画面时立即切到人脸；主体离开后约 0.45 秒释放并回中。
- 点按对焦后约 2.5 秒自动恢复主体跟踪。
- 静止主体镜头仍不应反复微调（若仍抖动可再抬死区）。

---

## 35. v1.0.44（build 55，`8424b49`，run `53099763613` success）：修「对完焦画面抽搐一下」

真机反馈（v1.0.43）：对完焦后画面会抽搐一下。排查出 4 处会在对焦刚完成时造成一次离散镜头动作的代码（`CameraModel.swift`）：

1. **点按对焦的多余模式切换**：旧点按流程先在连续/单次之间回切再设 `.autoFocus`。`focusPointOfInterest` 变更本身就会重新起扫，这次多余切换就是一次可见的画面 blip。→ 点按现在只改 POI，必要时直接设 `.autoFocus`（不再经过 continuous）。
2. **定时切回连续 AF**：2.5 秒手动窗口到期时无条件切 `.continuousAutoFocus`，每次点按对焦完成一会儿后镜头都会脉冲一下。→ 窗口到期只解除屏蔽，不再切模式；设备保持单次锁焦，直到真正锁定主体（`moveFocusPoint(forceContinuous: true)` 与移动 POI 同一步接管连续 AF）或场景变化（`subjectAreaDidChange` 只 `restoreContinuousFocus`）才切回。
3. **主体丢失后对焦点弹回中心**：丢失 0.45 秒时调用 `moveFocusPoint(center)` 触发一次对焦。→ 丢失只清锁定，保持连续 AF 与当前对焦点不动。
4. **微小漂移也推对焦点**：锁定新主体时 `minimumShift: 0` 任何偏移都重设 POI；跟随时 ≥3% 就动。→ 锁定改用 5% 阈值（距当前点近则不重设），跟随加入 4% 死区、中位移 0.30 s、快移（≥8%）0.12 s。

产物：v1.0.44 IPA 18,339,212 B，SHA-256 `e9d761c13216ab1832a932330600cd351b7e974d373f62e8355ac36b529c77d1`，版本 1.0.44 (55)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.44 (55)、13 LUT + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.44（关于应为 `1.0.44 (55)`）。
- 点按对焦：对上后画面应稳定（不再在约 2.5 秒后抽一下），持续按住拍同一处不抽搐。
- 不点按、让主体锁定对焦：对完后静止 1-2 秒画面应稳定；主体移动时仍跟随，但小抖动不再带动镜头。
- 主体离开画面：不再出现对焦点弹回中心的瞬间拉焦。

---

## 36. v1.0.45（build 56，`f7ec4f9`，run `53101618536` success）：继续修「对完焦画面还有抽动」

v1.0.44 后真机仍反馈抽动。再定位 3 处会在对焦稳定前后触发镜头动作的代码（`CameraModel.swift`）：

1. **人脸/人体类别抖动导致对焦点来回弹**：v1.0.43 的「更高优先级立即接管 / 旧类别本帧缺席即切换」在人脸检测偶尔漏帧时，会从脸切到人体、下一帧又切回脸，约 100 ms 内对焦点往返两次 → 可见抽动。→ 恢复轻量滞后：初次锁定仍首帧生效；升级到更高优先级（脸 > 人体 > 猫狗）需**连续命中 2 帧**（20 Hz 下约 50–100 ms，不显慢）；降级到较低优先级要等旧类别**连续 0.30 s 未出现**。丢失释放仍 0.45 s。
2. **iOS 27 系统跟踪生效时仍被软件推动对焦点**：`isContinuousAutoFocusTrackingSubjectAcquired` 为 true 时系统自己在跟主体，我们的 follow 每 0.16 s 重设 POI 会打断系统跟踪并造成镜头脉冲。→ 新增 `systemTrackingAcquired()`（运行时 selector + KVC），已接管时完全不碰对焦点，除非主体大跳（位移 ≥18% 且距上次 ≥0.8 s）才重设；系统未接管 / 旧系统仍走软件跟随。
3. **锁定 seed 强制切连续 AF**：手动点按 2.5 s 窗口结束后只要锁定主体（即使就在当前对焦点附近）就 `forceContinuous: true` 把 `.autoFocus` 切到 `.continuousAutoFocus`，每次点按后会脉冲一次。→ seed 不再强制切模式，只做 ≥5% 位移的 POI 移动；软件跟随真正需要移动对焦点时才在同一步切连续 AF。软跟随死区 5%、中位移 0.40 s / 快移（≥8%）0.16 s。

产物：v1.0.45 IPA 18,340,947 B，SHA-256 `3ab509361f4e2e5182cb19829d2aad43e20fe26fcec73e9c39eacb05cf26a719`，版本 1.0.45 (56)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.45 (56)、含 `continuousAutoFocusTrackingSubjectAcquired` 运行时检测、13 LUT + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.45（关于应为 `1.0.45 (56)`）。
- 点按对焦：对上后静止 3 秒应完全稳定（无 2.5 秒处的脉冲）。
- 对准人脸/人：锁定框与画面应稳定，不再在脸与身体间弹跳；人离开约 0.45 秒释放。
- 不点按自动对焦：对完后静止 1–2 秒画面不应抽动；主体缓动时跟焦平滑，快移时仍跟手。
- 若仍出现抽动：请记录发生在（点按对焦后 / 自动对焦后 / 人脸出现时 / 移动手机时）以及大致延迟秒数，便于继续定位。

---

## 37. v1.0.46（build 57，`32e5ded`，run `53104062101` success）：关掉系统主体区域监控 —— 修「无主体、对上焦约 2 秒后图像向上抽动一下」

真机补充线索（v1.0.45）：画面里没有人/宠物，自动对焦对上后静止约 2 秒，图像向上抽动一下。

定位：v1.0.41 给设备打开了 `isSubjectAreaChangeMonitoringEnabled = true`。开启后 iOS 自身会监控「主体区域变化」，在场景「稳定下来」时（典型时机就是对焦/曝光收敛后约 1–2 秒）**自动执行一次 AF/AE 重置**——这一下系统级重置就是镜头/画面向上抽动的原因，与我们的 `subjectAreaDidChange` 通知处理无关（该 handler 在纯连续 AF 下本就是 no-op）。无主体时我们的元数据跟踪不做任何事，因此现象只在纯场景下出现。

改动（`CameraModel.swift`）：
- `applyDeviceDefaults` 不再开启主体区域监控，显式设 `isSubjectAreaChangeMonitoringEnabled = false`；删除注册的 `subjectAreaDidChangeNotification` 观察者、`subjectAreaDidChange()` 处理、`restoreContinuousFocus()` 与相关属性（`subjectAreaToken` / `observedSubjectDeviceID` / `lastAutoRecenterAt`）。
- 持续连续 AF + 元数据主体跟踪仍会在新场景/新主体上重新对焦；点按仍可手动重新锁焦。

产物：v1.0.46 IPA 18,337,469 B，SHA-256 `bf87bea162832e78bd5ed86401ad7941c62a4ba0cec07c17fb2da9a3ae1e6f32`，版本 1.0.46 (57)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.46 (57)、无 `subjectAreaDidChange` 符号、13 LUT + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.46（关于应为 `1.0.46 (57)`）。
- 对准无主体的静态场景：自动对焦对上后保持静止 5 秒以上，画面应不再在约 2 秒处向上抽动。
- 点按对焦后静止同样不应抽动。
- 对准人/宠物：锁定框与跟踪同前；无回归。

---

## 38. v1.0.47（build 58，`de89476`，run `53107534672` success）：关闭 iOS 27 系统连续 AF 跟踪 —— 继续修「无主体对焦后 2 秒抽动闪烁」

v1.0.46 后真机仍反馈「还是抽动闪烁」（场景：无人物、自动对焦对上静止约 2 秒）。

排查 v1.0.40（用户验收无此现象）与当前的设备级差异，只剩两项：`AVCaptureMetadataOutput` 检测管线，以及 v1.0.41 用 KVC 打开的 iOS 27 `continuousAutoFocusTrackingEnabled`（系统级连续自动对焦跟踪）。后者即使画面里没有我们订阅的人脸/猫狗，也会由系统自行寻找「显著主体」并在稳定后重新对焦，正好对应「约 2 秒后画面向上抽动/闪烁」。

改动（`CameraModel.swift`）：完全移除系统跟踪开关——删 `enableSystemAutoFocusTracking(on:)`（不再 KVC 设置 `continuousAutoFocusTrackingEnabled`）、`systemTrackingActive` 属性、`systemTrackingAcquired(_:)` 及 follow 中的系统跟踪分支；主体锁定只依赖原生元数据检测 + 软件连续 AF 跟随（5% 死区 / 中移 0.40 s / 快移 0.16 s）。

产物：v1.0.47 IPA 18,335,894 B，SHA-256 `8e0836d567846744c67a26d00c1e4f5dbd3ad74f602acac2f1130a7357194177`，版本 1.0.47 (58)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.47 (58)，二进制不再含 `continuousAutoFocusTrackingEnabled` 字符串，13 LUT + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.47（关于应为 `1.0.47 (58)`）。
- 对准无主体静态场景：自动对焦对上后静止 5 秒以上，观察 2 秒处是否还抽动/闪烁。
- 若仍有：请对照同一场景用系统自带相机看是否也有此现象（区分硬件 OIS/系统相机管线 vs 本 App）；并告知是预览如此还是成片也有（成片抽动 = 对焦；仅预览 = 渲染/渲染帧），下一步将隔离 `AVCaptureMetadataOutput` 管线。
- 人/宠物锁定跟踪应无回归。

---

## 39. v1.0.48（build 59，`89eaba9`，run `53108431246` success）：预览管线提速 —— 让镜头对焦/防抖的那一下过渡变平滑

真机对照（v1.0.47）：用户确认**系统自带相机也会闪一下**，但「过渡均匀、不生硬、没有卡顿感」。结论：对焦稳定后镜头/OIS 的那一下是硬件/系统管线的物理行为，不是本 App 的 bug；本 App 显得生硬，是因为取景预览每帧都走「GPU 读回 → CPU 三维 LUT → CGImage → 重新上传 GPU」的重管线且在 MTKView 主线程执行，镜头移动带来的画面变化在我们这里以更低、不均匀的帧率呈现，看起来就是生硬/卡顿。

改动（不改成像结果，只提速预览）：
- `CPUColorLUT.apply`：源缓冲改用 `UnsafeMutablePointer`（去掉每帧 ~5 MB 的零初始化）；输出改用 `NSMutableData` 原地填充并直接作为 `CGDataProvider` 的 CFData（去掉 `Data(output)` 的整帧二次拷贝）；内层循环预计算表行偏移、去掉重复闭包开销。
- `PreviewRenderer.previewMaxDimension` 1280 → 1024（CPU LUT 与 GPU 读回像素量约 -35%，取景仍清晰）。

产物：v1.0.48 IPA 18,334,428 B，SHA-256 `77fa69b38ffd43ef0b0000ec36ed091f1d208a49ac7a0733976eb4105e40feb8`，版本 1.0.48 (59)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.48 (59)，13 LUT + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.48（关于应为 `1.0.48 (59)`）。
- 对焦完成时的那一下应比之前柔和、连贯（与系统相机观感接近），不再生硬卡顿；整体预览应更跟手（移动手机/变焦时）。
- 胶片 LUT 颜色与之前一致（同一算法）、取景清晰度可接受。
- 若仍觉得这一下偏硬：下一步可把预览降分辨率到 960 或引入隔帧跳过 LUT 的过渡策略，但需真机观感权衡。

---

## 40. v1.0.49（build 60，`3dc0406`，run `53110663713` success）：预览 LUT 下沉 Metal 3D 纹理（带自检自动回退）

需求（用户）：把预览 LUT 彻底改回 GPU（Metal 3D 纹理）试一版，不行就滚回。

实现（仅预览路径使用 GPU，成片导出仍走 `CPUColorLUT` 参考路径）：
- **`RenderPipeline.applyLUT`**：当调用方带 `commandBuffer`（`PreviewRenderer.draw` 的取景命令行）时，先 `LUTRenderer.shared.canApply(cube:)`，通过后 `LUTRenderer.shared.apply(biased, cube:, intensity:, commandBuffer:)`；否则/失败时回退 `CPUColorLUT`。原片（强度 0）提前返回不变。
- **`LUTRenderer`（重写）**：
  - 复用每尺寸源/输出 BGRA8 纹理（`frameTextures`，≤3 组），不再每帧分配；`NSRecursiveLock` 保护。
  - 流程与旧 GPU 版一致：pre-LUT 图经 `CIContext.render(_:to:commandBuffer:bounds:colorSpace: sRGB)` 渲到 sRGB BGRA8 纹理 → `lumaLUTFragment` 采样 `rgba16Float` 3D LUT 纹理（硬件三线性，坐标 `(rgb*(n-1)+0.5)/n`，红最快，与 `.cube` 布局一致）+ 按强度混合 → 输出纹理包成 `CIImage(mtlTexture:options:.colorSpace sRGB)` 回 CI 图继续后段滤镜；整条命令同一 `MTLCommandBuffer`，无 CPU 等待。
  - **自检**：每个 cube 首次启用前，用 16×16 sRGB 测试网格分别跑 `CPUColorLUT` 与 GPU 路径，逐像素比较；均值偏差 >3 或峰值 >18 判定不一致 → 该 cube 永久回退 CPU（`statusText` 显示原因）。防止历史上 v1.0.15–17 的“压暗/偏红”域错误悄悄上线。
  - 用户开关：`render.gpuPreviewLUT`（默认开），设置 → 色彩空间 新增「预览 LUT 使用 Metal 3D 纹理（GPU）」开关与状态诊断行；关闭即强制 CPU，无需重装。旧状态行更新为「预览 LUT：…；成片导出：CPU 参考路径」。
- README 已知限制更新（GPU 预览 LUT + 自检回退说明）。

产物：v1.0.49 IPA 18,352,000 B，SHA-256 `24d4e41bd7613241eaf01d39cdaf1645752673e6cea7ecd705ff9e8c9029168a`，版本 1.0.49 (60)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.49 (60)、两 bundle 的 `default.metallib` 均含 `lumaLUTFragment` / `lumaLUTVertex`，二进制含 `render.gpuPreviewLUT` / `canApply`，13 LUT + CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.49（关于应为 `1.0.49 (60)`）。
- 设置 → 色彩空间：查看「预览 LUT：Metal 3D 纹理（已启用并通过自检）」；若显示自检未通过会自动用 CPU（颜色仍正确，只是不提速）。
- 取景（选任意胶片）：颜色应与之前 CPU 版一致（同一 LUT 结果）；对焦/变焦/移动手机应明显更顺滑；锁屏拍摄界面同样生效。
- 若颜色异常（偏色/压暗）或仍卡顿：把 设置里该状态行截图发我，或先关掉该开关用 CPU；确认不行就回滚到 v1.0.48 的纯 CPU 路径（回退方法：`LUTRenderer.canApply` 恒 false / 删除 `applyLUT` 的 GPU 分支；本次提交 `3dc0406` 之前的 `89eaba9` 即纯 CPU 预览版）。

---

## 41. v1.0.50（build 61，`2d63a15`，run `53293214014` success）：镜头选择（V1 光学）+ 倒计时拍照 + 前置镜像开关

需求（用户）：① 前置镜头镜像开关 + 倒计时拍照按钮（先不构建，后随本版出包）；② 照片仿色先做 LUT，光学不用 LUT——加「选镜头」选项；先做 V1、拿八羽怪（Helios 44-2）做原型看效果。

改动：
- **镜头选择（胶片 / 镜头正交）**：
  - 新增 `LensProfiles.swift`（双目标共享）：`LensProfile`（id/shortName/name/brand/tagline + distortion / chromaticAberration / edgeSoftness / vignette / veilingGlare，全部自有参数）、`LensCatalog`（标准= nil、`helios44` 八羽怪：distortion 0.06 / CA 0.0045 / edgeSoftness 0.016 / vignette 0.42 / glare 0.20、`classic50` 老镜 50：0.02/0.0022/0.008/0.30/0.12），`storageKey = camera.lensID`。
  - 新增 `LensRenderer.swift` + `LUTShaders.metal` 的 `lumaLensFragment`：GPU 光学 pass（复用 `lumaLUTVertex`），在几何之后、曝光/胶片 LUT 之前执行——桶形畸变（`c/(1+k·r²)`）、横向色散（R/B 径向错位）、场曲边角柔化（12-tap 黄金角螺旋，r² 加权）、自然暗角、veiling glare（提黑压反差）；sRGB 编码纹理域、命令缓冲复用（预览零 CPU 同步），成片导出用私有命令缓冲；纹理按尺寸复用；不可用时直接返回原图（不破坏画面）。**旋焦（旋转散景）本版未做**，留给成片增强（V2）。
  - 管线：`RenderPipeline.process/processPreview` 新增 `lens:` 参数（默认 nil），`PreviewFrameStore.Snapshot` 加 `lens`（`updateLens`），`PreviewRenderer` 透传；`CaptureRequest.lens` → `CaptureProcessor.develop(lens:)` → `RenderService.photo/renderPhoto(lens:)`，预览与成片一致。
  - 状态：`AppModel.cameraLensID`（持久化 `camera.lensID`），`didSet` 推 `camera.syncLens(...)` + `syncLockedCaptureContext`；`LumaFilmCapturePreferences.lensID`（可选，旧上下文兼容）；锁屏 `LockedCaptureView` 启动 `camera.syncLens` 且拍摄请求带 lens。
  - 界面：取景左上新增「镜头」胶囊（当前镜头 shortName 或「镜头」），点开 `lensPickerOverlay` 卡片（标准镜头 / 八羽怪 Helios 44-2 / Classic 50，白色说明+琥珀选中），与胶片条独立。
- **倒计时拍照（主 App）**：快门行右侧、切换摄像头左侧新增定时圆钮（关→3s→10s，琥珀 + 数字角标；`camera.selfTimerSeconds` 持久化）；`capture()` 拆为倒计时状态机 + `fireCapture()`；`startCountdown/cancelCountdown` 镜像锁屏实现；取景大号倒计时；再按快门/硬件键取消；切前后摄、离开页面取消；硬件快门同路径。
- **前置镜头镜像**：`PreviewFrameStore` 增加 `mirrorFrontCamera`（默认 true）与 `updateMirrorFront()` / `mirrorFrontEnabled`，`displayOrientation(front:rawPortrait:mirrorFront:)` 支持不镜像（前摄竖/横缓冲分别 `.up`/`.left`）；前摄取景右上角圆钮切换（`camera.mirrorFrontCamera`）；镜像时保存的前摄成片 `flipHorizontal` 同步翻转（所见即所得），后置不受影响；`focus(atPreviewUnit:)` 与主体框映射随镜像状态（`devicePoint/previewPoint/previewRect` 加 `mirrorFront`）；偏好经 `LumaFilmCapturePreferences.mirrorFrontCamera`（可选 Bool）同步锁屏；片边在渲染后叠加不受镜像影响。
- 首轮 CI 因 `renderPhoto` 调 `RenderPipeline.process` 少传 `commandBuffer` 编译失败（run `53292498658`），补 `commandBuffer: nil` 后成功。
- README / INSTALL 版本与功能说明更新（`2d63a15` 后文档提交）。

产物：v1.0.50 IPA 18,436,804 B，SHA-256 `c5062ac0a28f1875e42fcc1f0bd7eee63106f4d4a27b65dfce824dd5b240f55c`，版本 1.0.50 (61)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.50 (61)，两 bundle `default.metallib` 均含 `lumaLensFragment`/`lumaLUTFragment`，二进制含 `helios44`、`camera.selfTimerSeconds`、`camera.mirrorFrontCamera`、`lumaLensFragment`，13 LUT 与 CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.50（关于应为 `1.0.50 (61)`）。
- 镜头：取景左上点「镜头」→ 选「八羽怪」（Helios 44-2）：画面应出现轻微桶形、边角发软、边缘紫绿边、暗角与轻微发灰；选「标准镜头」恢复原状；拍一张成片应同样带镜头效果（胶片颜色仍在）；锁屏拍摄遵循 App 当前镜头。
- 倒计时：点快门旁定时钮选 3s/10s（琥珀+数字），按快门出现大号倒计时后自动拍；倒计时中再按快门或硬件键取消。
- 镜像：切前置 → 右上角镜像钮（琥珀=镜像）；切换时取景立即镜像/不镜像翻转，拍出的前摄成片与所见一致；后置时按钮不显示。
- 旋焦（旋转散景）尚未实现，为下一步 V2（暗房/成片后处理）。

---

## 42. v1.0.51（build 62，`4207934`，run `53295497912` success）：回滚 GPU 预览 LUT + 取景镜头改 CPU 字节通道（修 v1.0.50 取景全黑）

真机反馈（用户，2027-01-02 20:00，v1.0.50 build 61）：**「画面是黑的，实时追焦可以识别到物体」**（截图：取景窗整块均匀 `(12,12,15)`＝`PreviewRenderer` 画布底色，琥珀追焦框实时跟随；左上 Portra 800 100% + 八羽怪）。采样截图取景区域 6000 px 全部同一色 `(10,12,14)`（= 画布色经截图色彩管理）且无颗粒噪声 → 后段合成画面正常，**处理后的相机图整帧透明/未参与合成**。
v1.0.49 构建后用户未单独回报（直接进入下一批需求），故 GPU 预览链路（LUTRenderer 共享命令缓冲 + v1.0.50 叠加 LensRenderer）为首次真机暴露；v1.0.48 纯 CPU 预览是已验证基线。此前补充交接 §6.2 已把「取景路径跨 CIContext 共用同一未提交 MTLCommandBuffer，从未在设备验证」列为第一嫌疑。

处理（用户此前明确授权「做这个试试，不行就滚回」）：
- **预览回滚到纯 CPU 路线**：删除 `LUTRenderer.swift`、`lumaLUTFragment` 与 `render.gpuPreviewLUT` 开关（设置 → 色彩空间 移除该开关与状态行）；`RenderPipeline.applyLUT` 去掉 GPU 分支；`process/processPreview/applyColor` 去掉 `commandBuffer` 管线。取景路径不再包含任何自定义 Metal（只有 `PreviewRenderer` 末尾一次 CI 渲染到 drawable）。
- **`CPULens`**（`CPUColorLUT.swift` 内新增）：`lumaLensFragment` 的 CPU 版——桶形畸变 `c/(1+k·r²)`、横向色散（R/B 径向错位）、4-tap 双线性边角柔化（shader 为 12-tap disc）、`smoothstep(0.05,1.25,r²)` 暗角、veiling glare；参数归一化与 shader 完全一致（`r² = ((cx·aspect)²+cy²)/(0.25·(aspect²+1))`、`soft = edgeSoftness·r²·min(W,H)` 像素）。离线 Python 复算：中心 0.55→0.544（几乎不变）、角落暗角+眩光后 0.21~0.36、无 NaN。
- **`CPUColorLUT.apply(cube: CubeLUT?, intensity:, context:, lens: LensProfile?)`**：一次读回 sRGB 字节 → [CPULens] → [三线性查表 + 强度混合] 都在同一并行字节通道；`cube == nil && lens` 为「原片 + 复古镜头」只做镜头分支（`NSMutableData(bytes:length:)` 直出）。取景每帧仍只 **一次 GPU→CPU 读回**（与 v1.0.48 相同），镜头在曝光/暖调之后施加（仅眩光加性项与成片有 1 档以内的相对差）。
- **成片/导出**：`RenderPipeline.render(allowGPULens:)`——`process`（成片）仍优先 `LensRenderer` GPU pass（私有命令缓冲 commit + wait，与 v1.0.50 相同的已验证组合）；`processPreview` 恒 `allowGPULens: false`。`LensRenderer` 新增 **自检**：首次使用在 48×48 平滑渐变+色斑测试图上对比 GPU（经 `RenderService.srgbContext` 回读）与 `CPULens` 参考（mean ≤ 6、peak ≤ 48），不一致/不可用则缓存失败、永远回退 CPU 镜头（成片慢但正确）；`statusText` 供设置诊断（GPU 待自检 / GPU（自检通过）/ CPU 回退（…））。
- 设置 → 色彩空间 诊断行改为「取景：CPU 胶片查表 + CPU 镜头；成片：CPU 胶片查表 + 镜头通道 …」。README 已知限制同步。

产物：v1.0.51 IPA 18,436,897 B，SHA-256 `4d6ab352b7c463f474e3682ccde83d93b8df5adc5c072a2a2db8d0ba5d6039c1`，版本 1.0.51 (62)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.51 (62)，两 bundle `default.metallib` 含 `lumaLensFragment` + `lumaLUTVertex`、无 `lumaLUTFragment`，二进制含 `helios44` / `camera.selfTimerSeconds` / `camera.mirrorFrontCamera`，无 `render.gpuPreviewLUT` / `LUTRenderer`，13 LUT 与 CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.51（关于应为 `1.0.51 (62)`）。
- 取景应立即恢复画面：原片、胶片、八羽怪均不再黑；Portra 800 100% 颜色与 v1.0.48 一致。
- 选八羽怪：取景可见轻微桶形、边角发软、边缘色散、暗角与轻微发灰；切回「标准镜头」完全复原。
- 拍一张自八羽怪成片：应与取景观感一致（色调/镜头效果都在）；锁屏拍摄同样。
- 设置 → 色彩空间 状态行：成片镜头通道应显示「GPU（自检通过）」；若显示「CPU 回退」说明 GPU pass 自检未过（成片仍正确，只是出图变慢），把该行截图发我。
- 风险：取景套八羽怪时 CPU 镜头约 +5~10 ms/帧（1024 长边），可能略降取景流畅度；后续可减 tap、降预览分辨率或把 CPU 镜头向量化。GPU 预览 LUT 提速已撤回（v1.0.48 的 CPU 预览为最终基线）。

---

## 43. v1.0.52（build 63，`820cec1`，run `53297201915` success）：八羽怪旋焦（Helios 44-2 swirl bokeh）

真机反馈（用户，2027-01-02 20:21，v1.0.51 build 62）：「能显示了，但不是八羽怪的旋焦，仔细确认下八羽怪的资料」。v1.0.51 的镜头只是几何光学（桶形/色散/边角柔化/暗角/眩光），V1 里旋焦被明确留到 V2。

**核对资料（Helios 44-2）**：
- 苏联 KMZ 产，仿 Carl Zeiss Jena Biotar 58/2；双高斯 6 片 4 组，8 片光圈叶片（故称「八羽怪」），单层镀膜（逆光易起雾/泛白）；f/2，最近对焦 0.5 m。
- 旋焦成因：f/2 全开时像场边缘**口径蚀**（mechanical/optical vignetting）把圆形入瞳裁成柠檬/猫眼形，越靠边压扁越厉害，焦外光斑呈指向中心的椭圆；叠加双高斯/Biotar 的**强场曲** → 边角光斑的长轴绕光轴转动，大量杂乱亮点时看起来像绕中心旋转的漩涡（彗星/猫眼散景）。中心清晰，f/2 最强、收到 f/4 基本消失；需要背景有大量点状/缝隙亮点（树叶逆光、串灯、夜景）。

**实现（CPU 预览与 GPU 成片同构的两段式镜头链）**：
- `LensProfile` 新增 `swirl: Double`（画面角落处最大切向扫掠量 = 短边占比）；`helios44`: swirl 0.22、edgeSoftness 0.016→0.022（全开边角本就发软、同时让旋焦采样更连续）；`classic50`: swirl 0.05。`isActive` 纳入 swirl。
- 镜头链拆两段（`CPULens` 与 Metal 一致）：
  1. **光学段**：桶形畸变 → 横向色散 → 边角柔化（CPU 4-tap 十字 / GPU 12-tap disc）→ 写入平滑中间缓冲（scratch）；
  2. **旋焦段**：每像素以画面中心为圆心，在自身所在圆周上按弧长 `sweep = swirl·r²·min(W,H)`（像素）从自身位置向一侧旋转 `s·sweep` 取 N 个采样（CPU 9 / GPU 12，`s∈[0,1]`），权重 `exp(-s)`（头亮尾淡 → 彗星/拖尾），采样对象是已柔化的①缓冲（9 个采样在 17px 柔化半径上连成一条连续弧，不出现分节鬼影）；然后乘暗角、叠 veiling glare。中心 r²→0 不动（保持清晰）。旋转在像素坐标做（uv 各向异性时保持同心圆）。
- Metal：`lumaLensFragment` 改为 pass 1（不再含暗角/眩光），新增 `lumaSwirlFragment`（pass 2，`p2.x = swirl`，含暗角/眩光）；`LensRenderer` 两管线、三张纹理（source/mid/output），同一私有命令缓冲内两段编码后 commit+wait；自检仍 48×48 测试图对比 `CPULens`（阈值 mean≤6 / peak≤48 不变）。
- `CPULens` 重写：分两段 `concurrentPerform`，内部 allocate scratch（RGBA8），alpha 透传；`CPUColorLUT.apply` 调用面不变。
- 离线 Python 模拟调参：对比 swirl 0.09/0.18/0.26/0.34、decay 2.0→0.6、taps 4/5/9；4-tap 间距过大会在亮点上出现分节，9-tap + decay 1.0 + swirl 0.22 + edgeSoftness 0.022 在合成「亮点 + 锐利格子」场景下连续、无重影、边角漩涡明显、中心不变（`build/swirl_variants2.png`、`build/swirl_full_22.png`，不入包）。
- 文案：镜头选择卡片说明、`helios44`/`classic50` tagline、README 功能与已知限制同步（无深度图：旋焦按到中心距离近似焦外，对焦主体偏边缘时也会被旋化）。

产物：v1.0.52 IPA 18,447,680 B，SHA-256 `d986957bf4186544f43b68cdb7677af60dc8d10e562910769ab2322ce9b37004`，版本 1.0.52 (63)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.52 (63)，两 bundle `default.metallib` 含 `lumaLensFragment` + `lumaSwirlFragment` + `lumaLUTVertex`，二进制含 `swirl`，13 LUT 与 CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.52（关于应为 `1.0.52 (63)`）。
- 选八羽怪：取景周边（尤其四角）应出现**沿圆周旋转的拖尾/漩涡**——对着树叶缝隙光、串灯、夜景灯光或格子窗等杂乱亮点背景最明显；画面中心保持清晰；原片/胶片下都应有旋焦；成片与取景一致。
- 切「标准镜头」应完全恢复锐利；「老镜 50」只有很轻的旋焦。
- 设置 → 色彩空间 状态行：成片镜头通道为「GPU（自检通过）」则成片走 GPU 两段；若「CPU 回退」成片仍带旋焦只是慢。
- 可调项：旋焦强弱 = `LensCatalog.helios44.swirl`（0.22 为离线初值）；嫌取景不够顺可反馈，再优化 CPU 段（降 taps / 分辨率）。

---

## 44. v1.0.53（build 64，`aa9077d`，run `53299829966` success）：旋焦主体保护（Vision 人像分割，仅带旋焦的光学镜头启用）

背景：v1.0.52 出包后用户追问深度（「能搞到深度信息吗」→「砍掉无缝变焦呢」→「长焦镜头呢」→「砍掉无缝变焦，双摄和 LiDAR 都要…」→「还有好方案吗」）。结论：真深度（LiDAR/双摄视差）要放弃三摄无缝变焦 + 48MP ProRAW，长焦与 LiDAR 还不能在 AVFoundation 里同时拿。替代方案（本版采用）：**不动相机栈，用 Vision 人像分割做「主体保护」**，把人物从旋焦里排除；**仅当选了带旋焦的光学镜头时启用，只用 LUT / 标准镜头保持原路径**（用户明确要求）。

实现：
- 新增 `LumaFilm/Core/Render/SubjectMask.swift`（双目标共享，已入 `CAPTURE_SHARED_APP_SOURCES`）：
  - `SubjectMask`：`width/height/values:[Float]`（长边约 48 网格，1=主体保护，0=背景），`Sendable + Equatable`。
  - `SubjectMaskEstimator.estimate(from:context:)`：取几何/朝向已应用的帧，缩到长边 288 px → `VNGeneratePersonSegmentationRequest`（`.balanced`，`kCVPixelFormatType_OneComponent8`）→ 读 pixelBuffer 降采样成网格（峰值 ≤0.05 视为无人返回 nil）；`sample(_:u:v:)` 双线性查表。
  - `SubjectMaskTracker`：后台串行队列、`minInterval 0.12s` 节流、`busy` 防重入；`submit(source:settings:store:)` 先套 `RenderPipeline.applyGeometry` 再估；结果指数平滑（旧 0.45 / 新 0.55），无人时 0.6 衰减至清空；`reset()` 清状态。
- `PreviewFrameStore`：`Snapshot.subjectMask`、`updateSubjectMask(_:)`；`updateLens` 切到无旋焦镜头（`swirl<=0.001`）清空 mask、`updateOrientation(front:)` 与 `clear()` 也清空。
- `PreviewRenderer.draw`：仅 `(snapshot.lens?.swirl ?? 0) > 0.001` 时 `maskTracker.submit(...)`，否则 `maskTracker.reset()`；`processPreview(..., subjectMask: snapshot.subjectMask)`。
- `CPULens.apply(..., swirlGuard:)`：每像素 `localSwirl = swirl * (1 - clamp(sample(mask,u+0.5,v+0.5)))`；`localSwirl <= 0.002` 直接取 stage-1 中心像素（受保护区零额外采样、保持锐利），否则弧长按 `localSwirl` 收缩。`CPUColorLUT.apply(..., lensMask:)` 透传。
- `RenderPipeline`：`process/processPreview/render/applyColor` 加 `subjectMask`；成片（`allowGPULens`）当 `lens.swirl > 0.001` 且无蒙版时在几何后 `SubjectMaskEstimator.estimate` 一次；预览沿用 store 蒙版。
- `LensRenderer.apply(_:profile:subjectMask:)`：蒙版转 `r8Unorm` 小纹理（×255），无蒙版绑 1×1 零纹理缓存；`p2 = (swirl, hasMask, 0, 0)`；`lumaSwirlFragment` 增 `texture2d<float> guardMask [[texture(1)]]`，`protect = hasMask ? clamp(guardMask.sample(uv).r) : 0`，`swirl *= (1 - protect)`；自检仍 `subjectMask: nil`。
- 文案：镜头选择卡片说明（人物保持清晰、只有背景旋转）、README（含只在旋焦镜头启用 + 已知限制）。

产物：v1.0.53 IPA 18,464,294 B，SHA-256 `709c50571261063f7cf98a93b1165976ce36c2a2379c75b1f80b934ed60818ec`，版本 1.0.53 (64)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.53 (64)，两 bundle `default.metallib` 含 `lumaSwirlFragment` + `lumaLensFragment`，二进制含 `SubjectMask` / `VNGeneratePersonSegmentationRequest` / `subjectMask`，13 LUT 与 CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.53（关于应为 `1.0.53 (64)`）。
- 选**八羽怪**对着人：人物保持清晰不旋，背景仍旋转；人移动/进出画面约 0.1–0.3 s 平滑跟随（不闪）。
- 只套胶片 LUT（标准镜头 / 原片）或任何未选旋焦镜头时：与之前模式一致（不跑分割、无蒙版）。
- 拍一张带人成片：人物 clear、背景旋转（成片走 GPU 着色器 guardMask / 回退 CPU 同一公式）。
- 设置 → 色彩空间 镜头通道状态照旧。
- 已知限制：只做人像分割（宠物/物体/多人物遮挡边界仍会被旋到）；近处前景物体也会旋；预览后台约 8 Hz 跑 Vision（真机确认帧率无明显下降）。

---

## 45. v1.0.54（build 65，`37c2f9b`，run `53301879907` success）：修 48MP 打不开 + 旋焦改「仅高光」（不再整片涂抹）

真机反馈（用户，2027-01-02 21:06，v1.0.53 build 64）：「我发现普通模式下48MP打不开，还有旋焦做的太假了」。

**① 48MP 打不开的根因（真实 bug，与镜头无关）**：
- `CaptureFormatPanel.effectiveMegapixels` 在 `choice == 0` 时回退到 `activeOptions.last`；而 `CameraModel.offeredRawOptions` 会为 48MP 主机**追加** 48MP 桶（`mainHighResOption`）→ `activeOptions.last == 48` → 48 MP 芯片显示为已选中（`selected = effectiveMegapixels == 48`），`resolutionChip` 的 `guard let option, !selected else { return }` 把点击吞掉 → `rawMegapixelsChoice` 永远是 0 → `wants48MPMode`（要求 `rawMegapixelsChoice == 48`）永远 false → 无法进 48MP 模式（ProRAW 48 同样中招）。
- 修复：面板默认改取设备自身桶（`camera.rawResolutionOptions` / `camera.standardResolutionOptions` 的末位 = 24MP）；`effectiveStandardMegapixels` 回退同改 `standardResolutionOptions.last`。
- 同时**标准（HEIC/JPEG）也开放 48MP**：`CameraModel.offeredStandardOptions`（`standardResolutionOptions` + 48MP 主机桶 + 24MP）；`bucket(for:raw:false)` 候选加入 `spec.raw`；`prioritization`：>30MP 时 RAW `.balanced`、非 RAW `.quality`；`wants48MPMode` 改为「ProRAW/标准任一选 48 且主机有 48MP 桶」；`CaptureFormatPanel.activeOptions` 用 `offeredStandardOptions`；标准 48 文案与 `unavailableCaption`（24 仅标准、48 不支持）更新。

**② 旋焦「太假」重做（仅高光旋焦 + 平滑柔化）**：
- 问题：v1.0.52 对整个周边所有像素做弧线涂抹（墙/家具/结构被拖成波纹，像扭动滤镜）；且 CPU 第一段的 4-tap 十字柔化把点光源劈成 4 个菱形鬼影。
- 改法（CPU `CPULens` 与 GPU `lumaSwirlFragment` 同公式）：
  1. 旋焦只作用于**高光**：`hl = smoothstep(0.52, 0.86, luma)`（对 stage-1 输出求亮度）；中间调/暗部不旋、保持结构，仅保留原有边角柔化/暗角/眩光。主体保护权重 `×(1-protect)` 仍乘在混入权重上。
  2. 弧带采样：`sweepPx = swirl·r²·minDim`，9(CPU)/12(GPU) taps 沿圆周头部权重 1 → 尾部 `exp(-0.6·s)`，结果 `×1.9` 保亮、`clamp`，再按 `hl` 与原像素混合 `base + (arc-base)·weight`。
  3. CPU stage-1 边角柔化改 **12-tap 黄金角圆盘**（与 shader 一致）：`ang = k·2.39996323, r = sqrt((k+0.5)/12)·soft`，消除点光源菱形鬼影。
  4. `helios44.swirl`: 0.22 → 0.24；`classic50` 0.05 不变。
- 离线 Python 对比（`build/swirl_v2_compare.png`、`build/swirl_v2_hl_full.png`、`build/swirl_v2_crops.png`，不入包）：旧版整片涂抹明显；高光版墙面/窗格保持结构，亮点成旋转弧带；全分辨率 crop 确认无 4 点鬼影。
- 性能：CPU 第一段 12 taps（仅柔化区），第二段仅高光像素（`weight>0.002`）才算 9 tap 弧，暗场接近原速；取景八羽怪成本略升。

产物：v1.0.54 IPA 18,461,827 B，SHA-256 `7ef9e5877a88fa4c8c62a67035d1460773bf5183a88acda5c2cddd0865f5eb40`，版本 1.0.54 (65)，`dist/LumaFilm.ipa` 已替换；解包核对 App / appex 1.0.54 (65)，两 bundle `default.metallib` 含 `lumaLensFragment` + `lumaSwirlFragment`，13 LUT 与 CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 v1.0.54（关于应为 `1.0.54 (65)`）。
- 格式面板：ProRAW 与标准下 48 MP 芯片都应可点（默认 24 MP 高亮）；点 48 MP → 切物理主摄、徽标显示 ProRAW 48 / 标准 48；标准 48 出 48MP HEIC（`.quality` 单帧，略慢）；拍出文件核对应为 8064×6048；选回 12/24 恢复虚拟三摄无缝变焦。
- 八羽怪：只有亮点/光斑旋成弧带（串灯、树叶缝隙光、夜景最明显），墙面/家具不再被涂抹；人物仍被主体保护；成片同样。嫌旋焦太强/太弱可调 `LensCatalog.helios44.swirl`。
- 若标准 48MP HEIC 报错或文件不是 48MP，或取景帧率明显下降，告知。

---

## 46. v1.0.55（build 66，`9b1f63c`，main run `53302641605` success；tag run 排队中）：mip 金字塔柔化消除织纹鬼影 + 仅高光旋焦

用户发来 v1.0.53 (64) 成片（夜景城市，Portra 800 + 八羽怪，2930×4209 片边）：要求「仔细看看旋焦」。放大取景边缘（`build/v53_crop_*.png`，不入包）发现：
1. 整个被旋的外围布满规则**织物/菱形网格**：`edgeSoftness 0.022 × 短边` 在 24MP 下≈66px 的模糊半径用 12-tap 黄金角盘稀疏采样，高对比夜景每个点光/亮窗被复制成 12 个玫瑰结鬼影 → 密集规则纹；再经 9-tap 弧采样梳成弧形网纹。
2. 整片周边（墙、暗部、建筑）被弧抹成波纹（v1.0.53 全像素旋焦），不像真镜头。

v1.0.54 已改为「仅高光旋焦」，但 CPU 第一段仍是 12-tap 黄金角盘（夜景成片走 GPU 同样问题）→ 本版把柔化整体换成 **mip 金字塔**：
- **Metal**：`lumaLensFragment`（pass1）只做桶形畸变 + 横向色散 → 写 `mid` 纹理（`mipmapLevelCount = levels`，`bgra8Unorm` `.shared`）；blit `generateMipmaps(for: mid)`；`lumaSwirlFragment`（pass2）用 `sampler(filter::linear, mip_filter::linear)` + 显式 `level(lod)`：`soft = p0.z·r2·minDim`，`lod = min(log2(max(1, 2·soft)), p3.x)`；`base = sample(uv, lod)` → 亮度 `smoothstep(0.52,0.86)` 得高光权重，×`(1-guardMask)`，弧采样 `12 taps exp(-0.6·s)`（同样 `level(lod)`）→ `arc = clamp(avg×1.9)` → `mix(base, arc, weight)` → 暗角 → 眩光。`p3 = (maxLod,0,0,0)`（新增 buffer(3)）。
- **CPU `CPULens`**（预览 + 成片回退）：stage1 = 畸变+CA 写 mip level0；stage1b 逐级 2×2 盒式降采样构建 mip 链；stage2 按 `lod` 三线性采样 mip（`sampleSoft` 两层双线性+插值），高光权重/9-tap 弧/×1.9/暗角/眩光与 shader 同公式；`CPULens.mipLevelCount(softRadius:)` 与 `LensRenderer` 共享并按纹理尺寸 clamp（`Int(log2(min(w,h)))+1`）。
- 参数：helios `swirl 0.24`、`edgeSoftness 0.022`、高光阈值 0.52/0.86、衰减 0.6、boost 1.9 不变。
- 离线 Python（`build/swirl_v3_mip.png`、`build/swirl_v3_mip_crops.png`）：mip 柔化后点光斑为干净圆斑，边角亮点成弧形拖尾，背景格线保持结构。
- 指标：CPU stage1 不再做多 tap 盘采样（仅 3 个 CA 采样）+ 廉价 mip 降采样；stage2 对非高光像素只做 1 次 trilinear 采样 → 预览八羽怪开销应低于 v1.0.54。

产物：v1.0.55 IPA 18,466,482 B，SHA-256 `1ff05e99b97f6e6fa19f3fb6a29084a97677cbf953739dc9f526f4d51fec2130`（取自 main 同提交成功的 run `53302641605` artifact，已替换 dist）；tag 运行先后两次因 macOS runner 排队 15 分钟被取消（run `53302648017` / `53304357236`），`build/retry_ci_tag.py` 正在循环重推 tag 直到成功挂 Release。解包核对 App / appex `1.0.55 (66)`，两 bundle `default.metallib` 含 `lumaSwirlFragment` + `lumaLensFragment`，二进制含 `SubjectMask`/`offeredStandardOptions`，13 LUT 与 CameraCapture 元数据完整。

真机验证：
- iloader 覆盖安装 `dist/LumaFilm.ipa`（关于应为 `1.0.55 (66)`）。
- 八羽怪拍夜景/串灯/树叶缝隙：被旋区域**不再有织物网格**，光斑先是圆斑再沿圆周拖成弧形；墙面、建筑、暗部保持结构不涂抹；中心清晰。
- 人像：人物（主体保护）不旋，背景亮点旋转。
- 若成片镜头通道显示「CPU 回退」（设置 → 色彩空间）：说明 GPU mip 生成失败已自动回退 CPU，成片仍正确但慢，把状态行发我。
