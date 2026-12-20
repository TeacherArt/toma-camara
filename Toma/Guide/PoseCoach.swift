import UIKit
import Vision

/// Indicación del coach de pose.
struct CoachTip: Equatable {
    enum Kind { case fix, ready, variation }

    let kind: Kind
    let text: String
    let icon: String

    static let idle = CoachTip(kind: .fix, text: "Busca a la persona en el cuadro", icon: "person.crop.rectangle")
}

/// Lee cara y cuerpo en vivo y dice la instrucción exacta para quien toma la foto
/// ("Dile que baje un poco la barbilla", "que gire el torso 30°"...).
final class PoseCoach: ObservableObject {
    @Published private(set) var tip = CoachTip.idle

    /// false = expresión seria y firme; true = sonrisa natural.
    var smileMode = false

    private let queue = DispatchQueue(label: "toma.coach", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var lastRun: CFTimeInterval = 0

    // Solo en `queue`
    private var candidate: CoachTip?
    private var candidateCount = 0
    private var shownAt: CFTimeInterval = 0
    private var shown = CoachTip.idle
    private var readySince: CFTimeInterval?
    private var variationIndex = 0

    func reset() {
        DispatchQueue.main.async { self.tip = .idle }
    }

    func submit(_ pixelBuffer: CVPixelBuffer, front: Bool) {
        let now = CACurrentMediaTime()
        lock.lock()
        if busy || now - lastRun < 0.3 {
            lock.unlock()
            return
        }
        busy = true
        lastRun = now
        lock.unlock()
        let smile = smileMode
        queue.async {
            self.analyze(pixelBuffer, front: front, smile: smile, now: now)
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
        }
    }

    // MARK: Análisis

    private func analyze(_ pixelBuffer: CVPixelBuffer, front: Bool, smile: Bool, now: CFTimeInterval) {
        let orientation: CGImagePropertyOrientation = front ? .leftMirrored : .right
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        let faces = VNDetectFaceLandmarksRequest()
        let body = VNDetectHumanBodyPoseRequest()
        guard (try? handler.perform([faces, body])) != nil else { return }

        let face = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })
        let pose = body.results?.first
        var issues: [CoachTip] = []
        if face == nil && pose == nil {
            publish(.idle, now: now)
            return
        }
        // Coordenadas normalizadas → proporciones reales (el cuadro es vertical, no cuadrado).
        let yScale = CGFloat(CVPixelBufferGetWidth(pixelBuffer)) / CGFloat(max(CVPixelBufferGetHeight(pixelBuffer), 1))
        if let pose { issues += bodyIssues(pose, front: front, yScale: yScale) }
        if let face { issues += faceIssues(face, front: front, smile: smile, yScale: yScale) }

