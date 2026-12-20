import CoreImage
import UIKit
import Vision

/// Lo que la app entiende de una escena para corregir el color por zonas.
struct SceneAnalysis {
    /// Tamaño de la imagen analizada (las máscaras guardadas están en este tamaño).
    var size: CGSize
    /// Línea del horizonte: 0 = arriba, 1 = abajo.
    var horizon: CGFloat = 0.45
    var hasSky = false
    /// Fuente de luz más fuerte (sol, lámpara), normalizada con origen arriba a la izquierda.
    var light: CGPoint?
    var lightStrength: CGFloat = 0
    /// Persona u objeto principal (blanco = sujeto). Puede faltar en paisajes.
    var subjectMask: CIImage?
    /// Centro de lo más llamativo, por si no hay máscara de sujeto.
    var focus = CGPoint(x: 0.5, y: 0.5)
    var faces: [CGRect] = []
    var hasPeople = false
    var meanLuma: CGFloat = 0.5
    /// Corrección automática base (nombre del filtro y sus valores).
    var autoFilters: [(String, [String: Any])] = []
}

enum GradeAnalyzer {
    /// Analiza la imagen (puede tardar medio segundo): llámalo fuera del hilo principal.
    static func analyze(_ input: CIImage, context: CIContext, wantSubjectMask: Bool = true) -> SceneAnalysis {
        let image = Framing.limit(Framing.normalized(input), maxSide: 1024)
        let rect = CGRect(x: 0, y: 0, width: floor(image.extent.width), height: floor(image.extent.height))
        let small = image.cropped(to: rect)
        var result = SceneAnalysis(size: rect.size)
        guard rect.width > 8, rect.height > 8 else { return result }

        result.autoFilters = small.autoAdjustmentFilters(options: [.redEye: false]).map { filter in
            var params: [String: Any] = [:]
            for key in filter.inputKeys where key != kCIInputImageKey {
                if let value = filter.value(forKey: key) { params[key] = value }
            }
            return (filter.name, params)
        }

        readPixels(small, context: context, into: &result)

        guard let cg = context.createCGImage(small, from: rect) else { return result }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let foreground = VNGenerateForegroundInstanceMaskRequest()
        var requests: [VNRequest] = [faces, humans, saliency]
        if wantSubjectMask { requests.append(foreground) }
        try? handler.perform(requests)

        result.faces = (faces.results ?? []).map { flip($0.boundingBox) }
        result.hasPeople = !result.faces.isEmpty || !(humans.results ?? []).isEmpty
        if let box = saliency.results?.first?.salientObjects?.first?.boundingBox {
            result.focus = CGPoint(x: box.midX, y: 1 - box.midY)
        }
        if let face = result.faces.max(by: { $0.width < $1.width }) {
            result.focus = CGPoint(x: face.midX, y: face.midY)
        }
        if wantSubjectMask, let observation = foreground.results?.first,
           let buffer = try? observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler) {
            result.subjectMask = GradeEngine.grayscale(CIImage(cvPixelBuffer: buffer))
        }
        return result
    }

    /// Caja de Vision (origen abajo) a caja normalizada con origen arriba.
    private static func flip(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    /// Mira una versión diminuta para encontrar cielo, horizonte y la luz más fuerte.
    private static func readPixels(_ image: CIImage, context: CIContext, into result: inout SceneAnalysis) {
        let gw = 64
        let gh = max(8, Int(64 * image.extent.height / max(image.extent.width, 1)))
        let tiny = image.transformed(by: CGAffineTransform(scaleX: CGFloat(gw) / image.extent.width,
                                                           y: CGFloat(gh) / image.extent.height))
        let tinyRect = CGRect(x: 0, y: 0, width: gw, height: gh)
        guard let cg = context.createCGImage(tiny, from: tinyRect),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = bitmap.data else { return }
        bitmap.draw(cg, in: tinyRect)
        let pixels = data.bindMemory(to: UInt8.self, capacity: gw * gh * 4)

        var luma = [CGFloat](repeating: 0, count: gw * gh)
        var skyRows = [CGFloat](repeating: 0, count: gh)
        var total: CGFloat = 0
        for y in 0..<gh {
            var rowSky: CGFloat = 0
            for x in 0..<gw {
                let i = (y * gw + x) * 4
                let r = CGFloat(pixels[i]) / 255
                let g = CGFloat(pixels[i + 1]) / 255
                let b = CGFloat(pixels[i + 2]) / 255
                let l = 0.299 * r + 0.587 * g + 0.114 * b
                luma[y * gw + x] = l
                total += l
                let blueness = min(max(1.6 * b - r - 0.3 * g + 0.1, 0), 1)
                let brightness = min(max((l - 0.55) * 2.5, 0), 1)
                rowSky += max(blueness, brightness)
            }
            skyRows[y] = rowSky / CGFloat(gw)
        }
        result.meanLuma = total / CGFloat(gw * gh)

        let topRows = max(1, gh / 6)
        let topSky = skyRows[0..<topRows].reduce(0, +) / CGFloat(topRows)
        result.hasSky = topSky > 0.45
        if result.hasSky {
            var edge = gh / 2
            for y in 1..<gh where skyRows[y] < 0.3 {
                edge = y
                break
            }
            result.horizon = min(max(CGFloat(edge) / CGFloat(gh), 0.2), 0.8)
        }

        // Luz más fuerte: el punto más brillante después de suavizar un poco.
        var best: CGFloat = 0
        var bestPoint = CGPoint(x: 0.5, y: 0.2)
        for y in 1..<(gh - 1) {
            for x in 1..<(gw - 1) {
                var sum: CGFloat = 0
                for dy in -1...1 {
                    for dx in -1...1 { sum += luma[(y + dy) * gw + x + dx] }
                }
                let value = sum / 9
                if value > best {
                    best = value
                    bestPoint = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(gw), y: (CGFloat(y) + 0.5) / CGFloat(gh))
                }
            }
        }
        result.light = bestPoint
        result.lightStrength = min(max((best - 0.72) / 0.25, 0), 1)
    }
}
