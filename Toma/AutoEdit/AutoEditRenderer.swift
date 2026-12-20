import AVFoundation
import CoreImage
import UIKit

/// Arma el video final cuadro por cuadro (1080 × 1920, 30 cps) con la música encima.
final class AutoEditRenderer {
    private let media: [EditMedia]
    private let slots: [EditSlot]
    private let style: AutoEditStyle
    private let recipe: GradeRecipe?
    private let musicURL: URL?
    private let beatInterval: Double

    private let width: CGFloat = 1080
    private let height: CGFloat = 1920
    private let fps: Int32 = 30
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let videoQueue = DispatchQueue(label: "toma.autoedit.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "toma.autoedit.audio", qos: .userInitiated)

    private var photoCache: [Int: (graded: CIImage, original: CIImage)] = [:]
    private var reader: ClipReader?
    private var readerSlot = -1
    private var overlayCache: [String: CIImage] = [:]

    init(media: [EditMedia], slots: [EditSlot], style: AutoEditStyle, recipe: GradeRecipe?,
         musicURL: URL?, beatInterval: Double) {
        self.media = media
        self.slots = slots
        self.style = style
        self.recipe = recipe
        self.musicURL = musicURL
        self.beatInterval = beatInterval
    }

    var duration: Double { slots.last?.end ?? 0 }

    func render(progress: @escaping (Double) -> Void, completion: @escaping (URL?) -> Void) {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("toma-auto-\(UUID().uuidString).mov")
        guard duration > 0.5, let writer = try? AVAssetWriter(outputURL: output, fileType: .mov) else {
            completion(nil)
            return
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(width),
            AVVideoHeightKey: Int(height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 16_000_000]
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(width),
            kCVPixelBufferHeightKey as String: Int(height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ])
        guard writer.canAdd(videoInput) else { completion(nil); return }
        writer.add(videoInput)

        var audio: (AVAssetWriterInput, AVAssetReader, AVAssetReaderTrackOutput)?
        if let musicURL { audio = makeAudio(url: musicURL, writer: writer) }

        guard writer.startWriting() else { completion(nil); return }
        writer.startSession(atSourceTime: .zero)
        audio?.1.startReading()

        let totalFrames = Int(duration * Double(fps))
        let group = DispatchGroup()
        let state = RenderState()

        group.enter()
        videoInput.requestMediaDataWhenReady(on: videoQueue) { [self] in
            while videoInput.isReadyForMoreMediaData && !state.videoDone {
                if state.frameIndex >= totalFrames || writer.status != .writing {
                    state.videoDone = true
                    videoInput.markAsFinished()
                    group.leave()
                    return
                }
                let frameIndex = state.frameIndex
                autoreleasepool {
                    let time = Double(frameIndex) / Double(fps)
                    if let pool = adaptor.pixelBufferPool {
                        var buffer: CVPixelBuffer?
                        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                        if let buffer {
                            let frame = self.frame(at: time)
                            self.context.render(frame, to: buffer, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                                                colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frameIndex), timescale: fps))
                        }
                    }
                }
                state.frameIndex += 1
                if state.frameIndex % 10 == 0 {
                    let value = Double(state.frameIndex) / Double(max(totalFrames, 1))
                    DispatchQueue.main.async { progress(value) }
                }
            }
        }

        if let audio {
            let (audioInput, audioReader, audioOutput) = audio
            group.enter()
            audioInput.requestMediaDataWhenReady(on: audioQueue) {
                while audioInput.isReadyForMoreMediaData && !state.audioDone {
                    guard audioReader.status == .reading, let sample = audioOutput.copyNextSampleBuffer() else {
                        state.audioDone = true
                        audioInput.markAsFinished()
                        group.leave()
                        return
                    }
                    audioInput.append(sample)
                }
            }
        }

