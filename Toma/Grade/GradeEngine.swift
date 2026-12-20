import CoreImage
import UIKit
import Vision

/// Versión elegida más el análisis de la escena: con esto se puede revelar cualquier tamaño.
struct GradePlan {
    let recipe: GradeRecipe
    let analysis: SceneAnalysis
}

/// Máscaras automáticas por zona (blanco = zona), al tamaño de la imagen que se revela.
struct GradeMasks {
    var subject: CIImage?
    var background: CIImage?
    var sky: CIImage?
    var ground: CIImage?
    var light: CIImage?
    var skin: CIImage?
}

/// Un paso de "cómo lo hizo": la zona marcada en rojo y sus valores.
struct ZoneStep: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let image: UIImage
}

enum GradeEngine {
    // MARK: Revelado

    /// Aplica la versión con sus máscaras. `subject` permite pasar una máscara nueva (cuadro de video).
    static func apply(_ recipe: GradeRecipe, analysis a: SceneAnalysis, to input: CIImage,
                      subject: CIImage? = nil) -> CIImage {
        let e = input.extent
        guard e.width > 1, e.height > 1 else { return input }
        var img = input
        for (name, params) in a.autoFilters {
            img = img.applyingFilter(name, parameters: params)
        }
        img = recipe.global.apply(to: img)
        if let curve = recipe.curve { img = img.curve(curve) }
        if recipe.splitCool > 0 || recipe.splitWarm > 0 {
            img = img.splitTone(cool: recipe.splitCool, warm: recipe.splitWarm)
        }
        img = img.cropped(to: e)

        let masks = makeMasks(for: input, analysis: a, subject: subject)
        img = blend(img, recipe.sky, masks.sky)
        img = blend(img, recipe.ground, masks.ground)
        img = blend(img, recipe.background, masks.background)
        img = blend(img, recipe.subject, masks.subject)
        img = blend(img, recipe.skin, masks.skin)

        if recipe.glowStrength > 0, let light = masks.light {
            img = addGlow(to: img, mask: light, color: recipe.glow,
                          strength: recipe.glowStrength * max(a.lightStrength, 0.35))
        }
        if let look = recipe.look { img = look.apply(to: img) }
        if recipe.vignette > 0 { img = img.vignette(recipe.vignette) }
        return img.cropped(to: e)
    }

