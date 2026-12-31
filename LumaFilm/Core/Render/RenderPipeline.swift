import CoreImage
import Foundation

/// Builds the Core Image filter graph for one look.
///
/// Pipeline order (mirrors a negative → print → scan workflow as far as a
/// display-referred sRGB signal allows):
///
///   geometry (rotate / flip / crop)
///   → exposure (linear light)
///   → warmth / tint channel gains
///   → LUT stack (spektrafilm look, optional second LUT, each with strength)
///   → contrast → highlight recovery / shadow lift → saturation → vibrance → fade
///   → unsharp mask
///   → halation → film grain → vignette
///
/// The functions are pure: the same code runs for the Metal viewfinder preview,
/// the editor preview and the full-resolution export.
enum RenderPipeline {
    /// Long edge used to normalise pixel-based effect radii, so a 1440 px
    /// preview and a 4032 px export show the same grain and halation size.
    static let referenceExtent: CGFloat = 1600

    // MARK: - Entry points

    /// Full pipeline for a still image (export / editor preview / thumbnails).
    static func process(_ input: CIImage, settings: LookSettings, cubes: ResolvedCubes) -> CIImage {
        var image = normalize(input)
        image = applyGeometry(image, settings: settings)
        let extent = image.extent
        let referenceScale = max(extent.width, extent.height) / referenceExtent
        image = applyColor(image, settings: settings, cubes: cubes)
        image = applyEffects(image, settings: settings, referenceScale: referenceScale, extent: extent)
        return image
    }

    /// Live viewfinder path: downscale the sensor frame first, then run the
    /// same pipeline. `maxDimension` keeps the per-frame GPU cost bounded.
    static func processPreview(
        _ source: CIImage,
        settings: LookSettings,
        cubes: ResolvedCubes,
        maxDimension: CGFloat = 1440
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
        return normalize(process(image, settings: settings, cubes: cubes))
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

    static func applyColor(_ input: CIImage, settings: LookSettings, cubes: ResolvedCubes) -> CIImage {
        var image = input

        // 1. Exposure in linear light.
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

        // 3. LUT stack: primary look, then optional secondary LUT.
        if let primary = cubes.cube(for: settings.primaryLookID) {
            image = applyLUT(image, cube: primary, intensity: settings.primaryIntensity)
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

    /// Applies a 3D LUT in sRGB-encoded space, then mixes it with the input by
    /// `intensity` (0 = untouched, 1 = full LUT).
    ///
    /// The cube files are baked as sRGB → sRGB (display-referred), while the
    /// render context works in extended linear sRGB. The lookup therefore has
    /// to be wrapped in explicit transfer-function math:
    ///
    ///   linear → sRGB encode → `CIColorCube` → sRGB decode → linear
    ///
    /// The encode / decode steps must NOT be Core Image's built-in
    /// `CILinearToSRGBToneCurve` / `CISRGBToneCurveToLinear` filters. Those are
    /// colour-space conversion filters: Core Image folds them into the colour
    /// management around neighbouring filters, so on device they cancelled
    /// themselves out and the cube lookup ran on the **linear** working values
    /// (`cube(linear)`) with the result shown as-is. That is why v1.0.8 and
    /// v1.0.9 still looked crushed to black with a red push on warm light: the
    /// cube's shadow toe (~0.05) landed on mid-grey values (~0.18 → 0.05) and
    /// warm light collapsed to dark red.
    ///
    /// Instead both transfer functions are custom `CIColorKernel`s. A colour
    /// kernel's arithmetic is applied verbatim to the working-space values —
    /// no tagging, no automatic conversion — around a plain (not colour
    /// managed) `CIColorCube`. The decode kernel also performs the strength
    /// mix in linear light, so 0 % = untouched frame, 100 % = full film render
    /// and every step in between is a true linear blend. This matches the
    /// reference renderer (`look()` in SpektraCam's grade shader: encode →
    /// tetrahedral lookup → decode → `mix(input, graded, strength)`).
    static func applyLUT(_ image: CIImage, cube: CubeLUT, intensity: Double) -> CIImage {
        let level = Float(min(max(intensity, 0), 1))
        guard level > 0.001 else { return image }
        guard let encode = LUTKernels.encode,
              let decodeMix = LUTKernels.decodeMix else {
            return applyLUTFallback(image, cube: cube, level: level)
        }
        // Working space is either extended linear sRGB or extended linear
        // Display P3 ("色彩空间" setting). The cube is sRGB-domain, so in P3
        // mode convert the working signal to linear sRGB primaries first, run
        // the lookup there, then convert the graded result back to P3 primaries.
        let spaces = ColorSpaceResolver.current
        let base = convertWorkingToSRGB(image, spaces: spaces)
        guard let encoded = encode.apply(extent: base.extent, arguments: [base]) else {
            return applyLUTFallback(image, cube: cube, level: level)
        }
        let cubed = encoded.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": cube.size,
            "inputCubeData": cube.rgbaData,
        ])
        guard let mixed = decodeMix.apply(extent: cubed.extent, arguments: [
            cubed, base, NSNumber(value: level),
        ]) else {
            return applyLUTFallback(image, cube: cube, level: level)
        }
        return convertSRGBToWorking(mixed, spaces: spaces)
    }

    /// Linear working-space signal → linear sRGB primaries (identity in sRGB mode).
    private static func convertWorkingToSRGB(_ image: CIImage, spaces: ResolvedColorSpaces) -> CIImage {
        guard let matrix = spaces.workingToSRGB else { return image }
        return applyMatrix(image, matrix)
    }

    /// Linear sRGB primaries → linear working-space signal (identity in sRGB mode).
    private static func convertSRGBToWorking(_ image: CIImage, spaces: ResolvedColorSpaces) -> CIImage {
        guard let matrix = spaces.srgbToWorking else { return image }
        return applyMatrix(image, matrix)
    }

    /// 3×3 row-major chroma matrix applied in linear light (alpha preserved).
    private static func applyMatrix(_ image: CIImage, _ m: [CGFloat]) -> CIImage {
        guard m.count == 9 else { return image }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: m[0], y: m[1], z: m[2], w: 0),
            "inputGVector": CIVector(x: m[3], y: m[4], z: m[5], w: 0),
            "inputBVector": CIVector(x: m[6], y: m[7], z: m[8], w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        ])
    }

    /// Last-resort path if the custom kernels fail to compile (not expected):
    /// colour-space lookup at full strength blended over the base.
    private static func applyLUTFallback(_ image: CIImage, cube: CubeLUT, level: Float) -> CIImage {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let graded = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": cube.size,
            "inputCubeData": cube.rgbaData,
            "inputColorSpace": sRGB,
        ])
        guard level < 0.999 else { return graded }
        let amount = CGFloat(level)
        let scaled = graded.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: amount, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: amount, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: amount, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: amount),
        ])
        return scaled.applyingFilter("CISourceOverCompositing", parameters: [
            kCIInputBackgroundImageKey: image,
        ])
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
        return glow
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: extent)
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