        group.notify(queue: videoQueue) {
            writer.finishWriting {
                let ok = writer.status == .completed
                DispatchQueue.main.async { completion(ok ? output : nil) }
            }
        }
    }

    private func makeAudio(url: URL, writer: AVAssetWriter) -> (AVAssetWriterInput, AVAssetReader, AVAssetReaderTrackOutput)? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2
        ])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 44_100,
            AVEncoderBitRateKey: 192_000
        ])
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        return (input, reader, output)
    }

    // MARK: Cada cuadro

    private func frame(at time: Double) -> CIImage {
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        guard let slotIndex = slots.lastIndex(where: { $0.start <= time + 0.0001 }) else { return black }
        let slot = slots[slotIndex]
        let item = media[slot.mediaIndex]
        let local = time - slot.start
        let progress = min(max(local / max(slot.length, 0.01), 0), 1)
        let showOriginal = style == .antesDespues && progress < 0.5

        // Zoom: acercamiento lento; en los golpes fuertes arranca más cerca (golpe de zoom).
        var zoom: CGFloat = 1 + CGFloat(progress) * (style == .cine ? 0.08 : 0.05)
        if style == .ritmo && slot.accent && local < 0.25 {
            zoom += CGFloat(0.12 * (1 - local / 0.25))
        }

        var source: CIImage?
        switch item.kind {
        case .photo:
            let pair = photoPair(slot.mediaIndex, item: item)
            source = showOriginal ? pair.original : pair.graded
        case let .video(url, duration, orientation):
            if readerSlot != slotIndex {
                reader = ClipReader(url: url, start: slot.sourceStart,
                                    length: min(slot.length + 0.5, duration - slot.sourceStart),
                                    orientation: orientation)
                readerSlot = slotIndex
            }
            if let raw = reader?.frame(at: slot.sourceStart + local) {
                if let recipe, !showOriginal {
                    source = GradeEngine.apply(recipe, analysis: item.analysis, to: raw)
                } else {
                    source = raw
                }
            }
        }
        guard let source else { return black }
        let placed = fill(source, focus: item.analysis.focus, zoom: zoom)
        var image = placed.image.composited(over: black)

        if let sign = item.sign {
            let letters = Int((local - 0.15) / (beatInterval / 4)) + 1
            if local > 0.15, letters > 0 {
                let shown = String(sign.text.prefix(letters))
                let key = "sign-\(slotIndex)-\(shown.count)"
                if let layer = overlay(key, draw: { self.drawSign(shown, box: sign.box, placement: placed) }) {
                    image = layer.composited(over: image)
                }
            }
        }
        if style == .antesDespues, let recipe {
            let key = "values-\(showOriginal)"
            if let layer = overlay(key, draw: { self.drawValues(recipe: recipe, before: showOriginal) }) {
                image = layer.composited(over: image)
            }
        }
        if style == .ritmo && slot.accent && local < 2 / Double(fps) {
            let flash = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: local < 1 / Double(fps) ? 0.45 : 0.2))
                .cropped(to: canvas)
            image = flash.composited(over: image)
        }
        if style == .cine {
            // Fundido corto a negro al entrar y salir de cada toma.
            let fade = 0.22
            let edge = min(local, slot.length - local)
            if edge < fade {
                let alpha = CGFloat(1 - edge / fade) * 0.85
                let shade = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: alpha)).cropped(to: canvas)
                image = shade.composited(over: image)
            }
        }
        return image.cropped(to: canvas)
    }

    /// Foto revelada una sola vez (original y con color), un poco más grande que el cuadro para el zoom.
    private func photoPair(_ index: Int, item: EditMedia) -> (graded: CIImage, original: CIImage) {
        if let hit = photoCache[index] { return hit }
        guard case let .photo(image) = item.kind else {
            let empty = CIImage.empty()
            return (empty, empty)
        }
        // Que la foto cubra 1.2 veces el cuadro: el zoom no pierde nitidez y no se desperdicia memoria.
        let cover = max(width / max(image.extent.width, 1), height / max(image.extent.height, 1)) * 1.2
        let base = Framing.scaled(image, by: min(1, cover))
        let rect = CGRect(x: 0, y: 0, width: floor(base.extent.width), height: floor(base.extent.height))
        let cropped = base.cropped(to: rect)
        func bake(_ img: CIImage) -> CIImage {
            guard let cg = context.createCGImage(img, from: rect) else { return img }
            return CIImage(cgImage: cg)
        }
        let original = bake(cropped)
        let graded = recipe.map { bake(GradeEngine.apply($0, analysis: item.analysis, to: cropped)) } ?? original
        if photoCache.count > 4 { photoCache.removeAll() }
        photoCache[index] = (graded, original)
        return (graded, original)
    }

    struct Placement {
        let image: CIImage
        let offsetX: CGFloat
        let offsetY: CGFloat
        let scaledWidth: CGFloat
        let scaledHeight: CGFloat
    }

    /// Llena el cuadro vertical centrando el punto de interés.
    private func fill(_ img: CIImage, focus: CGPoint, zoom: CGFloat) -> Placement {
        let e = img.extent
        let normalized = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        let scale = max(width / max(e.width, 1), height / max(e.height, 1)) * zoom
        let sw = e.width * scale
        let sh = e.height * scale
        let ox = min(max(focus.x * sw - width / 2, 0), max(sw - width, 0))
        let oy = min(max((1 - focus.y) * sh - height / 2, 0), max(sh - height, 0))
        let placed = normalized
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: -ox, y: -oy))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        return Placement(image: placed, offsetX: ox, offsetY: oy, scaledWidth: sw, scaledHeight: sh)
    }

    // MARK: Capas de texto

    private func overlay(_ key: String, draw: () -> UIImage) -> CIImage? {
        if let hit = overlayCache[key] { return hit }
        if overlayCache.count > 60 { overlayCache.removeAll() }
        guard let cg = draw().cgImage else { return nil }
        let image = CIImage(cgImage: cg)
        overlayCache[key] = image
        return image
    }

    private func canvasRenderer() -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
    }

    /// El letrero se escribe letra por letra justo donde está en la toma.
    private func drawSign(_ text: String, box: CGRect, placement p: Placement) -> UIImage {
        // Caja del letrero en el cuadro final (origen arriba).
        let x = box.midX * p.scaledWidth - p.offsetX
        let top = box.minY * p.scaledHeight - (p.scaledHeight - p.offsetY - height)
        let boxHeight = box.height * p.scaledHeight
        var center = CGPoint(x: x, y: top + boxHeight / 2)
        if center.x < 120 || center.x > width - 120 || center.y < 200 || center.y > height - 260 {
            center = CGPoint(x: width / 2, y: height * 0.38)
        }
        let size = min(max(boxHeight * 1.1, 70), 140)
        let font = UIFont(name: "AvenirNextCondensed-Heavy", size: size) ?? UIFont.systemFont(ofSize: size, weight: .black)
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = .zero
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(red: 1, green: 0.36, blue: 0.12, alpha: 1),
            .kern: size * 0.04,
            .shadow: shadow
        ]
        let full = NSAttributedString(string: text, attributes: attributes)
        let fullWidth = full.size().width
        return canvasRenderer().image { _ in
            // Se mide el texto completo para que las letras no "bailen" al irse escribiendo.
            let origin = CGPoint(x: min(max(center.x - fullWidth / 2, 40), width - 40 - fullWidth),
                                 y: center.y - font.lineHeight / 2)
            NSAttributedString(string: text, attributes: attributes).draw(at: origin)
        }
    }

    /// Valores del color en pantalla (como en "chasing the colour").
    private func drawValues(recipe: GradeRecipe, before: Bool) -> UIImage {
        let items: [(String, String, Int)] = [
            ("plusminus.circle", "EXPOSICIÓN", Int((recipe.sky.exposure + recipe.global.exposure) * 100)),
            ("sun.max", "BRILLO", Int((recipe.subject.exposure + recipe.ground.exposure) * 100)),
            ("thermometer.medium", "TEMPERATURA",
             Int((recipe.global.temperature + recipe.ground.temperature + recipe.subject.temperature) / 50))
        ]
        return canvasRenderer().image { _ in
            let label = before ? "ANTES" : "DESPUÉS"
            let labelFont = UIFont.systemFont(ofSize: 34, weight: .heavy)
            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: labelFont, .foregroundColor: UIColor.white, .kern: 6
            ]
            let labelSize = NSAttributedString(string: label, attributes: labelAttrs).size()
            NSAttributedString(string: label, attributes: labelAttrs)
                .draw(at: CGPoint(x: (width - labelSize.width) / 2, y: 170))

            let spacing = width / 3
            for (i, item) in items.enumerated() {
                let cx = spacing * (CGFloat(i) + 0.5)
                let config = UIImage.SymbolConfiguration(pointSize: 46, weight: .regular)
                if let icon = UIImage(systemName: item.0, withConfiguration: config)?
                    .withTintColor(.white, renderingMode: .alwaysOriginal) {
                    icon.draw(at: CGPoint(x: cx - icon.size.width / 2, y: height - 330))
                }
                let nameAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: UIColor.white, .kern: 2
                ]
                let name = NSAttributedString(string: item.1, attributes: nameAttrs)
                name.draw(at: CGPoint(x: cx - name.size().width / 2, y: height - 262))
                let value = before ? 0 : item.2
                let valueText = value > 0 ? "+\(value)" : "\(value)"
                let valueAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 44, weight: .bold), .foregroundColor: UIColor.white
                ]
                let valueString = NSAttributedString(string: valueText, attributes: valueAttrs)
                valueString.draw(at: CGPoint(x: cx - valueString.size().width / 2, y: height - 226))
            }
        }
    }
}

