import UIKit

/// Foto lista para el collage (ya con su filtro).
struct CollagePhoto {
    let image: CGImage
    /// Punto de interés (0…1, origen arriba a la izquierda) para recortar sin cortar lo importante.
    let focus: CGPoint
    /// Versión chica y desenfocada para fondos.
    let blurred: CGImage?
}

/// Dibuja las plantillas de collage en un lienzo de historia (1080 × 1920).
enum CollageRenderer {
    static let canvas = CGSize(width: 1080, height: 1920)

    /// `scale` 1 = 1080 × 1920; menor para vistas previas y miniaturas.
    static func render(_ style: CollageStyle, photos: [CollagePhoto], caption: String,
                       date: Date, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: format).image { ctx in
            guard !photos.isEmpty else { return }
            let drawer = CollageDrawer(cg: ctx.cgContext, photos: photos, caption: caption, date: date)
            switch style {
            case .historia: drawer.historia()
            case .tira35: drawer.tira35()
            case .film400: drawer.film400()
            case .polaroids: drawer.polaroids()
            case .paisaje: drawer.paisaje()
            case .negro: drawer.negro()
            case .super8: drawer.super8()
            case .estrellas: drawer.estrellas()
            case .franjas: drawer.franjas()
            case .cuadricula: drawer.cuadricula()
            case .doodle: drawer.doodle()
            case .clip: drawer.clip()
            }
        }
    }
}

/// Números pseudoaleatorios fijos: la vista previa y la foto guardada salen idénticas.
struct SeededRandom {
    private var state: UInt64

    init(_ seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1
    }

    mutating func next() -> CGFloat {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
    }
}

private struct CollageDrawer {
    let cg: CGContext
    let photos: [CollagePhoto]
    let caption: String
    let date: Date

    let W: CGFloat = 1080
    let H: CGFloat = 1920
    var full: CGRect { CGRect(x: 0, y: 0, width: W, height: H) }

    func photo(_ index: Int) -> CollagePhoto { photos[index % photos.count] }

    // MARK: Plantillas

    /// "last night...": fondo desenfocado, luz roja por la orilla y tira de película al centro.
    func historia() {
        background(photo(0), darken: 0.12)
        lightLeak()
        let soft = shadow(blur: 8, alpha: 0.45)
        text(caption, font: font("AmericanTypewriter", 54), color: UIColor(white: 0.97, alpha: 1),
             at: CGPoint(x: W / 2, y: 190), anchor: 0.5, kern: 2, shadow: soft, maxWidth: W - 120)

        let strip = CGRect(x: 250, y: 290, width: 580, height: 1380)
        shadowed(blur: 30, alpha: 0.5) {
            UIColor(white: 0.04, alpha: 1).setFill()
            cg.fill(strip)
        }
        let inset: CGFloat = 34
        let gap: CGFloat = 26
        let fh = (strip.height - 2 * inset - 2 * gap) / 3
        let edgeFont = font("Menlo", 17)
        let edgeColor = UIColor(white: 0.75, alpha: 1)
        for i in 0..<3 {
            let r = CGRect(x: strip.minX + inset, y: strip.minY + inset + CGFloat(i) * (fh + gap),
                           width: strip.width - 2 * inset, height: fh)
            draw(photo(i), in: r)
            text("TOMA STORIES", font: edgeFont, color: edgeColor,
                 at: CGPoint(x: strip.maxX - inset / 2, y: r.midY), anchor: 0.5, kern: 3, rotation: .pi / 2)
            triangle(at: CGPoint(x: strip.minX + inset / 2, y: r.minY + 30), size: 12, color: edgeColor, down: true)
            text("09\(7 + i)", font: edgeFont, color: edgeColor,
                 at: CGPoint(x: strip.minX + inset / 2, y: r.minY + 80), anchor: 0.5, rotation: -.pi / 2)
        }
    }

