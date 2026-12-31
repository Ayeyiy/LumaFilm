import Foundation
import simd

/// A parsed Adobe `.cube` 3D LUT, resampled onto the unit cube `[0, 1]^3` so it
/// can be handed to Core Image's `CIColorCube` without any extra
/// domain remapping in the render pipeline.
///
/// Supported headers: `TITLE`, `LUT_3D_SIZE` (2...65), `DOMAIN_MIN`,
/// `DOMAIN_MAX`, `LUT_3D_INPUT_RANGE`. `#` starts a comment. Table rows are
/// `R G B` with red varying fastest, exactly as Core Image expects.
struct CubeLUT: Sendable, Equatable {
    static let sizeRange = 2...65
    static let maxFileBytes = 16 * 1024 * 1024

    let size: Int
    let title: String?
    let domainMin: SIMD3<Float>
    let domainMax: SIMD3<Float>
    /// Normalised RGB table (unit cube, red fastest): index = ((b * size + g) * size + r) * 3
    let rgb: [Float]
    /// Interleaved RGBA float32 data for `CIColorCube` (alpha = 1).
    let rgbaData: Data
    /// Per-instance identity used to key adapted (re-baked) table caches.
    let id: String

    enum ParseError: LocalizedError, Equatable {
        case empty
        case tooLarge
        case encoding
        case missingSize
        case unsupported1D
        case unsupportedHeader(String)
        case invalidSize(Int)
        case invalidRow(Int)
        case badDomain
        case incomplete(expected: Int, found: Int)

        var errorDescription: String? {
            switch self {
            case .empty:
                return L("LUT 文件是空的。", "The LUT file is empty.")
            case .tooLarge:
                return L("LUT 文件超过 16 MB 上限。", "The LUT file is larger than the 16 MB limit.")
            case .encoding:
                return L("无法识别文件编码，请使用 UTF-8 文本的 .cube 文件。",
                         "Unrecognised text encoding. Use a UTF-8 .cube file.")
            case .missingSize:
                return L("缺少 LUT_3D_SIZE 声明，这不是一个 3D .cube 文件。",
                         "Missing LUT_3D_SIZE — this is not a 3D .cube file.")
            case .unsupported1D:
                return L("不支持 1D LUT 或带 1D 预整形的 LUT，请导入纯 3D .cube。",
                         "1D LUTs and 1D shapers are not supported. Import a plain 3D .cube.")
            case .unsupportedHeader(let key):
                return L("不支持的头部字段：\(key)", "Unsupported header: \(key)")
            case .invalidSize(let size):
                return L("LUT 尺寸 \(size) 超出支持范围（2–65）。",
                         "LUT size \(size) is outside the supported range (2–65).")
            case .invalidRow(let line):
                return L("第 \(line) 行的数据格式不正确。", "Malformed data on line \(line).")
            case .badDomain:
                return L("DOMAIN_MIN 必须小于 DOMAIN_MAX。", "DOMAIN_MIN must be below DOMAIN_MAX.")
            case .incomplete(let expected, let found):
                return L("LUT 数据不完整：需要 \(expected) 行，实际 \(found) 行。",
                         "Incomplete LUT table: expected \(expected) rows, found \(found).")
            }
        }
    }

    // MARK: - Init

