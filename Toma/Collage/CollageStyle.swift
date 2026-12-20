import Foundation

/// Plantillas de collage para historias (9:16): tiras de película, polaroids, Super 8,
/// franjas, cuadrícula y dibujos a mano. Cada una sale con su filtro, que se puede cambiar.
enum CollageStyle: String, CaseIterable, Identifiable {
    case historia, tira35, film400, polaroids, paisaje, negro, super8, estrellas, franjas, cuadricula, doodle, clip

    var id: String { rawValue }

    var title: String {
        switch self {
        case .historia: return "Historia"
        case .tira35: return "Tira 35"
        case .film400: return "Film 400"
        case .polaroids: return "Polaroids"
        case .paisaje: return "Paisaje"
        case .negro: return "Fondo negro"
        case .super8: return "Super 8"
        case .estrellas: return "Estrellas"
        case .franjas: return "Franjas"
        case .cuadricula: return "Cuadrícula"
        case .doodle: return "Doodle"
        case .clip: return "Clip"
        }
    }

    /// Filtro con el que sale por defecto.
    var defaultLook: LookStyle {
        switch self {
        case .historia: return .flash
        case .tira35: return .mono
        case .film400: return .film
        case .polaroids: return .relic
        case .paisaje: return .analogo
        case .negro: return .flash
        case .super8: return .super8
        case .estrellas: return .flash
        case .franjas: return .neon
        case .cuadricula: return .urban
        case .doodle: return .flash
        case .clip: return .mono
        }
    }

    /// Plantillas que llevan texto (se puede cambiar).
    var usesCaption: Bool {
        switch self {
        case .historia, .polaroids, .cuadricula, .doodle: return true
        default: return false
        }
    }

    /// La plantilla con la que abre según cuántas fotos elegiste.
    static func suggested(for count: Int) -> CollageStyle {
        if count >= 6 { return .franjas }
        if count == 5 { return .cuadricula }
        if count <= 2 { return .polaroids }
        return .historia
    }
}