    /// Tira de 35 mm en blanco y negro con perforaciones, código de borde y número de cuadro.
    func tira35() {
        fill(UIColor(white: 0.05, alpha: 1))
        let holeW: CGFloat = 30
        let holeH: CGFloat = 40
        UIColor(white: 0.95, alpha: 1).setFill()
        var y: CGFloat = 24
        while y < H - 20 {
            UIBezierPath(roundedRect: CGRect(x: 26, y: y, width: holeW, height: holeH), cornerRadius: 6).fill()
            UIBezierPath(roundedRect: CGRect(x: W - 26 - holeW, y: y, width: holeW, height: holeH), cornerRadius: 6).fill()
            y += 70
        }
        let margin: CGFloat = 44
        let gap: CGFloat = 36
        let x0: CGFloat = 128
        let fh = (H - 2 * margin - 2 * gap) / 3
        let edge = "AR-" + FrameRenderer.dateText(date, "yyyy-MMdd")
        let edgeFont = font("Menlo-Bold", 22)
        let ink = UIColor(white: 0.85, alpha: 1)
        for i in 0..<3 {
            let r = CGRect(x: x0, y: margin + CGFloat(i) * (fh + gap), width: W - 2 * x0, height: fh)
            draw(photo(i), in: r)
            text(edge, font: edgeFont, color: ink, at: CGPoint(x: 94, y: r.midY),
                 anchor: 0.5, kern: 2, rotation: -.pi / 2)
            triangle(at: CGPoint(x: 94, y: r.minY + 22), size: 14, color: ink, down: false)
            text("\(21 + i)", font: font("Menlo-Bold", 26), color: ink,
                 at: CGPoint(x: W - 94, y: r.minY + 40), anchor: 0.5, rotation: .pi / 2)
            text(edge, font: edgeFont, color: ink, at: CGPoint(x: W - 94, y: r.midY + 60),
                 anchor: 0.5, kern: 2, rotation: .pi / 2)
        }
    }

    /// Negativo color de 400: base café oscura con letras naranjas en la orilla.
    func film400() {
        fill(UIColor(red: 0.07, green: 0.05, blue: 0.04, alpha: 1))
        let orange = UIColor(red: 0.93, green: 0.62, blue: 0.22, alpha: 1)
        let x0: CGFloat = 86
        let x1: CGFloat = W - 70
        let gap: CGFloat = 64
        let top: CGFloat = 70
        let fh = (H - 2 * top - 2 * gap) / 3
        let edgeFont = font("AvenirNextCondensed-DemiBold", 30)
        let first = Int(FrameRenderer.dateText(date, "d")) ?? 10
        for i in 0..<3 {
            let r = CGRect(x: x0, y: top + CGFloat(i) * (fh + gap), width: x1 - x0, height: fh)
            draw(photo(i), in: r)
            text("ARTHVR 400", font: edgeFont, color: orange, at: CGPoint(x: W - 35, y: r.minY + 150),
                 anchor: 0.5, kern: 3, rotation: .pi / 2)
            text("\(first + i)", font: edgeFont, color: orange, at: CGPoint(x: W - 35, y: r.maxY - 80),
                 anchor: 0.5, rotation: .pi / 2)
            triangle(at: CGPoint(x: 42, y: r.minY - 20), size: 22, color: orange, down: true)
            text("\(first + i)", font: edgeFont, color: orange, at: CGPoint(x: 42, y: r.minY + 34),
                 anchor: 0.5, rotation: .pi / 2)
        }
    }

