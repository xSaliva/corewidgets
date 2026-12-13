import Accelerate
import Foundation

enum MusicSignalStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case off, motion, spectrum
    var id: Self { self }
    var title: String { switch self { case .off: "Off"; case .motion: "Playback motion"; case .spectrum: "Audio spectrum" } }
}

// One fixed window and one FFT setup. No history, recording or per-sample allocation.
final class SpectrumAnalysis {
    static let windowSize = 1024
    static let bandCount = 17
    private let setup: OpaquePointer
    private var window = [Float](repeating: 0, count: windowSize)
    private var samples = [Float](repeating: 0, count: windowSize)
    private var real = [Float](repeating: 0, count: windowSize)
    private var imaginary = [Float](repeating: 0, count: windowSize)
    private var outputReal = [Float](repeating: 0, count: windowSize)
    private var outputImaginary = [Float](repeating: 0, count: windowSize)
    private var smoothed = [Float](repeating: 0, count: bandCount)
    private var cursor = 0

    init?() {
        guard let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(Self.windowSize), .FORWARD) else { return nil }
        self.setup = setup
        vDSP_hann_window(&window, vDSP_Length(Self.windowSize), Int32(vDSP_HANN_NORM))
    }
    deinit { vDSP_DFT_DestroySetup(setup) }

    func append(_ value: Float) {
        samples[cursor] = value.isFinite ? min(1, max(-1, value)) : 0
        cursor = (cursor + 1) % Self.windowSize
    }

    func levels(sampleRate: Double) -> [Float] {
        guard sampleRate.isFinite, sampleRate >= 8_000 else { return [Float](repeating: 0, count: Self.bandCount) }
        for i in 0..<Self.windowSize { real[i] = samples[(cursor + i) % Self.windowSize] * window[i] }
        vDSP_DFT_Execute(setup, real, imaginary, &outputReal, &outputImaginary)
        let nyquist = min(16_000, sampleRate / 2)
        for band in 0..<Self.bandCount {
            let low = 40 * pow(nyquist / 40, Double(band) / Double(Self.bandCount))
            let high = 40 * pow(nyquist / 40, Double(band + 1) / Double(Self.bandCount))
            let start = max(1, Int((low * Double(Self.windowSize) / sampleRate).rounded(.down)))
            let end = min(Self.windowSize / 2, max(start + 1, Int((high * Double(Self.windowSize) / sampleRate).rounded(.up))))
            var peak: Float = 0
            if start < end {
                for i in start..<end {
                    peak = max(peak, hypotf(outputReal[i], outputImaginary[i]) * 4 / Float(Self.windowSize))
                }
            }
            let decibels = 20 * log10f(max(peak, 0.00001))
            let target = min(1, max(0, (decibels + 66) / 66))
            smoothed[band] += (target - smoothed[band]) * (target > smoothed[band] ? 0.75 : 0.24)
        }
        return smoothed
    }
}

struct MusicRotor {
    private var phase: Double = 0
    private var speed: Double = 0
    private var target: Double = 0
    private var changedAt: Double = 0
    private let response: Double = 0.28

    func degrees(at time: Double) -> Double {
        let t = max(0, time - changedAt)
        return phase + target * t + (speed - target) * response * (1 - exp(-t / response))
    }
    mutating func setPlaying(_ playing: Bool, at time: Double) {
        let t = max(0, time - changedAt)
        phase = degrees(at: time).truncatingRemainder(dividingBy: 360)
        speed = target + (speed - target) * exp(-t / response)
        target = playing ? 18 : 0
        changedAt = time
    }
}
