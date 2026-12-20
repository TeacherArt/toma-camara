import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Video automático: elige canción, estilo y color; la app arma los cortes en los golpes.
struct AutoEditView: View {
    let session: AutoEditSession
    let onSaved: () -> Void
    @StateObject private var model = AutoEditModel()
    @Environment(\.dismiss) private var dismiss
    @State private var showFiles = false
    @State private var showAudioVideo = false
    @State private var audioVideoItem: PhotosPickerItem?
    @State private var player: AVPlayer?
    @State private var started = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                header
                content
            }
        }
        .preferredColorScheme(.dark)
        .task {
            guard !started else { return }
            started = true
            await model.load(session.items)
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.audio]) { result in
            if case let .success(url) = result { importSong(url) }
        }
        .photosPicker(isPresented: $showAudioVideo, selection: $audioVideoItem, matching: .videos)
        .onChange(of: audioVideoItem) { _, item in
            guard let item else { return }
            Task {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    model.setMusic(url: movie.url, name: "Audio de un video")
                }
                audioVideoItem = nil
            }
        }
        .onChange(of: model.phase) { _, phase in
            if case let .done(url) = phase {
                let newPlayer = AVPlayer(url: url)
                player = newPlayer
                newPlayer.play()
            } else {
                player?.pause()
                player = nil
            }
        }
    }

    private var header: some View {
        HStack {
            Button("Cerrar") { dismiss() }
                .foregroundStyle(.white.opacity(0.8))
            Spacer()
            Text("VIDEO AUTOMÁTICO")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(.white)
            Spacer()
            Text("\(model.media.count) tomas")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case let .loading(done, total):
            Spacer()
            ProgressView().tint(.white).scaleEffect(1.3)
            Text(total > 0 ? "Analizando tus tomas… \(done) de \(total)" : "Abriendo tus tomas…")
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
            Spacer()
        case .ready:
            options
        case let .rendering(value):
            Spacer()
            ProgressView(value: value).tint(.yellow).padding(.horizontal, 50)
            Text("Armando tu video… \(Int(value * 100))%")
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
            Spacer()
        case .done:
            result
        case let .failed(message):
            Spacer()
            Image(systemName: "exclamationmark.triangle").font(.system(size: 34)).foregroundStyle(.yellow)
            Text(message)
                .font(.system(size: 15, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            Button("Volver") { model.backToOptions() }
                .buttonStyle(.borderedProminent)
                .tint(.yellow)
                .foregroundStyle(.black)
            Spacer()
        }
    }

    // MARK: Opciones

    private var options: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                musicCard
                section("Estilo de edición")
                ForEach(AutoEditStyle.allCases) { style in
                    styleCard(style)
                }
                section("Color")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("Sin color", isOn: model.recipe == nil) { model.recipe = nil }
                        ForEach(GradeRecipe.all) { recipe in
                            chip(recipe.title, isOn: model.recipe?.id == recipe.id) { model.recipe = recipe }
                        }
                    }
                }
                summary
                Button(action: model.render) {
                    HStack(spacing: 8) {
                        Image(systemName: "wand.and.stars")
                        Text("Crear video")
                    }
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Capsule().fill(Color.yellow))
                }
                .disabled(model.analyzingMusic)
                .opacity(model.analyzingMusic ? 0.5 : 1)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
    }

    private var musicCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.musicName ?? "Sin música")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Group {
                        if model.analyzingMusic {
                            Text("Buscando los golpes de la canción…")
                        } else if let beats = model.beats {
                            Text("\(Int(beats.bpm.rounded())) BPM · los cortes caen en los golpes")
                        } else {
                            Text("Elige una canción para que los cortes vayan al ritmo")
                        }
                    }
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                if model.musicName != nil {
                    Button { model.clearMusic() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            HStack(spacing: 8) {
                smallButton("Canción de Archivos", icon: "folder") { showFiles = true }
                smallButton("Audio de un video", icon: "film") { showAudioVideo = true }
            }
            Text("Las canciones de Apple Music y Spotify vienen protegidas; usa un archivo de audio o el audio de un video.")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.07)))
    }

    private var summary: some View {
        let seconds = Int(model.estimatedDuration.rounded())
        let signs = model.signCount
        return VStack(alignment: .leading, spacing: 4) {
            Text("Duración aproximada: \(seconds) s")
            if signs > 0 {
                Text("Encontré \(signs) letrero\(signs == 1 ? "" : "s"): se van a escribir solos en el video.")
            }
        }
        .font(.system(size: 12, design: .rounded))
        .foregroundStyle(.white.opacity(0.6))
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .tracking(1.5)
            .foregroundStyle(.white.opacity(0.5))
    }

    private func styleCard(_ style: AutoEditStyle) -> some View {
        let isOn = model.style == style
        return Button { model.style = style } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(style.title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(isOn ? Color.yellow : Color.white)
                Text(style.detail)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(isOn ? 0.12 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(isOn ? Color.yellow : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.85))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Capsule().fill(isOn ? Color.yellow : Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private func smallButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    // MARK: Resultado

    private var result: some View {
        VStack(spacing: 14) {
            if let player {
                VideoPlayer(player: player)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 30)
            }
            HStack(spacing: 12) {
                Button {
                    model.backToOptions()
                } label: {
                    Text("Otra versión")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .frame(height: 48)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                }
                Button {
                    model.save { ok in
                        if ok {
                            onSaved()
                            dismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if model.isSaving { ProgressView().tint(.black) } else { Image(systemName: "checkmark") }
                        Text("Guardar en Fotos")
                    }
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .frame(height: 48)
                    .background(Capsule().fill(Color.yellow))
                }
                .disabled(model.isSaving)
            }
            .padding(.bottom, 10)
        }
    }

    // MARK: Canción

    private func importSong(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("toma-song-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            model.setMusic(url: copy, name: url.deletingPathExtension().lastPathComponent)
        } catch {
            model.clearMusic()
        }
    }
}
