import Foundation

/// Centred crop ratios offered in the editor. The crop is always centred on the
/// (rotated) frame so no interactive crop handles are needed.
enum AspectRatio: String, Codable, CaseIterable, Identifiable, Hashable {
    case original
    case square
    case portrait45
    case portrait34
    case landscape32
    case wide169

    var id: String { rawValue }

    /// width / height, or nil for "keep the original framing".
    var ratio: Double? {
        switch self {
        case .original: return nil
        case .square: return 1.0
        case .portrait45: return 4.0 / 5.0
        case .portrait34: return 3.0 / 4.0
        case .landscape32: return 3.0 / 2.0
        case .wide169: return 16.0 / 9.0
        }
    }

    var label: String {
        switch self {
        case .original: return L("原始", "Original")
        case .square: return "1:1"
        case .portrait45: return "4:5"
        case .portrait34: return "3:4"
        case .landscape32: return "3:2"
        case .wide169: return "16:9"
        }
    }
}

/// The complete non-destructive look recipe: LUT slots, light and colour
/// adjustments, film texture effects and geometry. Codable so presets and the
/// camera's persisted state share one representation.
struct LookSettings: Codable, Hashable {
    // Film
    var primaryLookID: String?
    var primaryIntensity: Double
    var secondaryLookID: String?
    var secondaryIntensity: Double

    // Light
    var exposure: Double          // EV, -2...2
    var contrast: Double          // -1...1
    var highlights: Double        // 0...1  (highlight recovery)
    var shadows: Double           // 0...1  (shadow lift)
    var fade: Double              // 0...1  (lifted blacks)
    var warmth: Double            // -1...1 (positive = warmer)
    var tint: Double              // -1...1 (positive = greener)

    // Colour
    var saturation: Double        // -1...1
    var vibrance: Double          // -1...1
    var monochrome: Bool
    var sharpen: Double           // 0...1

    // Film texture
    var grain: Double             // 0...1
    var grainSize: Double         // 0...1
    var halation: Double          // 0...1
    var halationThreshold: Double // 0.3...0.95
    var halationRadius: Double    // 0...1
    var vignette: Double          // 0...1

    // Geometry
    var rotationQuarterTurns: Int
    var flipHorizontal: Bool
    var aspectRatio: AspectRatio

    // MARK: - Ranges (shared by sliders)

    static let exposureRange: ClosedRange<Double> = -2...2
    static let contrastRange: ClosedRange<Double> = -1...1
    static let unitRange: ClosedRange<Double> = 0...1
    static let signedUnitRange: ClosedRange<Double> = -1...1
    static let thresholdRange: ClosedRange<Double> = 0.3...0.95
    static let intensityRange: ClosedRange<Double> = 0...1

    // MARK: - Init

    init(
        primaryLookID: String? = nil,
        primaryIntensity: Double = 1.0,
        secondaryLookID: String? = nil,
        secondaryIntensity: Double = 0.55,
        exposure: Double = 0,
        contrast: Double = 0,
        highlights: Double = 0,
        shadows: Double = 0,
        fade: Double = 0,
        warmth: Double = 0,
        tint: Double = 0,
        saturation: Double = 0,
        vibrance: Double = 0,
        monochrome: Bool = false,
        sharpen: Double = 0,
        grain: Double = 0,
        grainSize: Double = 0.35,
        halation: Double = 0,
        halationThreshold: Double = 0.72,
        halationRadius: Double = 0.45,
        vignette: Double = 0,
        rotationQuarterTurns: Int = 0,
        flipHorizontal: Bool = false,
        aspectRatio: AspectRatio = .original
    ) {
        self.primaryLookID = primaryLookID
        self.primaryIntensity = primaryIntensity
        self.secondaryLookID = secondaryLookID
        self.secondaryIntensity = secondaryIntensity
        self.exposure = exposure
        self.contrast = contrast
        self.highlights = highlights
        self.shadows = shadows
        self.fade = fade
        self.warmth = warmth
        self.tint = tint
        self.saturation = saturation
        self.vibrance = vibrance
        self.monochrome = monochrome
        self.sharpen = sharpen
        self.grain = grain
        self.grainSize = grainSize
        self.halation = halation
        self.halationThreshold = halationThreshold
        self.halationRadius = halationRadius
        self.vignette = vignette
        self.rotationQuarterTurns = rotationQuarterTurns
        self.flipHorizontal = flipHorizontal
        self.aspectRatio = aspectRatio
    }

