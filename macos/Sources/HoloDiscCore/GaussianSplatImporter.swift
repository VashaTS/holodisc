import Foundation
import simd

// MARK: - 3D Gaussian Splat (.ply / .splat) Hologram Importer

/// Represents one decoded 3D Gaussian splat primitive (position, scale, orientation, opacity, luminance).
public struct GaussianSplatPoint: Sendable, Equatable {
    public var position: SIMD3<Float>
    public var scale: SIMD3<Float>
    public var rotation: simd_quatf
    public var opacity: Float
    public var luminance: Float
    public var normal: SIMD3<Float>?

    public init(
        position: SIMD3<Float>,
        scale: SIMD3<Float>,
        rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        opacity: Float = 1,
        luminance: Float = 0.8,
        normal: SIMD3<Float>? = nil
    ) {
        self.position = position
        self.scale = scale
        self.rotation = rotation
        self.opacity = opacity
        self.luminance = luminance
        self.normal = normal
    }
}

/// Options controlling how a 3D Gaussian Splat cloud is converted into a printable hologram `TriangleMesh`.
public struct GaussianSplatImportOptions: Sendable, Equatable {
    /// Maximum number of prominent splats converted into oriented quad cards (`2 * maxSplats` triangles).
    public var maxSplats: Int
    /// Minimum post-sigmoid opacity (`0..1`) required to keep a splat (drops foggy background floaters).
    public var minOpacity: Float
    /// Percentile trim (`0..0.15`) applied per axis to reject far-away sky/background outlier splats.
    public var outlierTrimFraction: Float
    /// Visual radius multiplier applied to each splat's major axes.
    public var splatSizeMultiplier: Float

    public init(
        maxSplats: Int = 12_000,
        minOpacity: Float = 0.18,
        outlierTrimFraction: Float = 0.025,
        splatSizeMultiplier: Float = 1.45
    ) {
        self.maxSplats = max(64, maxSplats)
        self.minOpacity = min(0.95, max(0.01, minOpacity))
        self.outlierTrimFraction = min(0.15, max(0.0, outlierTrimFraction))
        self.splatSizeMultiplier = max(0.25, splatSizeMultiplier)
    }
}

/// Pure-Swift importer for 3D Gaussian Splatting files:
/// - Standard 3DGS `.ply` (binary little-endian, binary big-endian, and ASCII — Polycam, Luma,
///   Postshot, Brush, Apple Sharp, Nerfstudio, SuperSplat, gsplat)
/// - Compact `.splat` binary format (antimatter15 32-byte records)
///
/// Converts splats into a luminance-shaded, outlier-trimmed, oriented-card `TriangleMesh`
/// normalized to `[-1, 1]` so it drops directly onto HoloDisc's 3D hologram bench and burns cleanly.
public enum GaussianSplatImporter {
    /// Spherical-harmonic degree-0 constant `Y_0^0 = 1 / (2 * sqrt(pi))`.
    private static let shC0: Float = 0.28209479177387814

