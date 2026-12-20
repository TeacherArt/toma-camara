import SwiftUI

/// Capa sobre la vista previa: tipo de escena, indicación, caja objetivo y nivel.
struct GuideOverlay: View {
    @ObservedObject var analyzer: SceneAnalyzer
    @ObservedObject var level: LevelMonitor

    var body: some View {
        let advice = GuideEngine.advise(analyzer.reading, level: level.reading)
        GeometryReader { geo in
            ZStack {
                if let target = advice.target {
                    GuideBox(rect: target, size: geo.size, color: .yellow, dashed: false)
                }
                if let subject = advice.subject {
                    GuideBox(rect: subject, size: geo.size, color: advice.good ? .yellow : .white, dashed: true)
                }
                if level.reading.gz > -0.8 {
                    LevelLine(roll: level.reading.roll)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                VStack(spacing: 8) {
                    AdviceBubble(advice: advice)
                    Spacer()
                    HStack {
                        SceneChip(kind: analyzer.reading.kind, people: analyzer.reading.people)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 150)
                }
                .padding(.top, 10)

                if analyzer.stillProgress > 0.02 {
                    StillRing(progress: analyzer.stillProgress)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: advice.message)
        }
        .allowsHitTesting(false)
    }
}

private struct GuideBox: View {
    let rect: CGRect
    let size: CGSize
    let color: Color
    let dashed: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: dashed ? 1.5 : 2.5, dash: dashed ? [6, 5] : []))
            .frame(width: max(rect.width * size.width, 10), height: max(rect.height * size.height, 10))
            .position(x: rect.midX * size.width, y: rect.midY * size.height)
            .animation(.easeOut(duration: 0.25), value: rect)
    }
}

private struct LevelLine: View {
    let roll: Double

    var body: some View {
        let isLevel = abs(roll) < 1.5
        HStack(spacing: 6) {
            Rectangle().frame(width: 34, height: 1.5)
            Circle().stroke(lineWidth: 1.5).frame(width: 8, height: 8)
            Rectangle().frame(width: 34, height: 1.5)
        }
        .foregroundStyle(isLevel ? Color.yellow : Color.white.opacity(0.85))
        .rotationEffect(.degrees(-roll))
        .animation(.easeOut(duration: 0.12), value: roll)
    }
}

private struct AdviceBubble: View {
    let advice: GuideAdvice

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                if let arrow = advice.arrow {
                    Image(systemName: arrow.icon).font(.system(size: 15, weight: .bold))
                } else if advice.good {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .bold))
                }
                Text(advice.message).font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(advice.good ? Color.yellow : Color.white)
            Text(advice.tip)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.6)))
        .padding(.horizontal, 18)
    }
}

private struct SceneChip: View {
    let kind: SceneKind
    let people: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: kind.icon)
            Text(people > 0 ? "\(kind.title) · \(people)" : kind.title)
        }
        .font(.system(size: 11, weight: .bold, design: .monospaced))
        .foregroundStyle(.black)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.yellow))
    }
}

private struct StillRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.yellow, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("Quieto…").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white)
        }
        .frame(width: 74, height: 74)
        .animation(.linear(duration: 0.25), value: progress)
    }
}


/// Indicación de la pose elegida, arriba de la vista previa, con botones para la silueta guía.
struct ActivePoseChip: View {
    let pose: PoseIdea
    let ghostOn: Bool
    let hasGhost: Bool
    let onToggleGhost: () -> Void
    let onMirror: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: pose.symbol)
                .font(.system(size: 20))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(pose.title).font(.system(size: 13, weight: .bold, design: .rounded))
                Text(pose.detail).font(.system(size: 11, design: .rounded)).opacity(0.85)
            }
            Spacer(minLength: 0)
            if hasGhost {
                Button(action: onToggleGhost) {
                    Image(systemName: ghostOn ? "eye.fill" : "eye.slash").font(.system(size: 13, weight: .bold))
                }
                Button(action: onMirror) {
                    Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                        .font(.system(size: 13, weight: .bold))
                }
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
            }
        }
        .foregroundStyle(.white)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.65)))
        .padding(.horizontal, 12)
    }
}

