import Foundation
import simd

// MARK: - Camera math shared by the Metal renderer and on-disc gestures

public extension DiscRenderSettings {
    /// Disc → world: tilt about the screen-vertical (+Y) axis, then spin.
    var discModel: simd_float4x4 {
        simd_float4x4.rotationY(Float(tiltDeg * .pi / 180)) * simd_float4x4.rotationZ(Float(spinDeg * .pi / 180))
    }

    func viewProjection(aspect: Float) -> simd_float4x4 {
        let view = simd_float4x4.lookAt(eye: eye, center: .zero, up: SIMD3(0, 0, 1))
        let proj = simd_float4x4.perspective(fovyRadians: 35 * .pi / 180, aspect: aspect, near: 5, far: 2000)
        return proj * view
    }

    /// Disc-plane point (mm) → normalised view coordinates (0…1, y down).
    func viewPoint(disc p: SIMD2<Double>, height: Double = 0, aspect: Float) -> SIMD2<Double>? {
        let clip = viewProjection(aspect: aspect) * discModel * SIMD4(Float(p.x), Float(p.y), Float(height), 1)
        guard clip.w > 1e-6 else { return nil }
        let ndc = SIMD2(Double(clip.x / clip.w), Double(clip.y / clip.w))
        return SIMD2((ndc.x + 1) / 2, (1 - ndc.y) / 2)
    }

    /// Normalised view coordinates (0…1, y down) → disc-plane point (mm),
    /// intersecting the pick ray with the (tilted, spun) disc plane lifted to
    /// `height` mm (e.g. the 3-D overlay surface).
    func discPoint(view v: SIMD2<Double>, height: Double = 0, aspect: Float) -> SIMD2<Double>? {
        let inv = simd_inverse(viewProjection(aspect: aspect))
        let ndc = SIMD2(Float(v.x * 2 - 1), Float(1 - v.y * 2))
        func unproject(_ z: Float) -> SIMD3<Float> {
            let w = inv * SIMD4(ndc.x, ndc.y, z, 1)
            return SIMD3(w.x, w.y, w.z) / w.w
        }
        let toLocal = simd_inverse(discModel)
        func local(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let q = toLocal * SIMD4(p, 1)
            return SIMD3(q.x, q.y, q.z)
        }
        let a = local(unproject(0)), b = local(unproject(1))
        let d = b - a
        guard abs(d.z) > 1e-7 else { return nil }
        let t = (Float(height) - a.z) / d.z
        guard t > 0 else { return nil }
        let hit = a + d * t
        return SIMD2(Double(hit.x), Double(hit.y))
    }
}

// MARK: - Hit testing

public enum DiscHitTester {
    /// Topmost visible layer under a disc-plane point (mm), honouring symmetry copies.
    public static func layer(at point: SIMD2<Double>, in layers: [DiscLayer]) -> DiscLayer? {
        hit(at: point, in: layers)?.layer
    }

    /// Topmost visible layer and the specific symmetry copy under a point.
    public static func hit(at point: SIMD2<Double>,
                           in layers: [DiscLayer]) -> (layer: DiscLayer, instance: LayerSymmetryInstance)? {
        for layer in layers.reversed() where layer.isVisible {
            if let instance = matchedInstance(of: layer, at: point) { return (layer, instance) }
        }
        return nil
    }

    public static func contains(_ layer: DiscLayer, _ point: SIMD2<Double>) -> Bool {
        matchedInstance(of: layer, at: point) != nil
    }