    /// Returns true when the file looks like a `.splat` archive or a 3DGS / point-cloud `.ply`
    /// (with Gaussian attributes or zero polygon faces).
    public static func isGaussianSplatFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "splat" { return true }
        guard ext == "ply", let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let headerData = (try? handle.read(upToCount: 8192)) ?? Data()
        guard let header = parsePLYHeader(from: headerData) else { return false }
        if header.hasGaussianProperties { return true }
        return header.faceCount == 0 && header.vertexCount > 0
    }

    /// Maximum Gaussian splat file size (512 MB) and vertex count (20M) to guard against OOM/integer overflow.
    private static let maxFileBytes = 512 * 1024 * 1024
    private static let maxVertexCount = 20_000_000

    public static func load(_ url: URL, options: GaussianSplatImportOptions = GaussianSplatImportOptions()) throws -> TriangleMesh {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int, size > maxFileBytes {
            throw ModelImportError.parse("Splat file exceeds the 512 MB import limit.")
        }
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        let splats: [GaussianSplatPoint]
        if ext == "splat" {
            splats = try parseSplatBinary(data, minOpacity: options.minOpacity)
        } else {
            splats = try parsePLY(data, minOpacity: options.minOpacity)
        }
        guard !splats.isEmpty else {
            throw ModelImportError.noGeometry(url.lastPathComponent)
        }
        return try buildHologramMesh(from: splats, options: options, sourceName: url.lastPathComponent)
    }

    // MARK: - Compact `.splat` Parser (32 bytes per record)

    /// Parses standard antimatter15 `.splat` binary data:
    /// `[Float32 x,y,z][Float32 sx,sy,sz][UInt8 r,g,b,a][UInt8 qw,qx,qy,qz]`.
    public static func parseSplatBinary(_ data: Data, minOpacity: Float = 0.18) throws -> [GaussianSplatPoint] {
        let stride = 32
        guard data.count >= stride else {
            throw ModelImportError.parse("Splat file is too small (\(data.count) bytes).")
        }
        let count = data.count / stride
        var out: [GaussianSplatPoint] = []
        out.reserveCapacity(min(count, 65_536))

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for i in 0..<count {
                let ptr = base.advanced(by: i * stride)
                let a = ptr.load(fromByteOffset: 27, as: UInt8.self)
                let opacity = Float(a) / 255.0
                if opacity < minOpacity { continue }

                let x = Float(bitPattern: ptr.loadUnaligned(fromByteOffset: 0, as: UInt32.self).littleEndian)
                let y = Float(bitPattern: ptr.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian)
                let z = Float(bitPattern: ptr.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian)
                guard x.isFinite && y.isFinite && z.isFinite else { continue }

                let sx = abs(Float(bitPattern: ptr.loadUnaligned(fromByteOffset: 12, as: UInt32.self).littleEndian))
                let sy = abs(Float(bitPattern: ptr.loadUnaligned(fromByteOffset: 16, as: UInt32.self).littleEndian))
                let sz = abs(Float(bitPattern: ptr.loadUnaligned(fromByteOffset: 20, as: UInt32.self).littleEndian))
                let scale = SIMD3<Float>(
                    sx.isFinite ? sx : 0.01,
                    sy.isFinite ? sy : 0.01,
                    sz.isFinite ? sz : 0.01
                )

                let r = Float(ptr.load(fromByteOffset: 24, as: UInt8.self)) / 255.0
                let g = Float(ptr.load(fromByteOffset: 25, as: UInt8.self)) / 255.0
                let b = Float(ptr.load(fromByteOffset: 26, as: UInt8.self)) / 255.0
                let lum = min(1, max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b))

                let rw = (Float(ptr.load(fromByteOffset: 28, as: UInt8.self)) - 128.0) / 128.0
                let rx = (Float(ptr.load(fromByteOffset: 29, as: UInt8.self)) - 128.0) / 128.0
                let ry = (Float(ptr.load(fromByteOffset: 30, as: UInt8.self)) - 128.0) / 128.0
                let rz = (Float(ptr.load(fromByteOffset: 31, as: UInt8.self)) - 128.0) / 128.0
                let qLen = (rw * rw + rx * rx + ry * ry + rz * rz).squareRoot()
                let quat = qLen > 1e-5
                    ? simd_quatf(ix: rx / qLen, iy: ry / qLen, iz: rz / qLen, r: rw / qLen)
                    : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

                out.append(GaussianSplatPoint(
                    position: SIMD3(x, y, z),
                    scale: scale,
                    rotation: quat,
                    opacity: opacity,
                    luminance: lum
                ))
            }
        }
        return out
    }

    // MARK: - 3DGS `.ply` Parser (Binary LE/BE + ASCII)

    private enum PLYFormat {
        case ascii, binaryLittleEndian, binaryBigEndian
    }

    private enum PLYType {
        case int8, uint8, int16, uint16, int32, uint32, float32, float64

        init?(_ token: String) {
            switch token.lowercased() {
            case "char", "int8": self = .int8
            case "uchar", "uint8": self = .uint8
            case "short", "int16": self = .int16
            case "ushort", "uint16": self = .uint16
            case "int", "int32": self = .int32
            case "uint", "uint32": self = .uint32
            case "float", "float32": self = .float32
            case "double", "float64": self = .float64
            default: return nil
            }
        }

        var byteSize: Int {
            switch self {
            case .int8, .uint8: 1
            case .int16, .uint16: 2
            case .int32, .uint32, .float32: 4
            case .float64: 8
            }
        }

        func readFloat(from base: UnsafeRawPointer, offset: Int, littleEndian: Bool) -> Float {
            switch self {
            case .int8: return Float(base.load(fromByteOffset: offset, as: Int8.self))
            case .uint8: return Float(base.load(fromByteOffset: offset, as: UInt8.self))
            case .int16:
                let v = base.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                return Float(littleEndian ? v.littleEndian : v.bigEndian)
            case .uint16:
                let v = base.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
                return Float(littleEndian ? v.littleEndian : v.bigEndian)
            case .int32:
                let v = base.loadUnaligned(fromByteOffset: offset, as: Int32.self)
                return Float(littleEndian ? v.littleEndian : v.bigEndian)
            case .uint32:
                let v = base.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                return Float(littleEndian ? v.littleEndian : v.bigEndian)
            case .float32:
                let bits = base.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                return Float(bitPattern: littleEndian ? bits.littleEndian : bits.bigEndian)
            case .float64:
                let bits = base.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                return Float(Double(bitPattern: littleEndian ? bits.littleEndian : bits.bigEndian))
            }
        }
    }

    private struct PLYProperty {
        let name: String
        let type: PLYType
        let byteOffset: Int
    }

    private struct PLYHeader {
        let format: PLYFormat
        let vertexCount: Int
        let faceCount: Int
        let vertexStride: Int
        let properties: [String: PLYProperty]
        let orderedProperties: [PLYProperty]
        let bodyOffset: Int

        var hasGaussianProperties: Bool {
            properties["f_dc_0"] != nil || properties["opacity"] != nil || properties["scale_0"] != nil || properties["rot_0"] != nil
        }
    }

    private static func parsePLYHeader(from data: Data) -> PLYHeader? {
        let marker = Data("end_header".utf8)
        guard let markerRange = data.range(of: marker) else { return nil }
        var bodyStart = markerRange.upperBound
        while bodyStart < data.count && (data[bodyStart] == 0x0D || data[bodyStart] == 0x0A) {
            bodyStart += 1
            if data[bodyStart - 1] == 0x0A { break }
        }
        guard let headerText = String(data: data[..<markerRange.lowerBound], encoding: .ascii)
            ?? String(data: data[..<markerRange.lowerBound], encoding: .utf8) else { return nil }

        let lines = headerText.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first?.lowercased() == "ply" else { return nil }

        var format: PLYFormat?
        var vertexCount = 0
        var faceCount = 0
        var currentElement = ""
        var props: [String: PLYProperty] = [:]
        var ordered: [PLYProperty] = []
        var offset = 0

        for line in lines.dropFirst() {
            if line.isEmpty || line.hasPrefix("comment") { continue }
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard !parts.isEmpty else { continue }
            switch parts[0].lowercased() {
            case "format":
                guard parts.count >= 2 else { continue }
                switch parts[1].lowercased() {
                case "ascii": format = .ascii
                case "binary_little_endian": format = .binaryLittleEndian
                case "binary_big_endian": format = .binaryBigEndian
                default: return nil
                }
            case "element":
                guard parts.count >= 3, let n = Int(parts[2]) else { continue }
                currentElement = parts[1].lowercased()
                if currentElement == "vertex" { vertexCount = n }
                if currentElement == "face" { faceCount = n }
            case "property":
                guard currentElement == "vertex", parts.count >= 3, parts[1].lowercased() != "list",
                      let t = PLYType(parts[1]) else { continue }
                let prop = PLYProperty(name: parts[2], type: t, byteOffset: offset)
                props[parts[2]] = prop
                ordered.append(prop)
                offset += t.byteSize
            default:
                break
            }
        }
        guard let resolvedFormat = format, vertexCount > 0, props["x"] != nil, props["y"] != nil, props["z"] != nil else {
            return nil
        }
        return PLYHeader(
            format: resolvedFormat,
            vertexCount: vertexCount,
            faceCount: faceCount,
            vertexStride: offset,
            properties: props,
            orderedProperties: ordered,
            bodyOffset: bodyStart
        )
    }

    public static func parsePLY(_ data: Data, minOpacity: Float = 0.18) throws -> [GaussianSplatPoint] {
        guard let header = parsePLYHeader(from: data) else {
            throw ModelImportError.parse("Unreadable PLY header.")
        }

        let px = header.properties["x"]!, py = header.properties["y"]!, pz = header.properties["z"]!
        let pnx = header.properties["nx"], pny = header.properties["ny"], pnz = header.properties["nz"]
        let pOp = header.properties["opacity"]
        let pS0 = header.properties["scale_0"], pS1 = header.properties["scale_1"], pS2 = header.properties["scale_2"]
        let pR0 = header.properties["rot_0"], pR1 = header.properties["rot_1"], pR2 = header.properties["rot_2"], pR3 = header.properties["rot_3"]
        let pDC0 = header.properties["f_dc_0"], pDC1 = header.properties["f_dc_1"], pDC2 = header.properties["f_dc_2"]
        let pRed = header.properties["red"], pGreen = header.properties["green"], pBlue = header.properties["blue"]

        var out: [GaussianSplatPoint] = []
        out.reserveCapacity(min(header.vertexCount, 65_536))

        func sigmoid(_ x: Float) -> Float {
            1.0 / (1.0 + exp(-min(20, max(-20, x))))
        }

        func buildPoint(read: (PLYProperty) -> Float) -> GaussianSplatPoint? {
            let opacity: Float = if let pOp { sigmoid(read(pOp)) } else { 1.0 }
            if opacity < minOpacity { return nil }

            let x = read(px), y = read(py), z = read(pz)
            guard x.isFinite && y.isFinite && z.isFinite else { return nil }

            let scale: SIMD3<Float>
            if let pS0, let pS1, let pS2 {
                scale = SIMD3(
                    exp(min(4, max(-12, read(pS0)))),
                    exp(min(4, max(-12, read(pS1)))),
                    exp(min(4, max(-12, read(pS2))))
                )
            } else {
                scale = SIMD3(0.015, 0.015, 0.015)
            }

            let quat: simd_quatf
            if let pR0, let pR1, let pR2, let pR3 {
                let w = read(pR0), ix = read(pR1), iy = read(pR2), iz = read(pR3)
                let len = (w * w + ix * ix + iy * iy + iz * iz).squareRoot()
                quat = len > 1e-5
                    ? simd_quatf(ix: ix / len, iy: iy / len, iz: iz / len, r: w / len)
                    : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            } else {
                quat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            }

            let lum: Float
            if let pDC0, let pDC1, let pDC2 {
                let r = min(1, max(0, 0.5 + shC0 * read(pDC0)))
                let g = min(1, max(0, 0.5 + shC0 * read(pDC1)))
                let b = min(1, max(0, 0.5 + shC0 * read(pDC2)))
                lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            } else if let pRed, let pGreen, let pBlue {
                let r = read(pRed) / (pRed.type == .uint8 ? 255.0 : 1.0)
                let g = read(pGreen) / (pGreen.type == .uint8 ? 255.0 : 1.0)
                let b = read(pBlue) / (pBlue.type == .uint8 ? 255.0 : 1.0)
                lum = min(1, max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b))
            } else {
                lum = 0.82
            }

            var normal: SIMD3<Float>?
            if let pnx, let pny, let pnz {
                let nv = SIMD3(read(pnx), read(pny), read(pnz))
                let l = simd_length(nv)
                if l > 1e-4 { normal = nv / l }
            }

            return GaussianSplatPoint(
                position: SIMD3(x, y, z),
                scale: scale,
                rotation: quat,
                opacity: opacity,
                luminance: lum,
                normal: normal
            )
        }

        switch header.format {
        case .binaryLittleEndian, .binaryBigEndian:
            let le = header.format == .binaryLittleEndian
            let stride = header.vertexStride
            guard header.vertexCount >= 0, header.vertexCount <= maxVertexCount, stride > 0 else {
                throw ModelImportError.parse("PLY vertex count (\(header.vertexCount)) exceeds supported limit.")
            }
            let (bodyBytes, mulOverflow) = header.vertexCount.multipliedReportingOverflow(by: stride)
            let (needed, addOverflow) = header.bodyOffset.addingReportingOverflow(bodyBytes)
            guard !mulOverflow, !addOverflow, data.count >= needed else {
                throw ModelImportError.parse("Truncated or invalid binary PLY size.")
            }
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.advanced(by: header.bodyOffset) else { return }
                for i in 0..<header.vertexCount {
                    let row = base.advanced(by: i * stride)
                    if let pt = buildPoint(read: { prop in
                        prop.type.readFloat(from: row, offset: prop.byteOffset, littleEndian: le)
                    }) {
                        out.append(pt)
                    }
                }
            }

        case .ascii:
            guard let bodyText = String(data: data[header.bodyOffset...], encoding: .utf8)
                ?? String(data: data[header.bodyOffset...], encoding: .ascii) else {
                throw ModelImportError.parse("Unreadable ASCII PLY body.")
            }
            var indexMap: [String: Int] = [:]
            for (idx, p) in header.orderedProperties.enumerated() { indexMap[p.name] = idx }
            var readCount = 0
            for rawLine in bodyText.split(whereSeparator: \.isNewline) {
                if readCount >= header.vertexCount { break }
                let cols = rawLine.split(whereSeparator: \.isWhitespace)
                guard cols.count >= header.orderedProperties.count else { continue }
                readCount += 1
                if let pt = buildPoint(read: { prop in
                    guard let idx = indexMap[prop.name], idx < cols.count else { return 0 }
                    return Float(cols[idx]) ?? 0
                }) {
                    out.append(pt)
                }
            }
        }
        return out
    }

    // MARK: - Splat Cloud → Printable Hologram Mesh

    public static func buildHologramMesh(
        from rawSplats: [GaussianSplatPoint],
        options: GaussianSplatImportOptions = GaussianSplatImportOptions(),
        sourceName: String = "Gaussian Splat"
    ) throws -> TriangleMesh {
        guard !rawSplats.isEmpty else { throw ModelImportError.noGeometry(sourceName) }

        // 1. Robust percentile bounding box rejects far sky/floater splats that would crush the subject.
        let xs = rawSplats.map(\.position.x).sorted()
        let ys = rawSplats.map(\.position.y).sorted()
        let zs = rawSplats.map(\.position.z).sorted()
        let loIdx = Int(Float(rawSplats.count - 1) * options.outlierTrimFraction)
        let hiIdx = max(loIdx, Int(Float(rawSplats.count - 1) * (1.0 - options.outlierTrimFraction)))

        let minB = SIMD3<Float>(xs[loIdx], ys[loIdx], zs[loIdx])
        let maxB = SIMD3<Float>(xs[hiIdx], ys[hiIdx], zs[hiIdx])
        let center = (minB + maxB) * 0.5
        let extent = maxB - minB
        let maxExtent = max(1e-4, max(extent.x, max(extent.y, extent.z)))
        let pad = maxExtent * 0.08
        let clipMin = minB - SIMD3(repeating: pad)
        let clipMax = maxB + SIMD3(repeating: pad)

        let inliers = rawSplats.filter { s in
            let p = s.position
            return p.x >= clipMin.x && p.x <= clipMax.x
                && p.y >= clipMin.y && p.y <= clipMax.y
                && p.z >= clipMin.z && p.z <= clipMax.z
        }
        let working = inliers.isEmpty ? rawSplats : inliers

        // 2. Importance-rank splats by optical visibility (opacity × size × luminance) and cap count cleanly.
        let maxRadiusClamp = maxExtent * 0.045
        let minRadiusClamp = maxExtent * 0.0045
        let selected: [GaussianSplatPoint]
        if working.count > options.maxSplats {
            let scored = working.enumerated().map { idx, s -> (Int, Float) in
                let r = min(maxRadiusClamp, max(minRadiusClamp, max(s.scale.x, max(s.scale.y, s.scale.z))))
                let score = s.opacity * r * (0.35 + 0.65 * s.luminance)
                return (idx, score)
            }
            let top = scored.sorted { $0.1 > $1.1 }.prefix(options.maxSplats)
            selected = top.map { working[$0.0] }
        } else {
            selected = working
        }

        // 3. Emit oriented diamond/quad splat cards with luminance-modulated surface normals
        //    so bright highlights shine on the hologram and dark features stay crisp!
        let light = simd_normalize(SIMD3<Float>(-0.338, 0.635, 0.695))
        let antiLight = simd_normalize(SIMD3<Float>(0.338, -0.635, 0.55))

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(selected.count * 4)
        normals.reserveCapacity(selected.count * 4)
        indices.reserveCapacity(selected.count * 6)

        for s in selected {
            let rot = simd_float3x3(s.rotation)
            let axes: [(SIMD3<Float>, Float)] = [
                (rot.columns.0, s.scale.x),
                (rot.columns.1, s.scale.y),
                (rot.columns.2, s.scale.z),
            ].sorted { $0.1 > $1.1 }

            let uAxis = simd_length_squared(axes[0].0) > 1e-6 ? simd_normalize(axes[0].0) : SIMD3<Float>(1, 0, 0)
            let vAxis = simd_length_squared(axes[1].0) > 1e-6 ? simd_normalize(axes[1].0) : SIMD3<Float>(0, 1, 0)
            let rU = min(maxRadiusClamp, max(minRadiusClamp, axes[0].1 * options.splatSizeMultiplier))
            let rV = min(maxRadiusClamp, max(minRadiusClamp, axes[1].1 * options.splatSizeMultiplier))

            var geomN: SIMD3<Float>
            if let explicit = s.normal {
                geomN = explicit
            } else {
                let crossN = simd_cross(uAxis, vAxis)
                let len = simd_length(crossN)
                geomN = len > 1e-5 ? (crossN / len) : SIMD3<Float>(0, 0, 1)
                let outward = s.position - center
                if simd_dot(geomN, outward) < 0 { geomN = -geomN }
            }
            if geomN.z < 0 { geomN = -geomN }

            // Blend geometric normal with luminance shading target so splat albedo survives in diffractive hologram!
            let lum = min(1.0, max(0.0, s.luminance))
            let shadeTarget = simd_normalize(antiLight * (1.0 - lum) + light * lum)
            let finalN = simd_normalize(geomN * 0.35 + shadeTarget * 0.65)

            let du = uAxis * rU
            let dv = vAxis * rV
            let p0 = s.position - du
            let p1 = s.position + dv
            let p2 = s.position + du
            let p3 = s.position - dv

            let base = UInt32(positions.count)
            positions.append(p0); positions.append(p1); positions.append(p2); positions.append(p3)
            normals.append(finalN); normals.append(finalN); normals.append(finalN); normals.append(finalN)
            indices.append(base); indices.append(base + 1); indices.append(base + 2)
            indices.append(base); indices.append(base + 2); indices.append(base + 3)
        }

        let mesh = TriangleMesh(positions: positions, normals: normals, indices: indices)
        guard !mesh.isEmpty else { throw ModelImportError.noGeometry(sourceName) }
        return mesh.normalized()
    }
}