    private static func blend(_ img: CIImage, _ zone: ZoneAdjust, _ mask: CIImage?) -> CIImage {
        guard let mask, !zone.isNeutral else { return img }
        return zone.apply(to: img)
            .applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: img,
                kCIInputMaskImageKey: mask
            ])
            .cropped(to: img.extent)
    }

    private static func addGlow(to img: CIImage, mask: CIImage, color: (CGFloat, CGFloat, CGFloat),
                                strength: CGFloat) -> CIImage {
        let e = img.extent
        let tint = CIImage(color: CIColor(red: color.0 * strength, green: color.1 * strength, blue: color.2 * strength))
            .cropped(to: e)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: e)
        let glow = tint.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: black,
            kCIInputMaskImageKey: mask
        ])
        return glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: e)
    }

    // MARK: Máscaras

    static func makeMasks(for image: CIImage, analysis a: SceneAnalysis, subject override: CIImage?) -> GradeMasks {
        let e = image.extent
        var masks = GradeMasks()
        let soft = max(e.width, e.height) * 0.004

        var subject: CIImage?
        if let override {
            subject = fit(grayscale(override), to: e)
        } else if let stored = a.subjectMask {
            subject = fit(stored, to: e)
        }
        if subject == nil {
            // Sin máscara: luz radial suave sobre lo más llamativo (como un filtro radial).
            let center = point(a.focus, in: e)
            subject = radial(center: center, inner: min(e.width, e.height) * 0.12,
                             outer: min(e.width, e.height) * 0.45, extent: e)
        }
        if let s = subject {
            let softened = blur(s, radius: soft, extent: e)
            masks.subject = softened
            masks.background = softened.applyingFilter("CIColorInvert").cropped(to: e)
        }

        // Suelo: degradado desde el horizonte hacia abajo, sin el sujeto.
        let horizonY = e.maxY - a.horizon * e.height
        var ground = linear(white: CGPoint(x: e.midX, y: e.minY + e.height * 0.05),
                            black: CGPoint(x: e.midX, y: horizonY), extent: e)
        if let s = masks.subject { ground = remove(s, from: ground) }
        masks.ground = ground

        // Cielo: color de cielo (azul o muy claro) arriba del horizonte, sin el sujeto.
        if a.hasSky {
            let top = linear(white: CGPoint(x: e.midX, y: e.maxY - a.horizon * 0.5 * e.height),
                             black: CGPoint(x: e.midX, y: e.maxY - min(1, a.horizon + 0.1) * e.height), extent: e)
            var sky = skyColor(image).applyingFilter("CIMultiplyCompositing", parameters: [
                kCIInputBackgroundImageKey: top
            ]).cropped(to: e)
            if let s = masks.subject { sky = remove(s, from: sky) }
            masks.sky = blur(sky, radius: max(e.width, e.height) * 0.01, extent: e)
        }

        // Luz: radial donde está el punto más brillante.
        if let light = a.light, a.lightStrength > 0.05 {
            let size = max(e.width, e.height)
            masks.light = radial(center: point(light, in: e), inner: 0, outer: size * 0.6, extent: e)
        }

        // Piel: radial sobre cada cara.
        var skin: CIImage?
        for face in a.faces {
            let center = point(CGPoint(x: face.midX, y: face.midY), in: e)
            let r = max(face.width * e.width, face.height * e.height)
            let m = radial(center: center, inner: r * 0.3, outer: r * 0.9, extent: e)
            skin = skin.map { $0.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: m]) } ?? m
        }
        masks.skin = skin?.cropped(to: e)
        return masks
    }

    /// Cualquier máscara a gris con alfa completo (sirve igual para todos los filtros).
    static func grayscale(_ mask: CIImage) -> CIImage {
        mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    /// Escala una máscara guardada al tamaño de la imagen que se revela.
    private static func fit(_ mask: CIImage, to e: CGRect) -> CIImage {
        let m = mask.extent
        guard m.width > 0, m.height > 0 else { return mask }
        return mask
            .transformed(by: CGAffineTransform(translationX: -m.minX, y: -m.minY))
            .transformed(by: CGAffineTransform(scaleX: e.width / m.width, y: e.height / m.height))
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
            .cropped(to: e)
    }

    private static func blur(_ mask: CIImage, radius: CGFloat, extent e: CGRect) -> CIImage {
        guard radius > 0.5 else { return mask }
        return mask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: e)
    }

    /// Pone en negro la zona de `cut` dentro de `mask`.
    private static func remove(_ cut: CIImage, from mask: CIImage) -> CIImage {
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: mask.extent)
        return black.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: mask,
            kCIInputMaskImageKey: cut
        ]).cropped(to: mask.extent)
    }

    /// Probabilidad de cielo por color: azul o muy claro.
    private static func skyColor(_ image: CIImage) -> CIImage {
        let blue = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -1, y: -0.3, z: 1.6, w: 0),
            "inputGVector": CIVector(x: -1, y: -0.3, z: 1.6, w: 0),
            "inputBVector": CIVector(x: -1, y: -0.3, z: 1.6, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0.1, y: 0.1, z: 0.1, w: 1)
        ]).applyingFilter("CIColorClamp")
        let bright = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.75, y: 1.47, z: 0.29, w: 0),
            "inputGVector": CIVector(x: 0.75, y: 1.47, z: 0.29, w: 0),
            "inputBVector": CIVector(x: 0.75, y: 1.47, z: 0.29, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: -1.375, y: -1.375, z: -1.375, w: 1)
        ]).applyingFilter("CIColorClamp")
        return blue.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: bright])
            .cropped(to: image.extent)
    }

    private static func linear(white: CGPoint, black: CGPoint, extent e: CGRect) -> CIImage {
        let filter = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: white.x, y: white.y),
            "inputPoint1": CIVector(x: black.x, y: black.y),
            "inputColor0": CIColor(red: 1, green: 1, blue: 1),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0)
        ])
        return (filter?.outputImage ?? CIImage(color: CIColor(red: 0, green: 0, blue: 0))).cropped(to: e)
    }

    private static func radial(center: CGPoint, inner: CGFloat, outer: CGFloat, extent e: CGRect) -> CIImage {
        let filter = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: center.x, y: center.y),
            "inputRadius0": inner,
            "inputRadius1": max(outer, inner + 1),
            "inputColor0": CIColor(red: 1, green: 1, blue: 1),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0)
        ])
        return (filter?.outputImage ?? CIImage(color: CIColor(red: 0, green: 0, blue: 0))).cropped(to: e)
    }

    /// Punto normalizado (origen arriba) a coordenadas de Core Image (origen abajo).
    private static func point(_ p: CGPoint, in e: CGRect) -> CGPoint {
        CGPoint(x: e.minX + p.x * e.width, y: e.maxY - p.y * e.height)
    }

    // MARK: Cómo lo hizo

    /// Pasos para mostrar en pantalla: cada zona marcada en rojo con sus valores, y el resultado.
    static func steps(for recipe: GradeRecipe, analysis a: SceneAnalysis, image input: CIImage,
                      context: CIContext) -> [ZoneStep] {
        let image = Framing.limit(Framing.normalized(input), maxSide: 900)
        let rect = CGRect(x: 0, y: 0, width: floor(image.extent.width), height: floor(image.extent.height))
        let base = image.cropped(to: rect)
        let masks = makeMasks(for: base, analysis: a, subject: nil)
        let zones: [(String, ZoneAdjust, CIImage?)] = [
            ("CIELO", recipe.sky, masks.sky),
            ("SUELO", recipe.ground, masks.ground),
            ("FONDO (MÁSCARA INVERTIDA)", recipe.background, masks.background),
            ("SUJETO", recipe.subject, masks.subject),
            ("PIEL", recipe.skin, masks.skin)
        ]
        var steps: [ZoneStep] = []
        var number = 1
        func add(_ title: String, _ detail: String, _ output: CIImage) {
            guard let cg = context.createCGImage(output, from: rect) else { return }
            steps.append(ZoneStep(title: String(format: "%02d / %@", number, title), detail: detail,
                                  image: UIImage(cgImage: cg)))
            number += 1
        }
        if !recipe.global.isNeutral || recipe.curve != nil {
            add("TODA LA FOTO", recipe.global.isNeutral ? "Curva de contraste" : recipe.global.summary, base)
        }
        for (title, zone, mask) in zones {
            guard let mask, !zone.isNeutral else { continue }
            add(title, zone.summary, redOverlay(base, mask: mask))
        }
        if recipe.glowStrength > 0, let light = masks.light {
            add("LUZ RADIAL", "Luz cálida donde está el sol", redOverlay(base, mask: light))
        }
        add("RESULTADO", recipe.title, apply(recipe, analysis: a, to: base))
        return steps
    }

    private static func redOverlay(_ image: CIImage, mask: CIImage) -> CIImage {
        let e = image.extent
        let red = CIImage(color: CIColor(red: 0.95, green: 0.18, blue: 0.2, alpha: 0.55)).cropped(to: e)
        let tinted = red.composited(over: image)
        return tinted.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: mask
        ]).cropped(to: e)
    }
}

/// Máscara de persona cuadro por cuadro para video.
final class PersonMasker {
    private let lock = NSLock()
    private let request: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()

    func mask(for image: CIImage) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        guard (try? handler.perform([request])) != nil,
              let buffer = request.results?.first?.pixelBuffer else { return nil }
        return GradeEngine.grayscale(CIImage(cvPixelBuffer: buffer))
    }
}