    init(data: Data, filename: String = "") throws {
        guard !data.isEmpty else { throw ParseError.empty }
        guard data.count <= Self.maxFileBytes else { throw ParseError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ParseError.encoding
        }

        var size: Int?
        var title: String?
        var low = SIMD3<Float>(0, 0, 0)
        var high = SIMD3<Float>(1, 1, 1)
        var rows: [Float] = []

        let fallbackTitle = (filename as NSString).deletingPathExtension

        var body = text
        if body.hasPrefix("\u{FEFF}") { body.removeFirst() }

        for rawLine in body.split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#") { continue }

            let upper = line.uppercased()
            if upper.hasPrefix("TITLE") {
                if let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last {
                    title = String(line[line.index(after: first)..<last])
                }
                continue
            }
            // Strip trailing comments on data/header lines.
            if let hash = line.firstIndex(of: "#") {
                line = String(line[..<hash]).trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
            }
            let tokens = line.split(whereSeparator: \.isWhitespace)
            guard let head = tokens.first else { continue }

            switch head.uppercased() {
            case "LUT_3D_SIZE":
                guard tokens.count >= 2, let value = Int(tokens[1]) else { throw ParseError.missingSize }
                guard Self.sizeRange.contains(value) else { throw ParseError.invalidSize(value) }
                guard rows.isEmpty else { throw ParseError.invalidRow(0) }
                size = value
                rows.reserveCapacity(value * value * value * 3)
            case "LUT_1D_SIZE", "LUT_1D_INPUT_RANGE":
                throw ParseError.unsupported1D
            case "DOMAIN_MIN":
                low = try Self.vector(tokens, line: 0)
            case "DOMAIN_MAX":
                high = try Self.vector(tokens, line: 0)
            case "LUT_3D_INPUT_RANGE":
                guard tokens.count >= 3, let a = Float(tokens[1]), let b = Float(tokens[2]), a.isFinite, b.isFinite else {
                    throw ParseError.badDomain
                }
                low = SIMD3<Float>(repeating: a)
                high = SIMD3<Float>(repeating: b)
            default:
                if head.uppercased().hasPrefix("LUT_") {
                    throw ParseError.unsupportedHeader(String(head))
                }
                guard let count = size else { throw ParseError.missingSize }
                guard rows.count < count * count * count * 3 else {
                    throw ParseError.incomplete(expected: count * count * count, found: rows.count / 3 + 1)
                }
                // Data rows are exactly three columns (R G B), red varying
                // fastest — NOT the keyword-prefixed four-token form used by
                // DOMAIN_MIN / DOMAIN_MAX. Calling `vector(_:line:)` here
                // demanded `tokens.count >= 4` and read tokens[1...3], so
                // every single `.cube` threw `invalidRow` on its first data
                // row and `LUTLibrary.cube(for:)` always returned nil — the
                // film LUTs were never applied on device (all releases up to
                // v1.0.17, surfaced as "cube=未解析" in the self-test).
                let lineNumber = rows.count / 3 + 1
                guard tokens.count >= 3,
                      let red = Float(tokens[0]), let green = Float(tokens[1]), let blue = Float(tokens[2]),
                      red.isFinite, green.isFinite, blue.isFinite else {
                    throw ParseError.invalidRow(lineNumber)
                }
                rows.append(red)
                rows.append(green)
                rows.append(blue)
            }
        }

        guard let size else { throw ParseError.missingSize }
        guard low.x < high.x, low.y < high.y, low.z < high.z else { throw ParseError.badDomain }
        let expectedRows = size * size * size
        let foundRows = rows.count / 3
        guard foundRows == expectedRows else {
            throw ParseError.incomplete(expected: expectedRows, found: foundRows)
        }

        let isUnitDomain = abs(low.x) < 1e-6 && abs(low.y) < 1e-6 && abs(low.z) < 1e-6
            && abs(high.x - 1) < 1e-6 && abs(high.y - 1) < 1e-6 && abs(high.z - 1) < 1e-6

