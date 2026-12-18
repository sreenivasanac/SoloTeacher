import Foundation

/// Sample-accurate smooth gain ramper for the real-time CoreAudio IOProc.
/// Designed to be lock-free and allocation-free on the audio thread.
public struct GainRamper: Sendable {
    public private(set) var currentGain: Float {
        get { Float(gainDouble) }
        set { gainDouble = Double(newValue) }
    }
    private var gainDouble: Double
    public private(set) var lastPeakLevel: Float = 0

    public init(initialGain: Float = 1.0) {
        self.gainDouble = Double(max(0, min(1, initialGain)))
    }

    /// Applies a smooth linear gain ramp toward `targetGain` over `fadeDurationMs`
    /// across `frameCount` frames of interleaved or planar Float32 samples.
    /// Returns the peak output level (0...1) of this buffer for UI metering.
    @discardableResult
    public mutating func processPlanar(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        frameCount: Int,
        targetGain: Float,
        sampleRate: Double,
        fadeDurationMs: Double
    ) -> Float {
        guard frameCount > 0 else { return 0 }
        let clampedTarget = Double(max(0, min(1, targetGain)))
        let maxStep = stepPerFrame(sampleRate: sampleRate, fadeDurationMs: fadeDurationMs)
        var gain = gainDouble
        var peak: Float = 0

        for i in 0..<frameCount {
            gain = Self.advance(current: gain, target: clampedTarget, maxStep: maxStep)
            let sample = input[i] * Float(gain)
            output[i] = sample
            let absSample = abs(sample)
            if absSample > peak { peak = absSample }
        }

        gainDouble = gain
        lastPeakLevel = min(1, peak)
        return lastPeakLevel
    }

    /// Processes interleaved multi-channel Float32 samples, advancing the gain once per frame
    /// so all channels stay phase-coherent with zero zipper noise.
    @discardableResult
    public mutating func processInterleaved(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        frameCount: Int,
        channelCount: Int,
        targetGain: Float,
        sampleRate: Double,
        fadeDurationMs: Double
    ) -> Float {
        guard frameCount > 0, channelCount > 0 else { return 0 }
        let clampedTarget = Double(max(0, min(1, targetGain)))
        let maxStep = stepPerFrame(sampleRate: sampleRate, fadeDurationMs: fadeDurationMs)
        var gain = gainDouble
        var peak: Float = 0

        for frame in 0..<frameCount {
            gain = Self.advance(current: gain, target: clampedTarget, maxStep: maxStep)
            let g = Float(gain)
            let base = frame * channelCount
            for ch in 0..<channelCount {
                let sample = input[base + ch] * g
                output[base + ch] = sample
                let absSample = abs(sample)
                if absSample > peak { peak = absSample }
            }
        }

        gainDouble = gain
        lastPeakLevel = min(1, peak)
        return lastPeakLevel
    }

    private func stepPerFrame(sampleRate: Double, fadeDurationMs: Double) -> Double {
        // 0 ms means instant cut (full 0...1 range in a single frame).
        guard fadeDurationMs > 0 else { return 1.0 }
        let clampedRate = max(8_000.0, sampleRate)
        let totalFrames = (fadeDurationMs / 1000.0) * clampedRate
        return 1.0 / max(1.0, totalFrames)
    }

    private static func advance(current: Double, target: Double, maxStep: Double) -> Double {
        let delta = target - current
        if abs(delta) <= maxStep + 1e-12 {
            return target
        }
        return current + (delta > 0 ? maxStep : -maxStep)
    }
}
