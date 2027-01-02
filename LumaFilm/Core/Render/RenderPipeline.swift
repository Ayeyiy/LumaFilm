import CoreImage
import Foundation
import Metal

/// Builds the Core Image filter graph for one look.
///
/// Filters run in Core Image's standard **extended linear sRGB working space**
/// (`ColorSpaceResolver.workingSpace`); the inputs are display-referred sRGB
/// (camera feed, decoded photos). The film `.cube` LUTs are baked sRGB → sRGB
/// and are applied in that encoded domain on the CPU (`CPUColorLUT`), together
/// with the vintage-lens optics (`CPULens`) when the lens stage runs there.
///
/// Pipeline order:
///
///   geometry (rotate / flip / crop)
///   → lens (vintage optics: GPU pass for stills when it passed its
///     self-check, otherwise on the CPU in the same byte pass as the LUT)
///   → exposure (EV gain)
///   → warmth / tint channel gains
///   → LUT stack (spektrafilm look, optional second LUT, each with strength)
///   → contrast → highlight recovery / shadow lift → saturation → vibrance → fade
///   → unsharp mask
///   → halation → film grain → vignette
///
/// The functions are pure: the same code runs for the Metal viewfinder preview,
/// the editor preview and the full-resolution export. The live viewfinder
/// never uses custom Metal passes: its whole lens + colour stage is the single
/// `CPUColorLUT` byte pass (interleaving custom Metal passes with Core Image on
/// one open command buffer came out blank on device in v1.0.49/v1.0.50).
enum RenderPipeline {
    private static let linearCubeLock = NSLock()
    private static var linearCubeCache: [String: Data] = [:]
    /// Long edge used to normalise pixel-based effect radii, so a 1440 px
    /// preview and a 4032 px export show the same grain and halation size.
    static let referenceExtent: CGFloat = 1600

    // MARK: - Entry points

    /// Full pipeline for a still image (export / editor preview / thumbnails /
    /// camera capture). The vintage-lens optics run as the GPU pass first (when
    /// it has passed its self-check); otherwise they run on the CPU inside the
    /// LUT byte pass.
    static func process(
        _ input: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        lens: LensProfile? = nil,
        subjectMask: SubjectMask? = nil
    ) -> CIImage {
        render(input, settings: settings, cubes: cubes, lens: lens, subjectMask: subjectMask, allowGPULens: true)
    }