    /// The symmetry copy of `layer` under `point`, if any.
    public static func matchedInstance(of layer: DiscLayer, at point: SIMD2<Double>) -> LayerSymmetryInstance? {
        let r = simd_length(point)
        let theta = DiscLayer.normalizedAngle(atan2(point.y, point.x) * 180 / .pi)
        for inst in layer.symmetryInstances {
            let angle = inst.angleDeg
            switch layer.content {
            case .curvedText3D(let spec):
                // Symmetric band so top- and bottom-arc text pick the same way.
                let halfR = max(spec.fontSizeMm * 0.75, 3.2)
                let lo = layer.radiusMm - halfR
                let hi = layer.radiusMm + halfR
                guard r >= lo, r <= hi else { continue }
                let span = spec.arcSpanDeg ?? CurvedText3D.autoArcSpanDeg(spec, radiusMm: layer.radiusMm)
                let half = layer.curveAroundDisc ? span / 2 : atan(span * .pi / 360) * 180 / .pi
                if angularDistance(theta, angle) <= half + 4 { return inst }
            case .model3D, .design2D:
                if layer.fillMode == .cover {
                    if r >= BD.innerRadiusMm && r <= BD.outerRadiusMm {
                        return LayerSymmetryInstance(angleDeg: 0, rotationDeg: layer.rotationDeg)
                    }
                    return nil
                }
                let anchor = SIMD2(cos(angle * .pi / 180), sin(angle * .pi / 180)) * layer.radiusMm
                if simd_distance(anchor, point) <= max(3, layer.scale * 1.1) { return inst }
            }
        }
        return nil
    }

    public static func angularDistance(_ a: Double, _ b: Double) -> Double {
        let d = abs(DiscLayer.normalizedAngle(a) - DiscLayer.normalizedAngle(b))
        return min(d, 360 - d)
    }

    public static func polar(_ p: SIMD2<Double>) -> (radiusMm: Double, angleDeg: Double) {
        (simd_length(p), DiscLayer.normalizedAngle(atan2(p.y, p.x) * 180 / .pi))
    }
}

// MARK: - Snap guides

public struct PolarSnapResult: Sendable, Hashable {
    public var radiusMm: Double
    public var angleDeg: Double
    /// Guide ring the radius locked onto.
    public var ring: Double?
    /// Clock axis (0 / 90 / 180 / 270) the angle locked onto.
    public var axis: Double?
}

public enum PolarSnap {
    /// Inner edge, middle and outer edge of the hologram band.
    public static let rings: [Double] = [24, 41, 58]
    /// 3, 12, 9 and 6 o'clock.
    public static let axes: [Double] = [0, 90, 180, 270]
    public static let angleStepDeg = 15.0
    public static let ringMagnetMm = 2.0
    public static let axisMagnetDeg = 3.0

    public static func snap(radiusMm: Double, angleDeg: Double, enabled: Bool,
                            radiusRange: ClosedRange<Double> = 20...58) -> PolarSnapResult {
        var r = min(radiusRange.upperBound, max(radiusRange.lowerBound, radiusMm))
        var a = DiscLayer.normalizedAngle(angleDeg)
        var ring: Double?
        var axis: Double?
        if let near = rings.min(by: { abs($0 - r) < abs($1 - r) }), abs(near - r) <= ringMagnetMm {
            r = min(radiusRange.upperBound, max(radiusRange.lowerBound, near))
            ring = near
        }
        if enabled {
            a = DiscLayer.normalizedAngle((a / angleStepDeg).rounded() * angleStepDeg)
        }
        if let near = axes.min(by: { DiscHitTester.angularDistance($0, a) < DiscHitTester.angularDistance($1, a) }),
           DiscHitTester.angularDistance(near, a) <= (enabled ? 0.01 : axisMagnetDeg) {
            a = near
            axis = near
        }
        return PolarSnapResult(radiusMm: r, angleDeg: a, ring: ring, axis: axis)
    }

    /// Nearest guide ring (Snap to Ring action).
    public static func nearestRing(_ radiusMm: Double) -> Double {
        rings.min { abs($0 - radiusMm) < abs($1 - radiusMm) } ?? radiusMm
    }
}

// MARK: - Undo / redo

/// Immutable snapshot stack for ⌘Z / ⇧⌘Z.
public struct StudioHistory<State: Equatable>: Sendable where State: Sendable {
    public private(set) var undoStack: [State] = []
    public private(set) var redoStack: [State] = []
    public var limit: Int

    public init(limit: Int = 100) { self.limit = limit }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Record the state *before* a change.
    public mutating func record(_ before: State) {
        if undoStack.last == before { return }
        undoStack.append(before)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
    }

