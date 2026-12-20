import CoreImage
import UIKit
import Vision

/// Estado del armador de collages: fotos elegidas, plantilla, filtro y texto.
final class CollageModel: ObservableObject, Identifiable, @unchecked Sendable {
    struct Source {
        let image: CIImage
        let focus: CGPoint
    }

    let id = UUID()
    let date: Date
    let count: Int

    @Published var style: CollageStyle {
        didSet {
            guard oldValue != style else { return }
            lookOverride = nil
            refresh()
        }
    }
    @Published var lookOverride: LookStyle? { didSet { refresh() } }
    @Published var caption: String { didSet { refreshSoon() } }
    @Published private(set) var preview: UIImage?
    @Published private(set) var thumbs: [CollageStyle: UIImage] = [:]
    @Published private(set) var isSaving = false

    var look: LookStyle { lookOverride ?? style.defaultLook }

    private let sources: [Source]
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "toma.collage", qos: .userInitiated)
    private var cache: [String: [CollagePhoto]] = [:]   // solo se usa en `queue`
    private var generation = 0
    private var pending: DispatchWorkItem?
    private var started = false

    private init(sources: [Source], date: Date) {
        self.sources = sources
        self.date = date
        self.count = sources.count
        self.style = CollageStyle.suggested(for: sources.count)
        self.caption = AutoText.timeOfDay(date) + "..."
    }

    /// Lee las fotos y encuentra en cada una la cara o lo más llamativo para recortar bien.
    /// Es lento: llámalo fuera del hilo principal.
    static func make(from datas: [Data]) -> CollageModel? {
        var sources: [Source] = []
        var date: Date?
        let context = CIContext(options: [.cacheIntermediates: false])
        for data in datas {
            guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { continue }
            let normalized = Framing.normalized(image)
            if date == nil { date = ShotInfo(imageData: data).date }
            sources.append(Source(image: normalized, focus: focusPoint(normalized, context: context)))
        }
        guard !sources.isEmpty else { return nil }
        return CollageModel(sources: sources, date: date ?? Date())
    }

    private static func focusPoint(_ image: CIImage, context: CIContext) -> CGPoint {
        let fallback = CGPoint(x: 0.5, y: 0.45)
        let small = Framing.limit(image, maxSide: 512)
        guard let cg = context.createCGImage(small, from: small.extent) else { return fallback }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? handler.perform([faces, saliency])
        if let face = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            let box = face.boundingBox
            return CGPoint(x: box.midX, y: 1 - box.midY)
        }
        if let box = saliency.results?.first?.salientObjects?.first?.boundingBox {
            return CGPoint(x: box.midX, y: 1 - box.midY)
        }
        return fallback
    }

    // MARK: Vista previa

    func start() {
        guard !started else { return }
        started = true
        refresh()
        makeThumbs()
    }

    func refresh() {
        pending?.cancel()
        generation += 1
        let gen = generation
        let style = self.style
        let look = self.look
        let caption = self.caption
        let date = self.date
        queue.async {
            let photos = self.photos(look: look, maxSide: 1100)
            let image = CollageRenderer.render(style, photos: photos, caption: caption, date: date, scale: 0.5)
            DispatchQueue.main.async {
                if gen == self.generation { self.preview = image }
            }
        }
    }

    /// Mientras escribes el texto, espera un momento antes de redibujar.
    private func refreshSoon() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    private func makeThumbs() {
        let caption = self.caption
        let date = self.date
        queue.async {
            var result: [CollageStyle: UIImage] = [:]
            for style in CollageStyle.allCases {
                autoreleasepool {
                    let photos = self.photos(look: style.defaultLook, maxSide: 380)
                    result[style] = CollageRenderer.render(style, photos: photos, caption: caption,
                                                           date: date, scale: 0.16)
                }
            }
            DispatchQueue.main.async { self.thumbs = result }
        }
    }

    /// Fotos con el filtro aplicado, guardadas por filtro y tamaño (solo en `queue`).
    private func photos(look: LookStyle, maxSide: CGFloat) -> [CollagePhoto] {
        let key = "\(look.rawValue)-\(Int(maxSide))"
        if let hit = cache[key] { return hit }
        if cache.count > 6 { cache.removeAll() }
        let result = sources.compactMap { source -> CollagePhoto? in
            autoreleasepool { () -> CollagePhoto? in
                let base = Framing.limit(source.image, maxSide: maxSide)
                let rect = CGRect(x: 0, y: 0, width: floor(base.extent.width), height: floor(base.extent.height))
                guard rect.width > 1, rect.height > 1 else { return nil }
                let styled = look.apply(to: base.cropped(to: rect))
                guard let cg = context.createCGImage(styled, from: rect) else { return nil }
                return CollagePhoto(image: cg, focus: source.focus, blurred: blurredVersion(of: styled))
            }
        }
        cache[key] = result
        return result
    }

    private func blurredVersion(of image: CIImage) -> CGImage? {
        let small = Framing.limit(image, maxSide: 240)
        let rect = CGRect(x: 0, y: 0, width: floor(small.extent.width), height: floor(small.extent.height))
        guard rect.width > 1, rect.height > 1 else { return nil }
        let blurred = small.cropped(to: rect).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 9])
            .cropped(to: rect)
        return context.createCGImage(blurred, from: rect)
    }

    // MARK: Guardar

    /// Guarda el collage (y, si se pide, cada foto suelta con el filtro). Regresa una miniatura.
    func save(singles: Bool, _ completion: @escaping (UIImage?) -> Void) {
        guard !isSaving else { return }
        isSaving = true
        let style = self.style
        let look = self.look
        let caption = self.caption
        let date = self.date
        queue.async {
            var items: [Data] = []
            let photos = self.photos(look: look, maxSide: 1800)
            let collage = CollageRenderer.render(style, photos: photos, caption: caption, date: date, scale: 1)
            if let data = collage.jpegData(compressionQuality: 0.93) { items.append(data) }
            let thumbnail = collage.preparingThumbnail(of: CGSize(width: 90, height: 160))
            if singles {
                for photo in self.photos(look: look, maxSide: 3000) {
                    autoreleasepool {
                        if let data = UIImage(cgImage: photo.image).jpegData(compressionQuality: 0.93) {
                            items.append(data)
                        }
                    }
                }
            }
            self.cache.removeAll()
            PhotoSaver.saveImages(items) { ok in
                self.isSaving = false
                completion(ok ? thumbnail : nil)
            }
        }
    }
}