    /// Tres impresiones instantáneas con texto rojo de máquina de escribir.
    func polaroids() {
        fill(UIColor(white: 0.1, alpha: 1))
        dust(count: 260, seed: 4)
        let red = UIColor(red: 0.82, green: 0.2, blue: 0.2, alpha: 1)
        let captionFont = font("AmericanTypewriter-Semibold", 40)
        let printWidth: CGFloat = 900
        let side: CGFloat = 38
        let bottom: CGFloat = 92
        let photoHeight: CGFloat = 520
        let printHeight = side + photoHeight + bottom
        let angles: [CGFloat] = [-0.012, 0.01, -0.006]
        let captions = [caption, FrameRenderer.dateText(date, "MMMM yyyy").lowercased(), ""]
        for i in 0..<3 {
            let frame = CGRect(x: (W - printWidth) / 2, y: 24 + CGFloat(i) * (printHeight - 26),
                               width: printWidth, height: printHeight)
            rotated(angles[i], around: CGPoint(x: frame.midX, y: frame.midY)) {
                shadowed(blur: 22, alpha: 0.55) {
                    UIColor(red: 0.97, green: 0.95, blue: 0.9, alpha: 1).setFill()
                    cg.fill(frame)
                }
                let r = CGRect(x: frame.minX + side, y: frame.minY + side,
                               width: printWidth - 2 * side, height: photoHeight)
                draw(photo(i), in: r)
                if !captions[i].isEmpty {
                    text(captions[i], font: captionFont, color: red,
                         at: CGPoint(x: frame.midX, y: r.maxY + bottom / 2), anchor: 0.5, kern: 1,
                         maxWidth: printWidth - 80)
                }
            }
        }
    }

    /// Tres fotos con orilla blanca sobre un paisaje desenfocado y con bruma.
    func paisaje() {
        background(photo(2), darken: 0.05)
        UIColor(white: 1, alpha: 0.12).setFill()
        cg.fill(full)
        let w: CGFloat = 780
        let h: CGFloat = 548
        let gap: CGFloat = 14
        let top = (H - (3 * h + 2 * gap)) / 2
        for i in 0..<3 {
            let r = CGRect(x: (W - w) / 2, y: top + CGFloat(i) * (h + gap), width: w, height: h)
            shadowed(blur: 18, alpha: 0.35) {
                UIColor.white.setFill()
                cg.fill(r.insetBy(dx: -3, dy: -3))
            }
            draw(photo(i), in: r)
        }
    }

    /// Fondo negro y tres fotos de flash.
    func negro() {
        fill(.black)
        let w: CGFloat = 920
        let h: CGFloat = 540
        let gap: CGFloat = 80
        let top = (H - (3 * h + 2 * gap)) / 2
        for i in 0..<3 {
            draw(photo(i), in: CGRect(x: (W - w) / 2, y: top + CGFloat(i) * (h + gap), width: w, height: h))
        }
    }

    /// Cuadros redondeados de Super 8 con su perforación a la izquierda.
    func super8() {
        fill(UIColor(white: 0.02, alpha: 1))
        let x0: CGFloat = 96
        let w = W - x0 - 60
        let gap: CGFloat = 70
        let top: CGFloat = 60
        let h = (H - 2 * top - 2 * gap) / 3
        for i in 0..<3 {
            let r = CGRect(x: x0, y: top + CGFloat(i) * (h + gap), width: w, height: h)
            draw(photo(i), in: r, corner: 34)
            let hole = CGRect(x: -30, y: r.minY + h * 0.18, width: 74, height: h * 0.3)
            UIColor(white: 0.16, alpha: 1).setFill()
            UIBezierPath(roundedRect: hole, cornerRadius: 22).fill()
        }
    }

    /// Tres fotos con estrellitas dibujadas encima.
    func estrellas() {
        fill(.white)
        let m: CGFloat = 36
        let gap: CGFloat = 8
        let h = (H - 2 * m - 2 * gap) / 3
        for i in 0..<3 {
            draw(photo(i), in: CGRect(x: m, y: m + CGFloat(i) * (h + gap), width: W - 2 * m, height: h), corner: 18)
        }
        let y = m + 2 * (h + gap) + 120
        for k in 0..<3 {
            swirlStar(at: CGPoint(x: 230 + CGFloat(k) * 100, y: y), size: 70)
        }
    }

    /// Seis franjas panorámicas de lado a lado.
    func franjas() {
        fill(.black)
        let gap: CGFloat = 6
        let h = (H - 5 * gap) / 6
        for i in 0..<6 {
            draw(photo(i), in: CGRect(x: 0, y: CGFloat(i) * (h + gap), width: W, height: h))
        }
    }