/// Silueta de la pose encima de la vista previa para imitarla (como "guide" en las apps de poses).
struct PoseGhost: View {
    let image: UIImage
    let mirrored: Bool
    /// Las poses de medio cuerpo (close-up) se pegan al borde de abajo, como en el cuadro real.
    var anchorBottom = false

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            .opacity(0.42)
            .padding(.top, anchorBottom ? 90 : 70)
            .padding(.bottom, anchorBottom ? 0 : 120)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
    }
}

/// Catálogo de poses: por personas, categoría (tendencia, de pie, 3/4, sentado, espejo, close-up) y búsqueda.
struct PosePanel: View {
    let detectedPeople: Int
    @Binding var selected: PoseIdea?
    @Binding var autoShot: Bool
    @Binding var coachOn: Bool
    @Binding var coachSmile: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var group: PeopleGroup
    @State private var category: PoseCategory = .tendencia
    @State private var search = ""

    init(detectedPeople: Int, selected: Binding<PoseIdea?>, autoShot: Binding<Bool>,
         coachOn: Binding<Bool>, coachSmile: Binding<Bool>) {
        self.detectedPeople = detectedPeople
        _selected = selected
        _autoShot = autoShot
        _coachOn = coachOn
        _coachSmile = coachSmile
        _group = State(initialValue: PeopleGroup(count: detectedPeople))
    }

    private var ideas: [PoseIdea] {
        PoseLibrary.ideas(for: group, category: category, search: search)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("describe tu toma", text: $search)
                            .textInputAutocapitalization(.never)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(Capsule().fill(Color.white.opacity(0.1)))

                    Picker("Personas", selection: $group) {
                        ForEach(PeopleGroup.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if group == .solo && search.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(PoseCategory.allCases) { item in
                                    Button { category = item } label: {
                                        Text(item.title)
                                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                                            .foregroundStyle(category == item ? Color.black : Color.white)
                                            .padding(.horizontal, 14)
                                            .frame(height: 34)
                                            .background(Capsule().fill(category == item ? Color(white: 0.92) : Color.white.opacity(0.1)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $coachOn) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Instrucciones para quien te toma la foto").font(.subheadline.weight(.semibold))
                                Text("Lee tu cara y tu cuerpo y le dice qué pedirte: barbilla, mirada, boca, torso, piernas.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .tint(.yellow)
                        if coachOn {
                            Picker("Expresión", selection: $coachSmile) {
                                Text("Seria y firme").tag(false)
                                Text("Sonrisa natural").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))

                    Toggle(isOn: $autoShot) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Disparo automático").font(.subheadline.weight(.semibold))
                            Text("Toma la foto cuando te quedas quieto en la pose.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.yellow)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(ideas) { pose in
                            Button {
                                selected = pose
                                dismiss()
                            } label: {
                                PoseCard(pose: pose, isSelected: selected == pose)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if ideas.isEmpty {
                        Text("No encontré poses con esa búsqueda.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Elige una pose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }
}

private struct PoseCard: View {
    let pose: PoseIdea
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                if let image = pose.image {
                    Image(uiImage: image).resizable().scaledToFit().padding(8)
                } else {
                    Image(systemName: pose.symbol)
                        .font(.system(size: 46))
                        .foregroundStyle(Color(white: 0.85))
                }
                if isSelected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.yellow, lineWidth: 2)
                }
            }
            .frame(height: 190)
            Text(pose.title).font(.system(size: 14, weight: .semibold, design: .rounded))
            if let inspiration = pose.inspiration {
                Text(inspiration)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.yellow.opacity(0.85))
                    .lineLimit(2)
            }
        }
    }
}

/// Tarjeta del coach: la instrucción exacta para quien toma la foto.
struct CoachCard: View {
    @ObservedObject var coach: PoseCoach
    let front: Bool

    private var color: Color {
        switch coach.tip.kind {
        case .ready: return .yellow
        case .variation: return Color(red: 0.55, green: 0.85, blue: 1)
        case .fix: return .white
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: coach.tip.icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(front ? "PARA TI" : "PARA QUIEN TOMA LA FOTO")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.6))
                Text(coach.tip.text)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.7)))
        .padding(.horizontal, 12)
        .animation(.easeInOut(duration: 0.25), value: coach.tip)
        .allowsHitTesting(false)
    }
}
