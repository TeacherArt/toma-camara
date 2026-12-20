import SwiftUI

/// Armador de collages: elige plantilla y filtro; todo lo demás sale automático.
struct CollageView: View {
    @StateObject private var model: CollageModel
    @Environment(\.dismiss) private var dismiss
    @State private var saveSingles = false
    @State private var errorText: String?
    private let onSaved: (UIImage?) -> Void

    init(model: CollageModel, onSaved: @escaping (UIImage?) -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onSaved = onSaved
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                header
                previewArea
                templateStrip
                lookStrip
                if model.style.usesCaption { captionField }
                saveBar
            }
            if let errorText {
                Text(errorText)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(Capsule().fill(Color.red.opacity(0.85)))
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.start() }
    }

    private var header: some View {
        HStack {
            Button("Cerrar") { dismiss() }
                .foregroundStyle(.white.opacity(0.8))
            Spacer()
            Text("COLLAGE")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(.white)
            Spacer()
            Text("\(model.count) fotos")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var previewArea: some View {
        ZStack {
            if let preview = model.preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
    }

    private var templateStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(CollageStyle.allCases) { style in
                    Button { model.style = style } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08))
                                if let thumb = model.thumbs[style] {
                                    Image(uiImage: thumb).resizable().scaledToFit()
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            .frame(width: 54, height: 96)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(model.style == style ? Color.yellow : Color.clear, lineWidth: 2)
                            )
                            Text(style.title)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(model.style == style ? Color.yellow : Color.white.opacity(0.7))
                                .lineLimit(1)
                        }
                        .frame(width: 64)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 118)
    }

    private var lookStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LookStyle.allCases.filter { $0 != .plano }) { look in
                    let isOn = model.look == look
                    Button { model.lookOverride = look } label: {
                        HStack(spacing: 5) {
                            Image(systemName: look.icon).font(.system(size: 11, weight: .semibold))
                            Text(look.title).font(.system(size: 11, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.85))
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(Capsule().fill(isOn ? Color.yellow : Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 34)
    }

    private var captionField: some View {
        HStack(spacing: 8) {
            Image(systemName: "textformat").foregroundStyle(.white.opacity(0.6))
            TextField("Texto del collage", text: $model.caption)
                .textInputAutocapitalization(.never)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Capsule().fill(Color.white.opacity(0.1)))
        .padding(.horizontal, 16)
    }

    private var saveBar: some View {
        HStack {
            Toggle(isOn: $saveSingles) {
                Text("También cada foto con el filtro")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .toggleStyle(.switch)
            .tint(.yellow)
            .fixedSize()
            Spacer()
            Button(action: save) {
                HStack(spacing: 8) {
                    if model.isSaving {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "checkmark")
                    }
                    Text("Guardar")
                }
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.black)
                .padding(.horizontal, 22)
                .frame(height: 46)
                .background(Capsule().fill(Color.yellow))
            }
            .disabled(model.isSaving)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func save() {
        model.save(singles: saveSingles) { thumbnail in
            if let thumbnail {
                onSaved(thumbnail)
                dismiss()
            } else {
                errorText = "No se pudo guardar"
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { errorText = nil }
            }
        }
    }
}