    /// Cuadrícula de 2 × 3 con un cuadro negro y texto manuscrito.
    func cuadricula() {
        fill(.black)
        let gap: CGFloat = 6
        let cw = (W - gap) / 2
        let ch = (H - 2 * gap) / 3
        var k = 0
        for row in 0..<3 {
            for col in 0..<2 {
                let r = CGRect(x: CGFloat(col) * (cw + gap), y: CGFloat(row) * (ch + gap), width: cw, height: ch)
                if row == 1 && col == 0 {
                    let glow = shadow(blur: 14, alpha: 0.7, color: .white)
                    text(caption, font: font("SnellRoundhand-Bold", 78), color: .white,
                         at: CGPoint(x: r.midX, y: r.midY), anchor: 0.5, shadow: glow, maxWidth: cw - 60)
                } else {
                    draw(photo(k), in: r)
                    k += 1
                }
            }
        }
    }

    /// Fotos sobre fondo en blanco y negro, estrellas blancas a mano y texto vertical.
    func doodle() {
        background(photo(0), darken: 0.25)
        cg.saveGState()
        cg.setBlendMode(.saturation)
        UIColor.gray.setFill()
        cg.fill(full)
        cg.restoreGState()

        let w: CGFloat = 700
        let h: CGFloat = 500
        let gap: CGFloat = 40
        let top = (H - (3 * h + 2 * gap)) / 2
        let x = (W - w) / 2
        for i in 0..<3 {
            draw(photo(i), in: CGRect(x: x, y: top + CGFloat(i) * (h + gap), width: w, height: h))
        }
        var rng = SeededRandom(11)
        let bottom = top + 3 * h + 2 * gap
        let right = x + w
        let row2 = top + h + gap
        let row3 = top + 2 * (h + gap)
        scribbleStar(at: CGPoint(x: right - 20, y: top + 10), size: 120, rng: &rng)
        scribbleStar(at: CGPoint(x: right + 50, y: top + 150), size: 50, rng: &rng)
        scribbleStar(at: CGPoint(x: x - 10, y: row2 + 260), size: 90, rng: &rng)
        scribbleStar(at: CGPoint(x: right - 40, y: row3 + 60), size: 110, rng: &rng)
        scribbleStar(at: CGPoint(x: x - 30, y: bottom - 30), size: 80, rng: &rng)
        scribbleStar(at: CGPoint(x: x + 70, y: bottom + 40), size: 46, rng: &rng)
        text(caption.uppercased(), font: font("Futura-Medium", 34), color: UIColor(white: 0.95, alpha: 1),
             at: CGPoint(x: W - 70, y: H - 330), anchor: 0.5, kern: 8, rotation: .pi / 2, maxWidth: 520)
    }

    /// Fotos con esquinas redondas, clip dorado, destellos y fecha vertical.
    func clip() {
        background(photo(0), darken: 0.35)
        let w: CGFloat = 640
        let h: CGFloat = 480
        let centers = [CGPoint(x: W / 2 + 10, y: 470), CGPoint(x: W / 2 - 20, y: 950), CGPoint(x: W / 2 + 30, y: 1430)]
        let angles: [CGFloat] = [-0.02, 0.012, -0.015]
        for i in 0..<3 {
            let c = centers[i]
            let r = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
            rotated(angles[i], around: c) {
                shadowed(blur: 24, alpha: 0.5) {
                    UIColor(white: 0.1, alpha: 1).setFill()
                    UIBezierPath(roundedRect: r, cornerRadius: 22).fill()
                }
                draw(photo(i), in: r, corner: 22)
            }
        }
        paperclip(at: CGPoint(x: centers[0].x + w * 0.3, y: centers[0].y - h / 2 - 40))
        sparkle(at: CGPoint(x: centers[0].x - w / 2 + 10, y: centers[0].y - h / 2 + 40), size: 70)
        sparkle(at: CGPoint(x: centers[1].x + w / 2 - 10, y: centers[1].y + 60), size: 60)
        sparkle(at: CGPoint(x: centers[2].x - w / 2 + 20, y: centers[2].y - 70), size: 56)
        sparkle(at: CGPoint(x: centers[2].x + w / 2 - 20, y: centers[2].y + h / 2 - 50), size: 64)
        let glow = shadow(blur: 6, alpha: 0.8, color: UIColor(red: 1, green: 0.5, blue: 0.1, alpha: 1))
        text(FrameRenderer.dateText(date, "yyyy MM dd"),
             font: UIFont.monospacedDigitSystemFont(ofSize: 30, weight: .medium),
             color: UIColor(red: 1, green: 0.62, blue: 0.3, alpha: 0.9),
             at: CGPoint(x: 40, y: H - 230), anchor: 0.5, kern: 6, rotation: -.pi / 2, shadow: glow)
    }