        // Resample onto the unit cube. For the common 0..1 domain this is a copy;
        // for custom DOMAIN_MIN/MAX every grid point is remapped through the
        // declared domain first, so Core Image always receives a [0,1]^3 cube.
        let table: [Float]
        if isUnitDomain {
            table = rows
        } else {
            let span = high - low
            var resampled = [Float](repeating: 0, count: rows.count)
            let denom = Float(size - 1)
            for b in 0..<size {
                let nb = Float(b) / denom
                let db = low.z + nb * span.z
                for g in 0..<size {
                    let ng = Float(g) / denom
                    let dg = low.y + ng * span.y
                    for r in 0..<size {
                        let nr = Float(r) / denom
                        let dr = low.x + nr * span.x
                        // `sampleTable` takes unit-cube coordinates, not domain
                        // values: convert the domain value back to its unit position.
                        let value = Self.sampleTable(
                            rows, n: size,
                            r: (dr - low.x) / span.x,
                            g: (dg - low.y) / span.y,
                            b: (db - low.z) / span.z
                        )
                        let dst = ((b * size + g) * size + r) * 3
                        resampled[dst] = value.x
                        resampled[dst + 1] = value.y
                        resampled[dst + 2] = value.z
                    }
                }
            }
            table = resampled
        }

        var rgba = [Float](repeating: 1, count: expectedRows * 4)
        for i in 0..<expectedRows {
            rgba[i * 4] = min(max(table[i * 3], 0), 1)
            rgba[i * 4 + 1] = min(max(table[i * 3 + 1], 0), 1)
            rgba[i * 4 + 2] = min(max(table[i * 3 + 2], 0), 1)
            rgba[i * 4 + 3] = 1
        }
        let packed: Data = rgba.withUnsafeBufferPointer { buffer -> Data in
            Data(buffer: buffer)
        }