        if let first = issues.first {
            readySince = nil
            publish(first, now: now)
        } else {
            if readySince == nil { readySince = now }
            // Después de un rato "listo", sugiere variaciones para no repetir la misma foto.
            if let since = readySince, now - since > 3.5 {
                let options = variations(front: front)
                variationIndex = (variationIndex + 1) % options.count
                readySince = now
                publish(options[variationIndex], now: now, force: true)
            } else if shown.kind != .variation || now - shownAt > 3 {
                publish(CoachTip(kind: .ready, text: front ? "¡Así! Dispara ahora" : "¡Así está perfecto! Dispara",
                                 icon: "checkmark.circle.fill"), now: now)
            }
        }
    }

    /// Cambia la indicación solo si se repite (para que no parpadee) y dura un mínimo en pantalla.
    private func publish(_ next: CoachTip, now: CFTimeInterval, force: Bool = false) {
        if next == shown { return }
        if !force {
            if candidate == next {
                candidateCount += 1
            } else {
                candidate = next
                candidateCount = 1
            }
            guard candidateCount >= 2, now - shownAt > 1.2 else { return }
        }
        let becameReady = next.kind == .ready && shown.kind != .ready
        shown = next
        shownAt = now
        candidate = nil
        candidateCount = 0
        DispatchQueue.main.async {
            self.tip = next
            if becameReady { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
    }

    private func say(_ text: String, front: Bool) -> String {
        front ? text : "Dile que " + text
    }

    // MARK: Cuerpo

    private func bodyIssues(_ pose: VNHumanBodyPoseObservation, front: Bool, yScale: CGFloat) -> [CoachTip] {
        guard let points = try? pose.recognizedPoints(.all) else { return [] }
        /// Punto con origen arriba; `y` en las mismas unidades que `x` (proporción real).
        func p(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let point = points[name], point.confidence > 0.3 else { return nil }
            return CGPoint(x: point.location.x, y: (1 - point.location.y) * yScale)
        }
        var tips: [CoachTip] = []

        // Encuadre (en fracción de la altura del cuadro)
        if let nose = p(.nose), nose.y / yScale < 0.07 {
            tips.append(CoachTip(kind: .fix, text: front ? "Deja aire arriba de tu cabeza" : "Baja un poco la cámara: deja aire arriba de su cabeza",
                                 icon: "arrow.down.to.line"))
        }
        let knee = [p(.leftKnee), p(.rightKnee)].compactMap { $0 }.map(\.y).max()
        let ankle = [p(.leftAnkle), p(.rightAnkle)].compactMap { $0 }
        if ankle.isEmpty, let knee, knee / yScale > 0.9 {
            tips.append(CoachTip(kind: .fix, text: front ? "Encuadra arriba de la rodilla o de cuerpo completo"
                                 : "Encuadra arriba de sus rodillas o de cuerpo completo; no cortes en los tobillos",
                                 icon: "crop"))
        }

        guard let ls = p(.leftShoulder), let rs = p(.rightShoulder) else { return tips }
        let midShoulder = CGPoint(x: (ls.x + rs.x) / 2, y: (ls.y + rs.y) / 2)
        let shoulderWidth = distance(ls, rs)

        if let lh = p(.leftHip), let rh = p(.rightHip) {
            let midHip = CGPoint(x: (lh.x + rh.x) / 2, y: (lh.y + rh.y) / 2)
            let torso = distance(midShoulder, midHip)
            if torso < 0.1 {
                tips.append(CoachTip(kind: .fix, text: front ? "Acércate un poco a la cámara" : "Acércate o haz zoom: se ve muy lejos",
                                     icon: "plus.magnifyingglass"))
            }
            if torso > 0.05 && shoulderWidth / torso > 0.82 {
                tips.append(CoachTip(kind: .fix, text: say("gire el torso unos 30°, con un hombro hacia la cámara", front: front),
                                     icon: "arrow.triangle.2.circlepath"))
            }
            // Manos colgando y brazos rectos
            if let lw = p(.leftWrist), let rw = p(.rightWrist), let le = p(.leftElbow), let re = p(.rightElbow) {
                let straightLeft = angle(ls, le, lw) > 160
                let straightRight = angle(rs, re, rw) > 160
                let hanging = lw.y > midHip.y - torso * 0.1 && rw.y > midHip.y - torso * 0.1
                if straightLeft && straightRight && hanging {
                    tips.append(CoachTip(kind: .fix, text: say("haga algo con las manos: una al bolsillo o ajustándose la manga", front: front),
                                         icon: "hand.raised"))
                }
            }
            // Piernas rectas y juntas
            if let lk = p(.leftKnee), let rk = p(.rightKnee), let la = p(.leftAnkle), let ra = p(.rightAnkle) {
                let straight = angle(lh, lk, la) > 172 && angle(rh, rk, ra) > 172
                let together = distance(la, ra) < distance(lh, rh) * 0.6
                if straight && together {
                    tips.append(CoachTip(kind: .fix, text: say("pase el peso a una pierna y doble un poco la otra rodilla", front: front),
                                         icon: "figure.stand"))
                }
            }
        }

        let tilt = abs(atan2(rs.y - ls.y, rs.x - ls.x) * 180 / .pi)
        let shoulderTilt = min(tilt, abs(180 - tilt))
        if shoulderTilt > 8 {
            tips.append(CoachTip(kind: .fix, text: say("nivele los hombros", front: front), icon: "level"))
        }
        return tips
    }

    // MARK: Cara

    private func faceIssues(_ face: VNFaceObservation, front: Bool, smile: Bool, yScale: CGFloat) -> [CoachTip] {
        guard let marks = face.landmarks,
              let leftEye = marks.leftEye, let rightEye = marks.rightEye,
              let outerLips = marks.outerLips, let nose = marks.nose else { return [] }
        let box = face.boundingBox
        func pts(_ region: VNFaceLandmarkRegion2D) -> [CGPoint] {
            region.normalizedPoints.map {
                CGPoint(x: box.minX + $0.x * box.width, y: (1 - (box.minY + $0.y * box.height)) * yScale)
            }
        }
        let le = pts(leftEye)
        let re = pts(rightEye)
        let lips = pts(outerLips)
        let nosePoints = pts(nose)
        let leC = centroid(le)
        let reC = centroid(re)
        let eyesMid = CGPoint(x: (leC.x + reC.x) / 2, y: (leC.y + reC.y) / 2)
        let eyeDistance = max(distance(leC, reC), 0.001)
        let mouth = centroid(lips)
        let noseTip = nosePoints.max(by: { $0.y < $1.y }) ?? centroid(nosePoints)
        var tips: [CoachTip] = []

        // Cabeza inclinada (línea de los ojos).
        let roll = abs(atan2(reC.y - leC.y, reC.x - leC.x) * 180 / .pi)
        let headTilt = min(roll, abs(180 - roll))
        if headTilt > 9 {
            tips.append(CoachTip(kind: .fix, text: say("enderece la cabeza, está inclinada", front: front), icon: "level"))
        }

        // Barbilla: dónde cae la punta de la nariz entre los ojos y la boca.
        let span = mouth.y - eyesMid.y
        if span > 0.001 {
            let ratio = (noseTip.y - eyesMid.y) / span
            if ratio < 0.5 {
                tips.append(CoachTip(kind: .fix, text: say("baje un poco la barbilla", front: front), icon: "arrow.down"))
            } else if ratio > 0.8 {
                tips.append(CoachTip(kind: .fix, text: say("suba un poco la barbilla", front: front), icon: "arrow.up"))
            }
        }

        // Giro de la cara: de frente total se ve plano; a 3/4 marca la mandíbula.
        let turn = (noseTip.x - eyesMid.x) / eyeDistance
        if abs(turn) < 0.08 {
            tips.append(CoachTip(kind: .fix, text: front ? "Gira la cara un poco hacia un lado (3/4)"
                                 : "Dile que gire la cara un poco hacia su derecha (tu izquierda)",
                                 icon: "arrow.turn.up.left"))
        } else if abs(turn) > 0.6 {
            tips.append(CoachTip(kind: .fix, text: say("regrese la cara un poco hacia la cámara", front: front),
                                 icon: "arrow.uturn.backward"))
        }

        // Ojos
        let openness = (aspect(le) + aspect(re)) / 2
        if openness < 0.1 {
            tips.append(CoachTip(kind: .fix, text: say("abra los ojos, parpadeó", front: front), icon: "eye"))
        } else if openness > 0.38 && !smile {
            tips.append(CoachTip(kind: .fix, text: say("entrecierre un poco los ojos: mirada firme", front: front), icon: "eye.trianglebadge.exclamationmark"))
        }

        // Cejas
        if let lb = marks.leftEyebrow, let rb = marks.rightEyebrow {
            let lift = ((leC.y - centroid(pts(lb)).y) + (reC.y - centroid(pts(rb)).y)) / 2 / eyeDistance
            if lift > 0.45 {
                tips.append(CoachTip(kind: .fix, text: say("relaje las cejas, no las levante", front: front), icon: "eyebrow"))
            }
        }

        // Boca
        let lipsBox = bounds(lips)
        let mouthWidth = lipsBox.width / eyeDistance
        var open: CGFloat = 0
        if let inner = marks.innerLips {
            open = bounds(pts(inner)).height / max(lipsBox.width, 0.001)
        }
        if smile {
            if mouthWidth < 0.95 && open < 0.05 {
                tips.append(CoachTip(kind: .fix, text: front ? "Piensa en algo chistoso: sonrisa de verdad"
                                     : "Dile algo que lo haga reír de verdad", icon: "face.smiling"))
            }
        } else {
            if open > 0.12 {
                tips.append(CoachTip(kind: .fix, text: say("cierre la boca y relaje los labios", front: front), icon: "mouth"))
            } else if mouthWidth > 1.3 {
                tips.append(CoachTip(kind: .fix, text: say("suelte la sonrisa: labios relajados o media sonrisa", front: front),
                                     icon: "mouth"))
            }
        }
        return tips
    }

    private func variations(front: Bool) -> [CoachTip] {
        let items = [
            ("mire lejos de la cámara, hacia la luz", "eye"),
            ("camine hacia ti y dispara en ráfaga", "figure.walk"),
            ("se acomode la chamarra o la manga sin mirar a la cámara", "tshirt"),
            ("mire hacia abajo y luego suba la mirada a la cámara", "arrow.up.and.down"),
            ("se recargue en algo (pared, barandal, coche)", "rectangle.portrait.and.arrow.right")
        ]
        return items.map { CoachTip(kind: .variation, text: "Variación: " + (front ? $0.0 : "que " + $0.0), icon: $0.1) }
    }

    // MARK: Geometría

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Ángulo en `b` (grados) entre a-b-c.
    private func angle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
        let v1 = CGPoint(x: a.x - b.x, y: a.y - b.y)
        let v2 = CGPoint(x: c.x - b.x, y: c.y - b.y)
        let dot = v1.x * v2.x + v1.y * v2.y
        let norm = max(hypot(v1.x, v1.y) * hypot(v2.x, v2.y), 0.0001)
        return acos(min(max(dot / norm, -1), 1)) * 180 / .pi
    }

    private func centroid(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    private func bounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func aspect(_ points: [CGPoint]) -> CGFloat {
        let b = bounds(points)
        return b.height / max(b.width, 0.0001)
    }
}