    public mutating func undo(current: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    public mutating func redo(current: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

// MARK: - Starter templates

public enum StarterTemplate: String, Sendable, CaseIterable, Identifiable {
    case vinylTitleDisc, celestialMandala, animatedTiltEmblem, rotating3DDepth, trueStereoV2

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .vinylTitleDisc: "Vinyl Title Disc"
        case .celestialMandala: "Celestial Mandala"
        case .animatedTiltEmblem: "Animated Tilt Emblem"
        case .rotating3DDepth: "3D Rotating Depth"
        case .trueStereoV2: "True Stereo Showcase"
        }
    }

    public var subtitle: String {
        switch self {
        case .vinylTitleDisc: "Curved title + label ring"
        case .celestialMandala: "Stars, crescents & crystals in 3 arrays"
        case .animatedTiltEmblem: "Bolt emblem that spins as you tilt"
        case .rotating3DDepth: "6 rotating 3D cube-crystals across 4 tilt views"
        case .trueStereoV2: "Straight-on binocular cube-crystal + z=0 reticle"
        }
    }

    public var symbol: String {
        switch self {
        case .vinylTitleDisc: "opticaldisc"
        case .celestialMandala: "sparkles"
        case .animatedTiltEmblem: "bolt.circle"
        case .rotating3DDepth: "rotate.3d"
        case .trueStereoV2: "eyeglasses"
        }
    }

    public func project(title: String = "HOLODISC") -> DiscProject {
        switch self {
        case .vinylTitleDisc:
            return DiscProject(title: title, layers: [
                DiscLayer(name: "Seal Ring", content: .model3D(ParametricShape.sealRing.mesh), radiusMm: 41,
                          angleDeg: 270, scale: 8, depthScale: 0.5, carrierPeriodUm: 0.9),
                DiscLayer(name: title, content: .curvedText3D(CurvedTextSpec(text: title, fontSizeMm: 6, trackingEm: 0.14)),
                          radiusMm: 50, angleDeg: 90, scale: 1, curveAroundDisc: true, carrierPeriodUm: 1.02),
                DiscLayer(name: "SIDE A · 33⅓",
                          content: .curvedText3D(CurvedTextSpec(text: "SIDE A · 33⅓", fontSizeMm: 4,
                                                                flipForBottomArc: true)),
                          radiusMm: 48, angleDeg: 270, scale: 1, curveAroundDisc: true, carrierPeriodUm: 1.19),
            ])
        case .celestialMandala:
            return DiscProject(title: title, layers: [
                DiscLayer(name: "Inner Stars", content: .model3D(ParametricShape.star.mesh), radiusMm: 30,
                          angleDeg: 90, scale: 5, depthScale: 0.6, carrierPeriodUm: 1.19, repeatCount: 8),
                DiscLayer(name: "Crescents", content: .model3D(ParametricShape.crescent.mesh), radiusMm: 41,
                          angleDeg: 90, scale: 5.5, depthScale: 0.6, carrierPeriodUm: 0.9, repeatCount: 6),
                DiscLayer(name: "Crystal Border", content: .model3D(ParametricShape.crystal.mesh), radiusMm: 53,
                          angleDeg: 105, scale: 4, depthScale: 0.7, carrierPeriodUm: 0.6, repeatCount: 12),
            ])
        case .animatedTiltEmblem:
            var animation = DiscAnimation()
            animation.mode = .tiltFlipbook
            animation.preset = .spin
            animation.frameCount = 4
            return DiscProject(title: title, layers: [
                DiscLayer(name: "Bolt", content: .model3D(ParametricShape.lightningBolt.mesh), radiusMm: 41,
                          angleDeg: 270, scale: 12, depthScale: 0.6, carrierPeriodUm: 1.19),
                DiscLayer(name: title, content: .curvedText3D(CurvedTextSpec(text: title, fontSizeMm: 5.6)),
                          radiusMm: 50, angleDeg: 90, scale: 1, curveAroundDisc: true, carrierPeriodUm: 1.02),
            ], animation: animation)
        case .rotating3DDepth:
            var showcase = DiscProject.rotating3DShowcase()
            if !title.isEmpty && title != "HOLODISC" { showcase.title = title }
            return showcase
        case .trueStereoV2:
            var showcase = DiscProject.trueStereoShowcase()
            if !title.isEmpty && title != "HOLODISC" { showcase.title = title }
            return showcase
        }
    }
}
