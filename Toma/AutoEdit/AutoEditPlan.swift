import AVFoundation
import CoreImage
import UIKit
import Vision

/// Estilos de edición automática (inspirados en los videos de referencia).
enum AutoEditStyle: String, CaseIterable, Identifiable {
    case ritmo, antesDespues, cine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ritmo: return "Ritmo"
        case .antesDespues: return "Antes y después"
        case .cine: return "Cine"
        }
    }

    var detail: String {
        switch self {
        case .ritmo: return "Cortes en cada golpe, zoom en los golpes fuertes y letreros que se escriben solos."
        case .antesDespues: return "Cada toma cambia de la foto original al color final justo en el beat, con los valores en pantalla."
        case .cine: return "Tomas más largas, acercamiento lento y fundidos suaves."
        }
    }

    var defaultRecipe: GradeRecipe {
        switch self {
        case .ritmo: return .cinematico
        case .antesDespues: return .dorada
        case .cine: return .cineTeal
        }
    }
}

/// Una toma elegida (foto o video) con lo que la app entendió de ella.
struct EditMedia {
    enum Kind {
        case photo(CIImage)
        case video(URL, duration: Double, orientation: CGImagePropertyOrientation)
    }

    let kind: Kind
    let date: Date
    let analysis: SceneAnalysis
    /// Letrero o texto grande encontrado en la toma (normalizado, origen arriba a la izquierda).
    let sign: (text: String, box: CGRect)?

    var isVideo: Bool {
        if case .video = kind { return true }
        return false
    }

    /// Lo que conviene abrir el video: paisaje con cielo y sin gente.
    var isEstablishing: Bool { analysis.hasSky && !analysis.hasPeople }
}

/// Un tramo del video final: qué toma se ve y de qué segundo a qué segundo.
struct EditSlot {
    let mediaIndex: Int
    let start: Double
    let end: Double
    let sourceStart: Double
    let accent: Bool

    var length: Double { end - start }
}

enum AutoEditPlanner {
    /// Ordena por fecha y abre con la toma más "de paisaje"; luego reparte los cortes en los golpes.
    static func order(_ media: [EditMedia]) -> [EditMedia] {
        var sorted = media.sorted { $0.date < $1.date }
        if let first = sorted.first, !first.isEstablishing,
           let index = sorted.firstIndex(where: { $0.isEstablishing }) {
            let opener = sorted.remove(at: index)
            sorted.insert(opener, at: 0)
        }
        return sorted
    }

    static func plan(media: [EditMedia], beats: BeatMap, style: AutoEditStyle) -> [EditSlot] {
        let interval = beats.interval
        var base = max(1, Int((1.0 / interval).rounded()))
        switch style {
        case .ritmo: break
        case .antesDespues: base = max(2, base * 2)
        case .cine: base *= 2
        }
        var slots: [EditSlot] = []
        var beatIndex = 0
        var time = 0.0
        for (i, item) in media.enumerated() {
            var count = base
            if item.isVideo && style == .ritmo { count = base * 2 }
            let endIndex = beatIndex + count
            let end = endIndex < beats.beats.count
                ? beats.beats[endIndex]
                : time + Double(count) * interval
            if end > beats.duration + 0.01 || end <= time { break }
            var sourceStart = 0.0
            if case let .video(_, duration, _) = item.kind {
                sourceStart = max(0, (duration - (end - time)) / 2)
            }
            slots.append(EditSlot(mediaIndex: i, start: time, end: end, sourceStart: sourceStart,
                                  accent: beats.accents.contains(beatIndex)))
            time = end
            beatIndex = endIndex
        }
        return slots
    }
}

/// Prepara cada toma: análisis de escena, letreros y fecha.
enum EditMediaLoader {
    static func photo(_ data: Data, context: CIContext) -> EditMedia? {
        guard let raw = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let image = Framing.limit(Framing.normalized(raw), maxSide: 2200)
        let analysis = GradeAnalyzer.analyze(image, context: context)
        return EditMedia(kind: .photo(image), date: ShotInfo(imageData: data).date,
                         analysis: analysis, sign: findSign(in: image, context: context))
    }

    static func video(_ url: URL, context: CIContext) -> EditMedia? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        let duration = asset.duration.seconds
        guard duration > 0.3 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let middle = CMTime(seconds: duration / 2, preferredTimescale: 600)
        guard let cg = try? generator.copyCGImage(at: middle, actualTime: nil) else { return nil }
        let frame = CIImage(cgImage: cg)
        let analysis = GradeAnalyzer.analyze(frame, context: context, wantSubjectMask: false)
        let date = asset.creationDate?.dateValue ?? Date()
        return EditMedia(kind: .video(url, duration: duration, orientation: orientation(for: track.preferredTransform)),
                         date: date, analysis: analysis, sign: findSign(in: frame, context: context))
    }

    static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        if t.a == 0 && t.b == 1 && t.c == -1 && t.d == 0 { return .right }
        if t.a == 0 && t.b == -1 && t.c == 1 && t.d == 0 { return .left }
        if t.a == -1 && t.d == -1 { return .down }
        return .up
    }

    /// Busca un letrero (texto grande) para escribirlo letra por letra en el video.
    static func findSign(in image: CIImage, context: CIContext) -> (text: String, box: CGRect)? {
        let small = Framing.limit(image, maxSide: 1280)
        guard let cg = context.createCGImage(small, from: small.extent) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.025
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        var best: (String, CGRect, CGFloat)?
        for observation in request.results ?? [] {
            guard let top = observation.topCandidates(1).first, top.confidence > 0.5 else { continue }
            let text = clean(top.string)
            guard text.filter(\.isLetter).count >= 3, text.count <= 18 else { continue }
            let b = observation.boundingBox
            let area = b.width * b.height
            if area > (best?.2 ?? 0) {
                best = (text, CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), area)
            }
        }
        guard let best else { return nil }
        return (best.0, best.1)
    }

    private static func clean(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -&'"))
        let scalars = text.uppercased().unicodeScalars.filter { allowed.contains($0) }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    }
}
