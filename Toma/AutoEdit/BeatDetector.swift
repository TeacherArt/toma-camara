import AVFoundation
import Foundation

/// Golpes de la canción: tempo, tiempos de cada golpe y cuáles pegan más fuerte.
struct BeatMap {
    var bpm: Double
    var beats: [Double]
    var accents: Set<Int>
    var duration: Double

    var interval: Double { 60 / bpm }

    /// Sin canción: un pulso parejo para que el video igual tenga ritmo.
    static func steady(bpm: Double, duration: Double) -> BeatMap {
        let step = 60 / bpm
        let beats = stride(from: 0.0, to: duration, by: step).map { $0 }
        var accents = Set<Int>()
        for i in stride(from: 0, to: beats.count, by: 4) { accents.insert(i) }
        return BeatMap(bpm: bpm, beats: beats, accents: accents, duration: duration)
    }
}

/// Escucha la canción y encuentra el tempo y dónde cae cada golpe (bombo, tarola).
enum BeatDetector {
    private static let sampleRate: Double = 22_050
    private static let hop = 512

    static func analyze(url: URL, maxSeconds: Double = 180) async -> BeatMap? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let duration = try? await asset.load(.duration) else { return nil }
        let total = min(duration.seconds, maxSeconds)
        guard total > 2, let samples = readMono(asset: asset, track: track, seconds: total) else { return nil }
        return detect(samples: samples, duration: total)
    }

    /// Audio a una sola pista, en números de punto flotante.
    private static func readMono(asset: AVAsset, track: AVAssetTrack, seconds: Double) -> [Float]? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: sampleRate
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var samples: [Float] = []
        samples.reserveCapacity(Int(seconds * sampleRate))
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            chunk.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            samples.append(contentsOf: chunk)
        }
        return samples.isEmpty ? nil : samples
    }

    static func detect(samples: [Float], duration: Double) -> BeatMap {
        // 1. Energía por ventana: todo el audio y solo los graves (bombo).
        let frames = samples.count / hop
        guard frames > 64 else { return .steady(bpm: 110, duration: duration) }
        var low: Float = 0
        let alpha: Float = 0.04
        var fullEnergy = [Float](repeating: 0, count: frames)
        var bassEnergy = [Float](repeating: 0, count: frames)
        for f in 0..<frames {
            var sumFull: Float = 0
            var sumBass: Float = 0
            let start = f * hop
            for i in start..<(start + hop) {
                let x = samples[i]
                low += alpha * (x - low)
                sumFull += x * x
                sumBass += low * low
            }
            fullEnergy[f] = log(1 + 1000 * sumFull / Float(hop))
            bassEnergy[f] = log(1 + 1000 * sumBass / Float(hop))
        }

        // 2. Arranques: cuánto sube la energía de una ventana a otra.
        var onset = [Float](repeating: 0, count: frames)
        for f in 1..<frames {
            let full = max(0, fullEnergy[f] - fullEnergy[f - 1])
            let bass = max(0, bassEnergy[f] - bassEnergy[f - 1])
            onset[f] = full + 1.5 * bass
        }
        let mean = onset.reduce(0, +) / Float(frames)
        onset = onset.map { max(0, $0 - mean * 0.5) }

        // 3. Tempo: la separación que más se repite (entre 70 y 180 golpes por minuto).
        let secondsPerFrame = Double(hop) / sampleRate
        let minLag = Int((60 / 180) / secondsPerFrame)
        let maxLag = Int((60 / 70) / secondsPerFrame)
        var bestLag = Int((60 / 110) / secondsPerFrame)
        var bestScore: Double = -1
        var scores = [Double](repeating: 0, count: maxLag + 2)
        for lag in minLag...maxLag {
            var sum: Double = 0
            for f in lag..<frames { sum += Double(onset[f] * onset[f - lag]) }
            let bpm = 60 / (Double(lag) * secondsPerFrame)
            let prior = exp(-pow(log2(bpm / 115), 2) / 0.5)
            let score = sum * prior
            scores[lag] = score
            if score > bestScore {
                bestScore = score
                bestLag = lag
            }
        }
        var period = Double(bestLag)
        if bestLag > minLag, bestLag < maxLag {
            let a = scores[bestLag - 1]
            let b = scores[bestLag]
            let c = scores[bestLag + 1]
            let denom = a - 2 * b + c
            if abs(denom) > 1e-9 { period += 0.5 * (a - c) / denom }
        }

        // 4. Fase: dónde empieza la cuadrícula para que caiga en los golpes.
        var bestPhase = 0
        var phaseScore: Float = -1
        for phase in 0..<max(1, Int(period)) {
            var sum: Float = 0
            var t = Double(phase)
            while Int(t) < frames {
                let i = Int(t)
                sum += onset[i] + (i + 1 < frames ? onset[i + 1] * 0.5 : 0)
                t += period
            }
            if sum > phaseScore {
                phaseScore = sum
                bestPhase = phase
            }
        }

        var beats: [Double] = []
        var strengths: [Float] = []
        var t = Double(bestPhase)
        while Int(t) < frames {
            let i = Int(t)
            beats.append(t * secondsPerFrame)
            let window = onset[max(0, i - 1)...min(frames - 1, i + 1)]
            strengths.append(window.max() ?? 0)
            t += period
        }
        let average = strengths.reduce(0, +) / Float(max(1, strengths.count))
        var accents = Set<Int>()
        for (i, s) in strengths.enumerated() where s > average * 1.5 { accents.insert(i) }
        let bpm = 60 / (period * secondsPerFrame)
        return BeatMap(bpm: bpm, beats: beats, accents: accents, duration: duration)
    }
}