    // MARK: Fotos y fondos

    func fill(_ color: UIColor) {
        color.setFill()
        cg.fill(full)
    }

    /// Dibuja la foto llenando `rect`, recortada alrededor de su punto de interés.
    func draw(_ p: CollagePhoto, in rect: CGRect, corner: CGFloat = 0) {
        let iw = CGFloat(p.image.width)
        let ih = CGFloat(p.image.height)
        guard iw > 1, ih > 1, rect.width > 0, rect.height > 0 else { return }
        let aspect = rect.width / rect.height
        var crop: CGRect
        if iw / ih > aspect {
            let cw = ih * aspect
            let x = min(max(p.focus.x * iw - cw / 2, 0), iw - cw)
            crop = CGRect(x: x, y: 0, width: cw, height: ih)
        } else {
            let ch = iw / aspect
            let y = min(max(p.focus.y * ih - ch / 2, 0), ih - ch)
            crop = CGRect(x: 0, y: y, width: iw, height: ch)
        }
        crop = crop.integral.intersection(CGRect(x: 0, y: 0, width: iw, height: ih))
        guard let piece = p.image.cropping(to: crop) else { return }
        cg.saveGState()
        if corner > 0 {
            UIBezierPath(roundedRect: rect, cornerRadius: corner).addClip()
        }
        UIImage(cgImage: piece).draw(in: rect)
        cg.restoreGState()
    }

    /// Foto desenfocada a lienzo completo, oscurecida un poco.
    func background(_ p: CollagePhoto, darken: CGFloat) {
        if let blurred = p.blurred {
            draw(CollagePhoto(image: blurred, focus: p.focus, blurred: nil), in: full)
        } else {
            draw(p, in: full)
        }
        UIColor.black.withAlphaComponent(darken).setFill()
        cg.fill(full)
    }