    /// Tolerant decoding: unknown or missing keys fall back to neutral values so
    /// presets written by older or newer builds still import cleanly.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let neutral = LookSettings()
        primaryLookID = try c.decodeIfPresent(String.self, forKey: .primaryLookID)
        primaryIntensity = try c.decodeIfPresent(Double.self, forKey: .primaryIntensity) ?? neutral.primaryIntensity
        secondaryLookID = try c.decodeIfPresent(String.self, forKey: .secondaryLookID)
        secondaryIntensity = try c.decodeIfPresent(Double.self, forKey: .secondaryIntensity) ?? neutral.secondaryIntensity
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? neutral.exposure
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? neutral.contrast
        highlights = try c.decodeIfPresent(Double.self, forKey: .highlights) ?? neutral.highlights
        shadows = try c.decodeIfPresent(Double.self, forKey: .shadows) ?? neutral.shadows
        fade = try c.decodeIfPresent(Double.self, forKey: .fade) ?? neutral.fade
        warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? neutral.warmth
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? neutral.tint
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? neutral.saturation
        vibrance = try c.decodeIfPresent(Double.self, forKey: .vibrance) ?? neutral.vibrance
        monochrome = try c.decodeIfPresent(Bool.self, forKey: .monochrome) ?? neutral.monochrome
        sharpen = try c.decodeIfPresent(Double.self, forKey: .sharpen) ?? neutral.sharpen
        grain = try c.decodeIfPresent(Double.self, forKey: .grain) ?? neutral.grain
        grainSize = try c.decodeIfPresent(Double.self, forKey: .grainSize) ?? neutral.grainSize
        halation = try c.decodeIfPresent(Double.self, forKey: .halation) ?? neutral.halation
        halationThreshold = try c.decodeIfPresent(Double.self, forKey: .halationThreshold) ?? neutral.halationThreshold
        halationRadius = try c.decodeIfPresent(Double.self, forKey: .halationRadius) ?? neutral.halationRadius
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? neutral.vignette
        rotationQuarterTurns = try c.decodeIfPresent(Int.self, forKey: .rotationQuarterTurns) ?? neutral.rotationQuarterTurns
        flipHorizontal = try c.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? neutral.flipHorizontal
        aspectRatio = try c.decodeIfPresent(AspectRatio.self, forKey: .aspectRatio) ?? neutral.aspectRatio
    }

    // MARK: - Presets

    /// Nothing applied: the "Original" state.
    static let neutral = LookSettings()

    /// Starting point for the viewfinder: Portra 400 at full strength.
    ///
    /// Film texture (grain / halation / vignette) stays OFF by default for
    /// now: it is opt-in in the editor. These three effects were the only
    /// difference between "原片" (neutral) and a look at 0 % strength, and a
    /// look at 0 % still came out dark on device — so drop them from the
    /// default path until the LUT itself is confirmed correct.
    /// Exposure trim applied with any film look in the viewfinder.
    ///
    /// The spektrafilm print LUTs lift mid-grey noticeably (Portra 400 maps
    /// sRGB 128 -> about 193), so at 0 EV the frame reads roughly one stop
    /// hot on device (field test: indoor frames were normal around -0.8 to
    /// -1.0 EV). Every look therefore starts at -0.9 EV; the exposure slider
    /// still lets the user nudge it afterwards.
    static let filmExposureBias: Double = -0.9

    static let cameraDefault = LookSettings(
        primaryLookID: "portra400",
        primaryIntensity: 1.0,
        exposure: LookSettings.filmExposureBias
    )

    // MARK: - Introspection

    var hasLook: Bool { primaryLookID != nil || secondaryLookID != nil }

    var hasTonalEdits: Bool {
        abs(exposure) > 0.001 || abs(contrast) > 0.001 || highlights > 0.001 || shadows > 0.001
            || fade > 0.001 || abs(warmth) > 0.001 || abs(tint) > 0.001
    }

    var hasColorEdits: Bool {
        abs(saturation) > 0.001 || abs(vibrance) > 0.001 || monochrome || sharpen > 0.001
    }

    var hasTextureEdits: Bool {
        grain > 0.001 || halation > 0.001 || vignette > 0.001
    }

    var hasGeometryEdits: Bool {
        rotationQuarterTurns % 4 != 0 || flipHorizontal || aspectRatio != .original
    }

    var isNeutral: Bool {
        !hasLook && !hasTonalEdits && !hasColorEdits && !hasTextureEdits && !hasGeometryEdits
    }

    /// Clears light + colour + texture, keeping the LUT slots.
    mutating func resetAdjustments() {
        let primary = primaryLookID
        let primaryLevel = primaryIntensity
        let secondary = secondaryLookID
        let secondaryLevel = secondaryIntensity
        self = LookSettings(primaryLookID: primary, primaryIntensity: primaryLevel,
                            secondaryLookID: secondary, secondaryIntensity: secondaryLevel)
    }

    mutating func resetGeometry() {
        rotationQuarterTurns = 0
        flipHorizontal = false
        aspectRatio = .original
    }

    /// Clamps every value into its supported range. Applied to anything decoded
    /// from disk (camera state, imported presets) before it reaches the renderer.
    func sanitized() -> LookSettings {
        func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : 0
        }
        var s = self
        s.primaryIntensity = clamp(s.primaryIntensity, Self.intensityRange)
        s.secondaryIntensity = clamp(s.secondaryIntensity, Self.intensityRange)
        s.exposure = clamp(s.exposure, Self.exposureRange)
        s.contrast = clamp(s.contrast, Self.contrastRange)
        s.highlights = clamp(s.highlights, Self.unitRange)
        s.shadows = clamp(s.shadows, Self.unitRange)
        s.fade = clamp(s.fade, Self.unitRange)
        s.warmth = clamp(s.warmth, Self.signedUnitRange)
        s.tint = clamp(s.tint, Self.signedUnitRange)
        s.saturation = clamp(s.saturation, Self.signedUnitRange)
        s.vibrance = clamp(s.vibrance, Self.signedUnitRange)
        s.sharpen = clamp(s.sharpen, Self.unitRange)
        s.grain = clamp(s.grain, Self.unitRange)
        s.grainSize = clamp(s.grainSize, Self.unitRange)
        s.halation = clamp(s.halation, Self.unitRange)
        s.halationThreshold = clamp(s.halationThreshold, Self.thresholdRange)
        s.halationRadius = clamp(s.halationRadius, Self.unitRange)
        s.vignette = clamp(s.vignette, Self.unitRange)
        s.rotationQuarterTurns = ((s.rotationQuarterTurns % 4) + 4) % 4
        return s
    }

    /// Returns a copy with one numeric parameter replaced (used by slider resets).
    func with(_ keyPath: WritableKeyPath<LookSettings, Double>, _ value: Double) -> LookSettings {
        var copy = self
        copy[keyPath: keyPath] = value
        return copy
    }
}