    /// Preview path: downscale first, then run the same pipeline with the
    /// lens optics handled on the CPU in the LUT byte pass (no custom Metal).
    /// `maxDimension` keeps the per-frame cost bounded.
    static func processPreview(
        _ source: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        maxDimension: CGFloat = 1440,
        lens: LensProfile? = nil,
        subjectMask: SubjectMask? = nil
    ) -> CIImage {
        var image = normalize(source)
        let longest = max(image.extent.width, image.extent.height)
        if longest > maxDimension, longest > 0 {
            // Bilinear downscale instead of Lanczos: a 4K sensor frame shrinks
            // to <= maxDimension every frame, and the Lanczos filter was the
            // single most expensive stage of the live preview. The live view is
            // already near 1:1 with the drawable after this, so the softer
            // resampling is not visible.
            let scale = maxDimension / longest
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return normalize(render(image, settings: settings, cubes: cubes, lens: lens, subjectMask: subjectMask, allowGPULens: false))
    }

    private static func render(
        _ input: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        lens: LensProfile?,
        subjectMask: SubjectMask?,
        allowGPULens: Bool
    ) -> CIImage {
        var image = normalize(input)
        image = applyGeometry(image, settings: settings)
        // Vintage-lens optical pass (distortion / CA / edge softness /
        // vignetting / veiling glare / swirl) sits between the lens and the
        // film: before exposure and the film LUT, independent of the look.
        // Stills run it on the GPU when that pass verified itself; the preview
        // and the fallback run the same optics on the CPU inside `CPUColorLUT`.
        var cpuLens: LensProfile? = lens?.isActive == true ? lens : nil
        // Subject protection: the live viewfinder supplies an async mask from
        // `PreviewFrameStore`; stills estimate it once on this frame (already
        // geometry-applied) so detected people stay out of the swirl.
        var mask = subjectMask
        if mask == nil, allowGPULens, let lens, lens.swirl > 0.001 {
            mask = SubjectMaskEstimator.estimate(from: image, context: RenderService.shared.srgbContext)
        }
        if allowGPULens, let lens, cpuLens != nil,
           let lensed = LensRenderer.shared.apply(image, profile: lens, subjectMask: mask) {
            image = lensed
            cpuLens = nil
        }
        let extent = image.extent
        let referenceScale = max(extent.width, extent.height) / referenceExtent
        image = applyColor(image, settings: settings, cubes: cubes, cpuLens: cpuLens, cpuLensMask: mask)
        image = applyEffects(image, settings: settings, referenceScale: referenceScale, extent: extent)
        return image
    }

    /// Moves the image origin to (0, 0). Rotation, flips and blurs all shift
    /// extents; normalising keeps every downstream crop straightforward.
    static func normalize(_ image: CIImage) -> CIImage {
        let extent = image.extent
        if extent.origin == .zero { return image }
        return image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
    }

    // MARK: - Geometry

    static func applyGeometry(_ image: CIImage, settings: LookSettings) -> CIImage {
        var output = normalize(image)

        let turns = ((settings.rotationQuarterTurns % 4) + 4) % 4
        if turns != 0 {
            // Negative angle = clockwise in Core Image's y-up coordinate space.
            let angle = -CGFloat(turns) * .pi / 2
            output = output.transformed(by: CGAffineTransform(rotationAngle: angle))
            output = normalize(output)
        }

        if settings.flipHorizontal {
            output = output.transformed(by: CGAffineTransform(scaleX: -1, y: 1))
            output = normalize(output)
        }

        if let ratio = settings.aspectRatio.ratio {
            let extent = output.extent
            let current = extent.width / max(extent.height, 1)
            var crop = extent
            if current > ratio + 0.0001 {
                let width = max(1, (extent.height * ratio).rounded(.down))
                crop = CGRect(x: ((extent.width - width) / 2).rounded(.down), y: 0, width: width, height: extent.height)
            } else if current < ratio - 0.0001 {
                let height = max(1, (extent.width / ratio).rounded(.down))
                crop = CGRect(x: 0, y: ((extent.height - height) / 2).rounded(.down), width: extent.width, height: height)
            }
            if crop.width >= 1, crop.height >= 1 {
                output = output.cropped(to: crop)
            }
            output = normalize(output)
        }
        return output
    }

    // MARK: - Colour

    static func applyColor(
        _ input: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        cpuLens: LensProfile? = nil,
        cpuLensMask: SubjectMask? = nil
    ) -> CIImage {
        var image = input

        // 1. Exposure (EV gain in the sRGB working space).
        if abs(settings.exposure) > 0.001 {
            image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": settings.exposure])
        }

        // 2. Warmth / tint as simple, predictable channel gains.
        if abs(settings.warmth) > 0.001 || abs(settings.tint) > 0.001 {
            let warmth = Float(min(max(settings.warmth, -1), 1))
            let tint = Float(min(max(settings.tint, -1), 1))
            let red = 1 + 0.16 * warmth
            let green = 1 + 0.10 * tint - 0.02 * abs(warmth)
            let blue = 1 - 0.16 * warmth
            image = applyChannelGains(image, red: red, green: green, blue: blue)
        }

        // 3. Lens + LUT stack. The vintage-lens optics (when not already done
        //    by the GPU pass) and the primary film LUT share ONE CPU byte pass
        //    in the sRGB-encoded domain (see `CPUColorLUT`): pre-LUT graph →
        //    sRGB bytes → [lens] → trilinear lookup + strength mix → CGImage.
        //    A secondary LUT, if selected, runs as a second CPU pass.
        let primary = cubes.cube(for: settings.primaryLookID)
        let primaryLevel = min(max(settings.primaryIntensity, 0), 1)
        let lensActive = cpuLens?.isActive == true
        let primaryActive = primary != nil && primaryLevel > 0.001
        if lensActive || primaryActive {
            let cube = primaryActive ? primary : nil
            // The film print LUTs lift mid-grey by about a stop (Portra 400
            // maps sRGB 128 -> ~193), so the LUT step trims -0.9 EV before the
            // lookup. The trim lives inside the LUT step on purpose: at 0 % the
            // untouched image is returned and "原片" keeps its exposure.
            let step = cube != nil
                ? image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": LookSettings.filmExposureBias])
                : image
            if let rendered = CPUColorLUT.apply(
                step,
                cube: cube,
                intensity: cube != nil ? primaryLevel : 0,
                context: RenderService.shared.srgbContext,
                lens: lensActive ? cpuLens : nil,
                lensMask: lensActive ? cpuLensMask : nil
            ) {
                image = rendered
            }
        }
        if let secondary = cubes.cube(for: settings.secondaryLookID) {
            image = applyLUT(image, cube: secondary, intensity: settings.secondaryIntensity)
        }

        // 4. Tone: contrast, then highlight recovery / shadow lift.
        let monochrome = settings.monochrome
        let contrastAmount = Float(1 + settings.contrast * 0.55) + (monochrome ? 0.06 : 0)
        let saturationAmount: Float = monochrome ? 0 : Float(max(0, 1 + settings.saturation))
        if abs(contrastAmount - 1) > 0.001 || abs(saturationAmount - 1) > 0.001 || monochrome {
            image = image.applyingFilter("CIColorControls", parameters: [
                "inputContrast": contrastAmount,
                "inputSaturation": saturationAmount,
                "inputBrightness": 0.0,
            ])
        }

        if settings.highlights > 0.001 || settings.shadows > 0.001 {
            let highlightAmount = Float(max(0.2, 1 - min(max(settings.highlights, 0), 1) * 0.6))
            let shadowAmount = Float(min(max(settings.shadows, 0), 1) * 0.55)
            image = image.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": highlightAmount,
                "inputShadowAmount": shadowAmount,
            ])
        }