/// Transfer-function colour kernels for `RenderPipeline.applyLUT`.
///
/// A `CIColorKernel` is evaluated on the raw working-space (extended linear
/// sRGB) values and its output is stored back in the working space — Core
/// Image never reinterprets it as a different colour space. That makes the
/// encode → cube → decode chain deterministic on device, unlike the built-in
/// tone-curve filters. The constants are the exact IEC 61966-2-1 sRGB curves
/// (same as `rawEncode` / `rawDecode` in the reference SpektraCam shader).
private enum LUTKernels {
    /// linear light → sRGB-encoded values in [0, 1].
    static let encode: CIColorKernel? = {
        let source = """
        kernel vec4 lumaToLUTDomain(__sample src) {
            float4 p = unpremultiply(src);
            vec3 c = clamp(p.rgb, 0.0, 1.0);
            vec3 lo = c * 12.92;
            vec3 hi = 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055;
            vec3 e = mix(lo, hi, step(vec3(0.0031308), c));
            return premultiply(vec4(e, p.a));
        }
        """
        return CIColorKernel(source: source)
    }()

    /// sRGB-encoded cube output → linear light, mixed with the untouched base
    /// frame by `level` (0 = base, 1 = full grade).
    static let decodeMix: CIColorKernel? = {
        let source = """
        kernel vec4 lumaFromLUTDomain(__sample graded, __sample base, float level) {
            float4 g = unpremultiply(graded);
            float4 b = unpremultiply(base);
            vec3 c = clamp(g.rgb, 0.0, 1.0);
            vec3 lo = c / 12.92;
            vec3 hi = pow(max(c + 0.055, vec3(0.0)) / 1.055, vec3(2.4));
            vec3 lin = mix(lo, hi, step(vec3(0.04045), c));
            float t = clamp(level, 0.0, 1.0);
            return premultiply(vec4(mix(b.rgb, lin, t), b.a));
        }
        """
        return CIColorKernel(source: source)
    }()
}
