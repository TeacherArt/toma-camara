import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI

/// Tomas elegidas en la galería para el video automático.
struct AutoEditSession: Identifiable {
    let id = UUID()
    let items: [PhotosPickerItem]
}

enum EditInput {
    case photo(Data)
    case video(URL)
}

/// Estado del editor automático: tomas, canción, estilo, color y el video terminado.
final class AutoEditModel: ObservableObject, @unchecked Sendable {
    enum Phase: Equatable {
        case loading(Int, Int)
        case ready
        case rendering(Double)
        case done(URL)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .loading(0, 0)
    @Published private(set) var media: [EditMedia] = []
    @Published private(set) var musicName: String?
    @Published private(set) var beats: BeatMap?
    @Published private(set) var analyzingMusic = false
    @Published var style: AutoEditStyle = .ritmo {
        didSet { if oldValue != style { recipe = style.defaultRecipe } }
    }
    @Published var recipe: GradeRecipe? = AutoEditStyle.ritmo.defaultRecipe
    @Published private(set) var isSaving = false

    private(set) var musicURL: URL?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let queue = DispatchQueue(label: "toma.autoedit", qos: .userInitiated)
    private var renderer: AutoEditRenderer?

    var signCount: Int { media.filter { $0.sign != nil }.count }

    // MARK: Tomas

    /// Lee las tomas de la galería (fotos y videos) y las analiza una por una.
    func load(_ items: [PhotosPickerItem]) async {
        var inputs: [EditInput] = []
        await MainActor.run { self.phase = .loading(0, items.count) }
        for item in items {
            let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
            if isMovie {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) { inputs.append(.video(movie.url)) }
            } else if let data = try? await item.loadTransferable(type: Data.self) {
                inputs.append(.photo(data))
            }
        }
        prepare(inputs)
    }

    private func prepare(_ inputs: [EditInput]) {
        queue.async {
            var loaded: [EditMedia] = []
            for (index, input) in inputs.enumerated() {
                autoreleasepool {
                    let item: EditMedia?
                    switch input {
                    case .photo(let data): item = EditMediaLoader.photo(data, context: self.context)
                    case .video(let url): item = EditMediaLoader.video(url, context: self.context)
                    }
                    if let item { loaded.append(item) }
                }
                let done = index + 1
                DispatchQueue.main.async { self.phase = .loading(done, inputs.count) }
            }
            let ordered = AutoEditPlanner.order(loaded)
            DispatchQueue.main.async {
                self.media = ordered
                self.phase = ordered.isEmpty ? .failed("No se pudieron abrir las tomas") : .ready
            }
        }
    }

    // MARK: Música

    /// Canción desde Archivos (o el audio de un video): se copia y se buscan sus golpes.
    func setMusic(url: URL, name: String) {
        musicURL = url
        musicName = name
        beats = nil
        analyzingMusic = true
        Task {
            let map = await BeatDetector.analyze(url: url)
            await MainActor.run {
                self.beats = map
                self.analyzingMusic = false
                if map == nil {
                    self.musicURL = nil
                    self.musicName = nil
                    self.phase = .failed("No se pudo leer esa canción. Prueba con otra.")
                }
            }
        }
    }

    func clearMusic() {
        musicURL = nil
        musicName = nil
        beats = nil
    }

    // MARK: Video

    var estimatedDuration: Double {
        let map = beats ?? .steady(bpm: 110, duration: 600)
        return AutoEditPlanner.plan(media: media, beats: map, style: style).last?.end ?? 0
    }

    func render() {
        guard !media.isEmpty else { return }
        let map = beats ?? .steady(bpm: 110, duration: 600)
        let slots = AutoEditPlanner.plan(media: media, beats: map, style: style)
        guard !slots.isEmpty else {
            phase = .failed("La canción es muy corta para estas tomas")
            return
        }
        let renderer = AutoEditRenderer(media: media, slots: slots, style: style, recipe: recipe,
                                        musicURL: beats == nil ? nil : musicURL, beatInterval: map.interval)
        self.renderer = renderer
        phase = .rendering(0)
        renderer.render(progress: { value in
            self.phase = .rendering(value)
        }, completion: { url in
            self.renderer = nil
            if let url {
                self.phase = .done(url)
            } else {
                self.phase = .failed("No se pudo armar el video")
            }
        })
    }

    func backToOptions() {
        phase = media.isEmpty ? .failed("No hay tomas") : .ready
    }

    func save(_ completion: @escaping (Bool) -> Void) {
        guard case let .done(url) = phase, !isSaving else { return }
        isSaving = true
        // Se guarda una copia para poder seguir viendo el video si se quiere otra versión.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("toma-save-\(UUID().uuidString).mov")
        try? FileManager.default.copyItem(at: url, to: copy)
        PhotoSaver.saveVideos([copy]) { ok in
            self.isSaving = false
            completion(ok)
        }
    }
}