        // 5. Vibrance (skipped for monochrome).
        if !monochrome, abs(settings.vibrance) > 0.001 {
            image = image.applyingFilter("CIVibrance", parameters: [
                "inputAmount": Float(min(max(settings.vibrance, -1), 1)),
            ])
        }

        // 6. Fade: lifted blacks with a gentle roll-off toward white.
        if settings.fade > 0.001 {
            let lift = CGFloat(min(max(settings.fade, 0), 1)) * 0.13
            image = image.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: lift),
                "inputPoint1": CIVector(x: 0.25, y: 0.25 + lift * 0.55),
                "inputPoint2": CIVector(x: 0.5, y: 0.5 + lift * 0.25),
                "inputPoint3": CIVector(x: 0.75, y: 0.75 + lift * 0.06),
                "inputPoint4": CIVector(x: 1, y: 1),
            ])
        }

        // 7. Detail.
        if settings.sharpen > 0.001 {
            image = image.applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": Float(min(max(settings.sharpen, 0), 1)) * 0.9,
            ])
        }
        return image
    }

    /// Multiplies the RGB channels by independent gains (alpha untouched).
    static func applyChannelGains(_ image: CIImage, red: Float, green: Float, blue: Float) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(red), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(green), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(blue), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ])
    }

    /// Applies a 3D LUT, then mixes it with the input by `intensity`
    /// (0 = untouched, 1 = full LUT).
    ///
    /// The lookup runs on the CPU in the **sRGB-encoded display domain**
    /// (`CPUColorLUT`): the pre-LUT graph is materialised as sRGB 8-bit bytes
    /// (Core Image performs the linear -> sRGB encode once) and the `.cube`
    /// table is evaluated with trilinear interpolation directly on those
    /// bytes, exactly as it was baked and as the offline reference does. No
    /// `CIColorCube`, no Metal 3D texture, no texture coordinates, no command
    /// buffer: nothing is left to reinterpret the values.
    ///
    /// History: handing the cube to the GPU never matched the reference on
    /// device. Core Image's `CIColorCube` got linear values (v1.0.8-v1.0.14)
    /// and the Metal 3D-texture pass of v1.0.15-v1.0.17 still produced a
    /// crushed, red-shifted frame whenever a film was selected, while the
    /// plain "原片" (no LUT) path was correct. v1.0.49 moved the viewfinder
    /// look-up back to a Metal 3D texture on the open preview command buffer;
    /// on device the viewfinder came out blank (v1.0.50 report), so the
    /// preview returned to this CPU path for good. If the lookup cannot run
    /// the untouched image is returned - never a cube evaluated in a wrong
    /// domain.
    static func applyLUT(
        _ image: CIImage,
        cube: CubeLUT,
        intensity: Double
    ) -> CIImage {
        let level = min(max(intensity, 0), 1)
        guard level > 0.001 else { return image }
        // The film print LUTs lift mid-grey by about a stop (Portra 400 maps
        // sRGB 128 -> ~193), so the LUT step trims -0.9 EV before the lookup.
        // The trim lives inside the LUT step on purpose: at 0 % the untouched
        // image is returned and "原片" keeps the original exposure.
        let biased = image.applyingFilter("CIExposureAdjust", parameters: [
            "inputEV": LookSettings.filmExposureBias,
        ])
        if let rendered = CPUColorLUT.apply(
            biased,
            cube: cube,
            intensity: level,
            context: RenderService.shared.srgbContext
        ) {
            return rendered
        }
        return image
    }

    // MARK: - Film texture

    static func applyEffects(
        _ input: CIImage,
        settings: LookSettings,
        referenceScale: CGFloat,
        extent: CGRect
    ) -> CIImage {
        var image = input
        if settings.halation > 0.001 {
            image = applyHalation(
                image,
                strength: settings.halation,
                threshold: settings.halationThreshold,
                radius: settings.halationRadius,
                referenceScale: referenceScale,
                extent: extent
            )
        }
        if settings.grain > 0.001 {
            image = applyGrain(
                image,
                amount: settings.grain,
                size: settings.grainSize,
                referenceScale: referenceScale,
                extent: extent
            )
        }
        if settings.vignette > 0.001 {
            image = applyVignette(image, amount: settings.vignette, extent: extent)
        }
        return image.cropped(to: extent)
    }

    /// Explicit `base + glow` for halation: RGB sum, base alpha kept. Replaces
    /// `CIAdditionCompositing`, whose alpha semantics are not something we can
    /// rely on being a plain sum on every OS version (with a glow alpha of 1
    /// an alpha-weighted composite would replace the whole frame with the
    /// glow — a nearly black image).
    private static let addGlowKernel: CIColorKernel? = {
        let source = """
        kernel vec4 lumaAddGlow(__sample glow, __sample base) {
            return vec4(base.rgb + max(glow.rgb, vec3(0.0)), base.a);
        }
        """
        return CIColorKernel(source: source)
    }()

    /// Halation: bright areas bleed through the film base as a soft red-orange
    /// glow. Isolate highlights above `threshold`, blur them, tint warm and add.
    static func applyHalation(
        _ image: CIImage,
        strength: Double,
        threshold: Double,
        radius: Double,
        referenceScale: CGFloat,
        extent: CGRect
    ) -> CIImage {
        let cutoff = Float(min(max(threshold, 0.3), 0.98))
        let gain = 1.0 / max(1.0 - cutoff, 0.02)
        let bias = -cutoff * gain
        let lumaWeights = CIVector(
            x: CGFloat(0.2126 * gain),
            y: CGFloat(0.7152 * gain),
            z: CGFloat(0.0722 * gain),
            w: 0
        )
        var glow = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": lumaWeights,
            "inputGVector": lumaWeights,
            "inputBVector": lumaWeights,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: CGFloat(bias), y: CGFloat(bias), z: CGFloat(bias), w: 0),
        ])
        glow = glow.applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
        ])
        let blurRadius = max(1.0, (5.0 + 42.0 * CGFloat(min(max(radius, 0), 1))) * max(referenceScale, 0.04))
        glow = glow
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blurRadius])
            .cropped(to: extent)

        let level = CGFloat(min(max(strength, 0), 1)) * 0.95
        glow = glow.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1.0 * level, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.36 * level, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.14 * level, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ])
        if let kernel = Self.addGlowKernel,
           let added = kernel.apply(extent: extent, arguments: [glow, image]) {
            return added.cropped(to: extent)
        }
        return image.cropped(to: extent)
    }

    /// Monochrome grain: uniform noise is softened to the requested grain size,
    /// centred on neutral grey and blended with soft light (neutral = no-op).
    ///
    /// `CIRandomGenerator` emits four *independent* random channels, alpha
    /// included, and Core Image treats every filter image as premultiplied.
    /// Running that raw noise through `CIColorMatrix` (forcing alpha to 1) is
    /// not safe: the premultiplied colour channels are still `rgb = random ×
    /// random alpha`, and any unpremultiply in the graph divides by a value
    /// that can be close to zero, which explodes into heavy black / coloured
    /// speckle. Flatten the noise over opaque black with `CISourceOverCompositing`
    /// first — that yields an opaque image (alpha = 1) whose RGB is the raw
    /// random value in [0, 1] with no division anywhere. Every stage after this
    /// point keeps alpha at 1 and RGB inside [0, 1], so the soft-light blend is
    /// provably bounded.
    static func applyGrain(
        _ image: CIImage,
        amount: Double,
        size: Double,
        referenceScale: CGFloat,
        extent: CGRect
    ) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage?.cropped(to: extent) else { return image }

        // Flatten over opaque black: out.rgb = noise.rgb (bounded [0, 1]), out.a = 1.
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: extent)
        let opaqueNoise = noise.applyingFilter("CISourceOverCompositing", parameters: [
            kCIInputBackgroundImageKey: black,
        ])

        // Collapse to a single grey channel (the red channel); alpha is already 1.
        var grain = opaqueNoise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ])
        let blurRadius = max(0.2, (0.3 + CGFloat(min(max(size, 0), 1)) * 1.5) * max(referenceScale, 0.04))
        grain = grain
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blurRadius])
            .cropped(to: extent)

        // Centre the [0, 1] noise on neutral 0.5 and scale it to the requested
        // strength: range [0.5 − k/2, 0.5 + k/2] with k = amount × 0.55.
        let strength = CGFloat(min(max(amount, 0), 1)) * 0.55
        let bias = 0.5 * (1 - strength)
        let layer = grain.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
        ]).cropped(to: extent)
        return layer
            .applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
    }

    /// Vignette: radial gradient multiplied over the image (white centre → grey edge).
    static func applyVignette(_ image: CIImage, amount: Double, extent: CGRect) -> CIImage {
        let level = CGFloat(min(max(amount, 0), 1))
        let edge = 1 - level * 0.85
        let inner = min(extent.width, extent.height) * 0.32
        let outer = CGFloat(hypot(Double(extent.width), Double(extent.height))) * 0.56
        guard let gradient = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: extent.midX, y: extent.midY),
            "inputRadius0": inner,
            "inputRadius1": max(outer, inner + 1),
            "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
            "inputColor1": CIColor(red: edge, green: edge, blue: edge, alpha: 1),
        ])?.outputImage?.cropped(to: extent) else { return image }
        return gradient
            .applyingFilter("CIMultiplyBlendMode", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
    }
}