    /// Luz roja y naranja que entra por la orilla derecha.
    func lightLeak() {
        let colors = [
            UIColor(red: 1, green: 0.32, blue: 0.12, alpha: 0.85).cgColor,
            UIColor(red: 1, green: 0.45, blue: 0.2, alpha: 0.35).cgColor,
            UIColor(red: 1, green: 0.5, blue: 0.2, alpha: 0).cgColor
        ] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                        locations: [0, 0.4, 1]) else { return }
        cg.saveGState()
        cg.setBlendMode(.screen)
        cg.drawLinearGradient(gradient, start: CGPoint(x: W, y: H * 0.4),
                              end: CGPoint(x: W * 0.62, y: H * 0.45), options: [])
        cg.restoreGState()
    }

    /// Polvo fino para fondos oscuros.
    func dust(count: Int, seed: UInt64) {
        var rng = SeededRandom(seed)
        for _ in 0..<count {
            let x = rng.next() * W
            let y = rng.next() * H
            let r = 0.6 + rng.next() * 1.8
            UIColor(white: 1, alpha: 0.05 + rng.next() * 0.12).setFill()
            cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
        }
    }

    // MARK: Dibujos

    func triangle(at c: CGPoint, size s: CGFloat, color: UIColor, down: Bool) {
        let path = UIBezierPath()
        if down {
            path.move(to: CGPoint(x: c.x - s / 2, y: c.y - s / 2))
            path.addLine(to: CGPoint(x: c.x + s / 2, y: c.y - s / 2))
            path.addLine(to: CGPoint(x: c.x, y: c.y + s / 2))
        } else {
            path.move(to: CGPoint(x: c.x - s / 2, y: c.y - s / 2))
            path.addLine(to: CGPoint(x: c.x + s / 2, y: c.y))
            path.addLine(to: CGPoint(x: c.x - s / 2, y: c.y + s / 2))
        }
        path.close()
        color.setFill()
        path.fill()
    }

    func starPath(center c: CGPoint, outer: CGFloat, inner: CGFloat, points n: Int) -> UIBezierPath {
        let path = UIBezierPath()
        for k in 0..<(2 * n) {
            let r = k % 2 == 0 ? outer : inner
            let a = -CGFloat.pi / 2 + CGFloat(k) * .pi / CGFloat(n)
            let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.close()
        path.lineJoinStyle = .round
        return path
    }

    /// Estrella amarilla con órbita, como el emoji de "mareado".
    func swirlStar(at c: CGPoint, size s: CGFloat) {
        let orbit = UIBezierPath(ovalIn: CGRect(x: c.x - s * 0.62, y: c.y - s * 0.42, width: s * 1.24, height: s * 0.84))
        cg.saveGState()
        cg.translateBy(x: c.x, y: c.y)
        cg.rotate(by: -0.5)
        cg.translateBy(x: -c.x, y: -c.y)
        cg.setStrokeColor(UIColor(red: 0.98, green: 0.72, blue: 0.1, alpha: 1).cgColor)
        cg.setLineWidth(s * 0.07)
        cg.setLineCap(.round)
        cg.setLineDash(phase: 0, lengths: [s * 0.9, s * 0.35])
        cg.addPath(orbit.cgPath)
        cg.strokePath()
        cg.restoreGState()
        let star = starPath(center: c, outer: s * 0.36, inner: s * 0.16, points: 5)
        UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1).setFill()
        star.fill()
        UIColor(red: 0.9, green: 0.55, blue: 0.05, alpha: 1).setStroke()
        star.lineWidth = s * 0.04
        star.stroke()
    }

    /// Estrella de picos dibujada a mano (dos trazos que no coinciden del todo).
    func scribbleStar(at c: CGPoint, size s: CGFloat, rng: inout SeededRandom) {
        let n = 8
        for pass in 0..<2 {
            let path = UIBezierPath()
            for k in 0...(2 * n) {
                let outer = k % 2 == 0
                let r = (outer ? s * 0.5 : s * 0.14) * (0.8 + rng.next() * 0.4)
                let a = CGFloat(k) * .pi / CGFloat(n) + CGFloat(pass) * 0.08
                let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.lineWidth = pass == 0 ? max(2, s * 0.035) : max(1.5, s * 0.02)
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            UIColor.white.withAlphaComponent(pass == 0 ? 0.95 : 0.7).setStroke()
            path.stroke()
        }
    }

    /// Destello de cuatro puntas con brillo.
    func sparkle(at c: CGPoint, size s: CGFloat) {
        let r = s / 2
        let k = s * 0.08
        let path = UIBezierPath()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), controlPoint: CGPoint(x: c.x + k, y: c.y - k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), controlPoint: CGPoint(x: c.x + k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), controlPoint: CGPoint(x: c.x - k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), controlPoint: CGPoint(x: c.x - k, y: c.y - k))
        path.close()
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: s * 0.25, color: UIColor.white.withAlphaComponent(0.8).cgColor)
        UIColor.white.setFill()
        path.fill()
        cg.restoreGState()
    }

    /// Clip dorado; `top` es la punta de arriba.
    func paperclip(at top: CGPoint) {
        let w: CGFloat = 46
        let h: CGFloat = 150
        let path = UIBezierPath()
        path.move(to: CGPoint(x: w * 0.3, y: h * 0.7))
        path.addLine(to: CGPoint(x: w * 0.3, y: h * 0.25))
        path.addArc(withCenter: CGPoint(x: w * 0.5, y: h * 0.25), radius: w * 0.2,
                    startAngle: .pi, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: w * 0.7, y: h * 0.85))
        path.addArc(withCenter: CGPoint(x: w * 0.4, y: h * 0.85), radius: w * 0.3,
                    startAngle: 0, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: w * 0.1, y: h * 0.12))
        path.addArc(withCenter: CGPoint(x: w * 0.45, y: h * 0.12), radius: w * 0.35,
                    startAngle: .pi, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: w * 0.8, y: h * 0.6))
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        cg.saveGState()
        cg.translateBy(x: top.x - w / 2, y: top.y)
        cg.rotate(by: 0.12)
        cg.setShadow(offset: CGSize(width: 2, height: 4), blur: 6, color: UIColor.black.withAlphaComponent(0.5).cgColor)
        UIColor(red: 0.79, green: 0.65, blue: 0.42, alpha: 1).setStroke()
        path.lineWidth = 7
        path.stroke()
        cg.setShadow(offset: .zero, blur: 0, color: nil)
        UIColor(red: 0.98, green: 0.9, blue: 0.7, alpha: 0.8).setStroke()
        path.lineWidth = 2
        path.stroke()
        cg.restoreGState()
    }

    // MARK: Texto y estado

    func font(_ name: String, _ size: CGFloat) -> UIFont {
        UIFont(name: name, size: size) ?? UIFont.systemFont(ofSize: size, weight: .semibold)
    }

    func shadow(blur: CGFloat, alpha: CGFloat, color: UIColor = .black) -> NSShadow {
        let s = NSShadow()
        s.shadowColor = color.withAlphaComponent(alpha)
        s.shadowBlurRadius = blur
        s.shadowOffset = .zero
        return s
    }

    /// Texto centrado verticalmente en `p`; `anchor` 0 = izquierda, 0.5 = centro, 1 = derecha.
    /// Si no cabe en `maxWidth`, se achica.
    func text(_ string: String, font baseFont: UIFont, color: UIColor, at p: CGPoint,
              anchor: CGFloat = 0, kern: CGFloat = 0, rotation: CGFloat = 0,
              shadow: NSShadow? = nil, maxWidth: CGFloat? = nil) {
        guard !string.isEmpty else { return }
        var font = baseFont
        func attributes(_ f: UIFont) -> [NSAttributedString.Key: Any] {
            var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color, .kern: kern]
            if let shadow { a[.shadow] = shadow }
            return a
        }
        var str = NSAttributedString(string: string, attributes: attributes(font))
        if let maxWidth, str.size().width > maxWidth {
            font = font.withSize(font.pointSize * maxWidth / str.size().width)
            str = NSAttributedString(string: string, attributes: attributes(font))
        }
        let size = str.size()
        cg.saveGState()
        cg.translateBy(x: p.x, y: p.y)
        if rotation != 0 { cg.rotate(by: rotation) }
        str.draw(at: CGPoint(x: -size.width * anchor, y: -size.height / 2))
        cg.restoreGState()
    }

    func rotated(_ angle: CGFloat, around c: CGPoint, _ body: () -> Void) {
        cg.saveGState()
        cg.translateBy(x: c.x, y: c.y)
        cg.rotate(by: angle)
        cg.translateBy(x: -c.x, y: -c.y)
        body()
        cg.restoreGState()
    }

    func shadowed(blur: CGFloat, alpha: CGFloat, _ body: () -> Void) {
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: 10), blur: blur,
                     color: UIColor.black.withAlphaComponent(alpha).cgColor)
        body()
        cg.restoreGState()
    }
}
