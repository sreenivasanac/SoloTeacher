import Foundation

/// Pure, allocation-free channel mapper + lookahead delay + gain ramper for real-time audio callbacks.
/// Handles channel-count mismatches such as Bluetooth HFP (2-channel stereo tap -> 1-channel mono output)
/// without stretching/pitch-shifting audio.
public enum AudioBufferMixer {
    /// Maps an interleaved input buffer (`inChannels`) into an interleaved output buffer (`outChannels`),
    /// then applies lookahead delay and smooth gain ramping in-place on the output buffer.
    ///
    /// Returns the peak output level (`0...1`) for UI metering.
    @discardableResult
    public static func processInterleaved(
        input: UnsafePointer<Float>,
        inByteSize: Int,
        inChannels: Int,
        output: UnsafeMutablePointer<Float>,
        outByteSize: Int,
        outChannels: Int,
        delayLine: inout DelayLine,
        delayFrames: Int,
        ramper: inout GainRamper,
        targetGain: Float,
        sampleRate: Double,
        fadeDurationMs: Double
    ) -> Float {
        guard inChannels > 0, outChannels > 0 else { return 0 }
        let inFrames = inByteSize / (MemoryLayout<Float>.size * inChannels)
        let outFrames = outByteSize / (MemoryLayout<Float>.size * outChannels)
        guard outFrames > 0 else { return 0 }
        let frameCount = min(inFrames, outFrames)

        // 1. Channel-map input -> output with true frame alignment.
        if frameCount > 0 {
            if inChannels == outChannels {
                output.update(from: input, count: frameCount * outChannels)
            } else if outChannels == 1 {
                // Downmix multi-channel (e.g. stereo tap) -> mono (e.g. Bluetooth HFP 16 kHz headset).
                let scale = 1.0 / Float(inChannels)
                for frame in 0..<frameCount {
                    let base = frame * inChannels
                    var sum: Float = 0
                    for ch in 0..<inChannels {
                        sum += input[base + ch]
                    }
                    output[frame] = sum * scale
                }
            } else if inChannels == 1 {
                // Upmix mono -> multi-channel output.
                for frame in 0..<frameCount {
                    let sample = input[frame]
                    let base = frame * outChannels
                    for ch in 0..<outChannels {
                        output[base + ch] = sample
                    }
                }
            } else {
                // General N -> M mapping: copy overlapping channels and zero any extras.
                let copyChannels = min(inChannels, outChannels)
                for frame in 0..<frameCount {
                    let inBase = frame * inChannels
                    let outBase = frame * outChannels
                    for ch in 0..<copyChannels {
                        output[outBase + ch] = input[inBase + ch]
                    }
                    if outChannels > copyChannels {
                        for ch in copyChannels..<outChannels {
                            output[outBase + ch] = 0
                        }
                    }
                }
            }
        }

        // Zero any trailing output frames (including when frameCount == 0).
        if outFrames > frameCount {
            let start = frameCount * outChannels
            let remaining = (outFrames - frameCount) * outChannels
            for i in 0..<remaining {
                output[start + i] = 0
            }
        }

        // 2. Apply lookahead ring buffer in-place across all outFrames so delay timeline stays accurate.
        delayLine.processInterleaved(
            input: output,
            output: output,
            frameCount: outFrames,
            channels: outChannels,
            delayFrames: delayFrames
        )

        // 3. Apply smooth gain ramp in-place across all outFrames.
        return ramper.processInterleaved(
            input: output,
            output: output,
            frameCount: outFrames,
            channelCount: outChannels,
            targetGain: targetGain,
            sampleRate: sampleRate,
            fadeDurationMs: fadeDurationMs
        )
    }
}
