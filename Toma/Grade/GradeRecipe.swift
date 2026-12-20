import CoreGraphics
import CoreImage

/// Ajuste para una zona (o para toda la imagen).
struct ZoneAdjust {
    var exposure: CGFloat = 0       // EV
    var temperature: CGFloat = 0    // positivo = más cálido
    var saturation: CGFloat = 1
    var contrast: CGFloat = 1

    var isNeutral: Bool {
        exposure == 0 && temperature == 0 && saturation == 1 && contrast == 1
    }

    func apply(to image: CIImage) -> CIImage {
        var out = image
        if exposure != 0 { out = out.exposure(exposure) }
        if temperature != 0 { out = out.warm(temperature) }
        if saturation != 1 || contrast != 1 { out = out.colorControls(saturation: saturation, contrast: contrast) }
        return out
    }

    /// Valores al estilo Lightroom para mostrarlos en pantalla.
    var summary: String {
        var parts: [String] = []
        if exposure != 0 { parts.append("Exposición \(signed(Int((exposure * 100).rounded())))") }
        if temperature != 0 { parts.append("Temperatura \(signed(Int((temperature / 50).rounded())))") }
        if saturation != 1 { parts.append("Saturación \(signed(Int(((saturation - 1) * 100).rounded())))") }
        if contrast != 1 { parts.append("Contraste \(signed(Int(((contrast - 1) * 100).rounded())))") }
        return parts.joined(separator: " · ")
    }

    private func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }
}

/// Una versión de color terminada: ajuste global + ajustes por zona con máscaras automáticas.
struct GradeRecipe: Identifiable, Equatable {
    let id: String
    let title: String
    var global = ZoneAdjust()
    var curve: [(CGFloat, CGFloat)]?
    var splitCool: CGFloat = 0
    var splitWarm: CGFloat = 0
    var sky = ZoneAdjust()
    var ground = ZoneAdjust()
    var subject = ZoneAdjust()
    var background = ZoneAdjust()
    var skin = ZoneAdjust()
    /// Luz radial donde está el sol o la lámpara (color y fuerza).
    var glow: (CGFloat, CGFloat, CGFloat) = (1, 0.62, 0.28)
    var glowStrength: CGFloat = 0
    var look: LookStyle?
    var vignette: CGFloat = 0

    static func == (lhs: GradeRecipe, rhs: GradeRecipe) -> Bool { lhs.id == rhs.id }

    /// Las versiones que la app ofrece para elegir.
    static let all: [GradeRecipe] = [epica, protagonista, cineTeal, natural, dorada, mate, cinematico]

    /// Desierto épico: cielo oscuro y frío, suelo dorado, luz del sol entrando.
    static let epica: GradeRecipe = {
        var r = GradeRecipe(id: "epica", title: "Épica")
        r.curve = [(0, 0), (0.22, 0.17), (0.5, 0.5), (0.78, 0.84), (1, 1)]
        r.global = ZoneAdjust(saturation: 1.05)
        r.sky = ZoneAdjust(exposure: -0.7, temperature: -900, saturation: 1.15, contrast: 1.1)
        r.ground = ZoneAdjust(exposure: 0.1, temperature: 1100, saturation: 1.15, contrast: 1.08)
        r.subject = ZoneAdjust(exposure: 0.1)
        r.glowStrength = 0.55
        r.vignette = 0.6
        return r
    }()

    /// "Quita el cian, deja al sujeto": fondo oscuro y apagado, el sujeto brilla con piel cálida.
    static let protagonista: GradeRecipe = {
        var r = GradeRecipe(id: "protagonista", title: "Protagonista")
        r.curve = [(0, 0), (0.2, 0.13), (0.5, 0.48), (0.8, 0.84), (1, 1)]
        r.background = ZoneAdjust(exposure: -0.75, temperature: 250, saturation: 0.65, contrast: 1.05)
        r.ground = ZoneAdjust(exposure: -0.3)
        r.subject = ZoneAdjust(exposure: 0.2, temperature: 500, saturation: 1.08)
        r.skin = ZoneAdjust(temperature: 300, saturation: 1.04)
        r.vignette = 0.8
        return r
    }()

    /// Cine verde azulado y naranja.
    static let cineTeal: GradeRecipe = {
        var r = GradeRecipe(id: "cineTeal", title: "Cine teal")
        r.curve = [(0, 0.02), (0.22, 0.18), (0.5, 0.5), (0.78, 0.83), (1, 0.98)]
        r.splitCool = 0.08
        r.splitWarm = 0.06
        r.background = ZoneAdjust(exposure: -0.15, temperature: -500, saturation: 0.9)
        r.subject = ZoneAdjust(exposure: 0.12, temperature: 400, saturation: 1.05)
        r.sky = ZoneAdjust(exposure: -0.3, temperature: -600)
        r.vignette = 0.5
        return r
    }()

    /// Natural pro: luz equilibrada, cielo con más profundidad y el sujeto un poco arriba.
    static let natural: GradeRecipe = {
        var r = GradeRecipe(id: "natural", title: "Natural pro")
        r.sky = ZoneAdjust(exposure: -0.25, saturation: 1.1)
        r.ground = ZoneAdjust(exposure: 0.05)
        r.subject = ZoneAdjust(exposure: 0.08, contrast: 1.04)
        r.vignette = 0.2
        return r
    }()

    /// Hora dorada cálida.
    static let dorada: GradeRecipe = {
        var r = GradeRecipe(id: "dorada", title: "Dorada")
        r.global = ZoneAdjust(temperature: 700)
        r.curve = [(0, 0.04), (0.25, 0.23), (0.5, 0.5), (0.75, 0.78), (1, 0.97)]
        r.splitWarm = 0.06
        r.sky = ZoneAdjust(exposure: -0.35, temperature: 300)
        r.subject = ZoneAdjust(exposure: 0.08)
        r.glowStrength = 0.4
        r.vignette = 0.35
        return r
    }()

    /// Oscuro y mate, con el sujeto separado del fondo.
    static let mate: GradeRecipe = {
        var r = GradeRecipe(id: "mate", title: "Mate oscuro")
        r.global = ZoneAdjust(exposure: -0.2, saturation: 0.85)
        r.curve = [(0, 0.06), (0.25, 0.2), (0.5, 0.45), (0.75, 0.74), (1, 0.95)]
        r.background = ZoneAdjust(exposure: -0.35, saturation: 0.7)
        r.subject = ZoneAdjust(exposure: 0.1)
        r.sky = ZoneAdjust(exposure: -0.4, temperature: -400, saturation: 0.8)
        r.vignette = 0.9
        return r
    }()

    /// "Cinematic life": agua y cielo verde azulado, luces naranjas.
    static let cinematico: GradeRecipe = {
        var r = GradeRecipe(id: "cinematico", title: "Cinemático")
        r.look = .cine
        r.subject = ZoneAdjust(exposure: 0.1, temperature: 300)
        r.skin = ZoneAdjust(temperature: 200)
        return r
    }()
}