        self.size = size
        self.title = (title?.isEmpty == false) ? title : (fallbackTitle.isEmpty ? nil : fallbackTitle)
        self.domainMin = low
        self.domainMax = high
        self.rgb = table
        self.rgbaData = packed
        self.id = UUID().uuidString
    }

    /// Builds a cube directly from a normalised RGB table on the unit domain
    /// (red varying fastest). Used for synthesised / test tables.
    init(size: Int, title: String?, table: [Float]) {
        let count = size * size * size
        let rgb: [Float]
        if table.count == count * 3 {
            rgb = table
        } else {
            rgb = [Float](repeating: 0, count: count * 3)
        }
        var rgba = [Float](repeating: 1, count: count * 4)
        for i in 0..<count {
            rgba[i * 4] = min(max(rgb[i * 3], 0), 1)
            rgba[i * 4 + 1] = min(max(rgb[i * 3 + 1], 0), 1)
            rgba[i * 4 + 2] = min(max(rgb[i * 3 + 2], 0), 1)
            rgba[i * 4 + 3] = 1
        }
        let packed: Data = rgba.withUnsafeBufferPointer { buffer -> Data in
            Data(buffer: buffer)
        }
        self.size = size
        self.title = title
        self.domainMin = SIMD3<Float>(0, 0, 0)
        self.domainMax = SIMD3<Float>(1, 1, 1)
        self.rgb = rgb
        self.rgbaData = packed
        self.id = UUID().uuidString
    }

    /// Loads and parses a `.cube` file from disk.
    init(contentsOf url: URL) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values.fileSize, size > Self.maxFileBytes { throw ParseError.tooLarge }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        try self.init(data: data, filename: url.lastPathComponent)
    }

    // MARK: - Sampling

    /// Trilinear lookup on the normalised (unit-cube) table. Used for UI swatches.
    func sample(r: Float, g: Float, b: Float) -> SIMD3<Float> {
        Self.sampleTable(rgb, n: size, r: r, g: g, b: b)
    }

    /// Re-expresses an sRGB-encoded LUT as a linear-light LUT for Core Image's
    /// linear working space. Input grid values are linear; they are encoded to
    /// sRGB before sampling the authored table, and the LUT output is decoded
    /// back to linear so CIColorCube receives/returns working-space values.
    var linearWorkingRGBAData: Data {
        var rgba = [Float](repeating: 1, count: size * size * size * 4)
        let denominator = Float(size - 1)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let linear = SIMD3<Float>(Float(r) / denominator, Float(g) / denominator, Float(b) / denominator)
                    let encoded = SIMD3<Float>(Self.linearToSRGB(linear.x), Self.linearToSRGB(linear.y), Self.linearToSRGB(linear.z))
                    let mapped = sample(r: encoded.x, g: encoded.y, b: encoded.z)
                    let dst = ((b * size + g) * size + r) * 4
                    rgba[dst] = Self.sRGBToLinear(mapped.x)
                    rgba[dst + 1] = Self.sRGBToLinear(mapped.y)
                    rgba[dst + 2] = Self.sRGBToLinear(mapped.z)
                }
            }
        }
        return rgba.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static func linearToSRGB(_ value: Float) -> Float {
        value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    private static func sRGBToLinear(_ value: Float) -> Float {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    /// Trilinear lookup on any RGB table laid out with red varying fastest.
    static func sampleTable(_ table: [Float], n: Int, r: Float, g: Float, b: Float) -> SIMD3<Float> {
        let maxIndex = Float(n - 1)
        let x = min(max(r, 0), 1) * maxIndex
        let y = min(max(g, 0), 1) * maxIndex
        let z = min(max(b, 0), 1) * maxIndex

        let x0 = min(Int(x), n - 1), x1 = min(x0 + 1, n - 1)
        let y0 = min(Int(y), n - 1), y1 = min(y0 + 1, n - 1)
        let z0 = min(Int(z), n - 1), z1 = min(z0 + 1, n - 1)
        let fx = x - Float(x0), fy = y - Float(y0), fz = z - Float(z0)

        func corner(_ xi: Int, _ yi: Int, _ zi: Int) -> SIMD3<Float> {
            let i = ((zi * n + yi) * n + xi) * 3
            return SIMD3<Float>(table[i], table[i + 1], table[i + 2])
        }

        let c000 = corner(x0, y0, z0), c100 = corner(x1, y0, z0)
        let c010 = corner(x0, y1, z0), c110 = corner(x1, y1, z0)
        let c001 = corner(x0, y0, z1), c101 = corner(x1, y0, z1)
        let c011 = corner(x0, y1, z1), c111 = corner(x1, y1, z1)

        let c00 = c000 + (c100 - c000) * fx
        let c10 = c010 + (c110 - c010) * fx
        let c01 = c001 + (c101 - c001) * fx
        let c11 = c011 + (c111 - c011) * fx
        let c0 = c00 + (c10 - c00) * fy
        let c1 = c01 + (c11 - c01) * fy
        return c0 + (c1 - c0) * fz
    }

    /// Reference colours used to build the six-stop swatch shown on look cards.
    static let swatchProbes: [SIMD3<Float>] = [
        SIMD3<Float>(0.07, 0.07, 0.08),
        SIMD3<Float>(0.42, 0.30, 0.24),
        SIMD3<Float>(0.78, 0.60, 0.50),
        SIMD3<Float>(0.24, 0.40, 0.20),
        SIMD3<Float>(0.36, 0.56, 0.82),
        SIMD3<Float>(0.94, 0.92, 0.88),
    ]

    /// Six hex colours sampled through the LUT, mirroring `Tools/lut_io.py`.
    func swatchHexColors() -> [String] {
        Self.swatchProbes.map { probe in
            let v = sample(r: probe.x, g: probe.y, b: probe.z)
            return Self.hexString(v)
        }
    }

    static func hexString(_ value: SIMD3<Float>) -> String {
        let r = Int((min(max(value.x, 0), 1) * 255).rounded())
        let g = Int((min(max(value.y, 0), 1) * 255).rounded())
        let b = Int((min(max(value.z, 0), 1) * 255).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }

    // MARK: - Helpers

    private static func vector<S: StringProtocol>(_ tokens: [S], line: Int) throws -> SIMD3<Float> {
        guard tokens.count >= 4,
              let r = Float(tokens[1]), let g = Float(tokens[2]), let b = Float(tokens[3]),
              r.isFinite, g.isFinite, b.isFinite else {
            throw ParseError.invalidRow(line)
        }
        return SIMD3<Float>(r, g, b)
    }
}