/// Estado compartido entre las colas de video y audio mientras se escribe el archivo.
private final class RenderState {
    var frameIndex = 0
    var videoDone = false
    var audioDone = false
}

/// Lee los cuadros de un tramo de video en orden.
final class ClipReader {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let orientation: CGImagePropertyOrientation
    private var pending: CMSampleBuffer?
    private var current: CIImage?

    init?(url: URL, start: Double, length: Double, orientation: CGImagePropertyOrientation) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: max(length, 0.1), preferredTimescale: 600))
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        self.reader = reader
        self.output = output
        self.orientation = orientation
    }

    deinit { reader.cancelReading() }

    /// El último cuadro que ya debía verse en `time` (segundos del video original).
    func frame(at time: Double) -> CIImage? {
        if pending == nil { pending = output.copyNextSampleBuffer() }
        while let buffer = pending, CMSampleBufferGetPresentationTimeStamp(buffer).seconds <= time + 0.001 {
            current = image(from: buffer) ?? current
            pending = output.copyNextSampleBuffer()
        }
        if current == nil, let buffer = pending {
            current = image(from: buffer)
        }
        return current
    }

    private func image(from buffer: CMSampleBuffer) -> CIImage? {
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return nil }
        return Framing.normalized(CIImage(cvPixelBuffer: pixels).oriented(orientation))
    }
}
