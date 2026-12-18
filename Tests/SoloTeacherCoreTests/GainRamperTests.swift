import Testing
@testable import SoloTeacherCore

@Suite("GainRamper")
struct GainRamperTests {
    @Test("Smoothly ramps down from 1.0 to 0.0 over configured fade duration")
    func smoothRampDown() {
        var ramper = GainRamper(initialGain: 1.0)
        let sampleRate = 48_000.0
        let fadeMs = 100.0 // 4800 frames
        let frameCount = 2400 // halfway through fade

        let input = [Float](repeating: 1.0, count: frameCount)
        var output = [Float](repeating: 0.0, count: frameCount)

        _ = input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                ramper.processPlanar(
                    input: inPtr.baseAddress!,
                    output: outPtr.baseAddress!,
                    frameCount: frameCount,
                    targetGain: 0.0,
                    sampleRate: sampleRate,
                    fadeDurationMs: fadeMs
                )
            }
        }

        // Halfway through a 100ms ramp from 1.0 -> 0.0 should be ~0.5
        #expect(abs(ramper.currentGain - 0.5) < 0.01)
        #expect(output.first! > output.last!)

        // Second half finishes smoothly at 0.0
        _ = input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                ramper.processPlanar(
                    input: inPtr.baseAddress!,
                    output: outPtr.baseAddress!,
                    frameCount: frameCount,
                    targetGain: 0.0,
                    sampleRate: sampleRate,
                    fadeDurationMs: fadeMs
                )
            }
        }
        #expect(ramper.currentGain == 0.0)
    }

    @Test("Interleaved stereo applies identical gain to left and right channels per frame")
    func interleavedStereoCoherence() {
        var ramper = GainRamper(initialGain: 0.0)
        let frames = 256
        let channels = 2
        let input = [Float](repeating: 0.5, count: frames * channels)
        var output = [Float](repeating: 0.0, count: frames * channels)

        _ = input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                ramper.processInterleaved(
                    input: inPtr.baseAddress!,
                    output: outPtr.baseAddress!,
                    frameCount: frames,
                    channelCount: channels,
                    targetGain: 1.0,
                    sampleRate: 48_000,
                    fadeDurationMs: 50
                )
            }
        }

        for f in 0..<frames {
            #expect(output[f * 2] == output[f * 2 + 1])
        }
        #expect(ramper.currentGain > 0.0)
    }

    @Test("0 ms fade snaps to target gain immediately on first frame")
    func zeroMsInstantCut() {
        var ramper = GainRamper(initialGain: 1.0)
        let input: [Float] = [0.8, 0.8, 0.8, 0.8]
        var output: [Float] = [0, 0, 0, 0]

        _ = input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                ramper.processPlanar(
                    input: inPtr.baseAddress!,
                    output: outPtr.baseAddress!,
                    frameCount: input.count,
                    targetGain: 0.0,
                    sampleRate: 48_000,
                    fadeDurationMs: 0
                )
            }
        }

        #expect(ramper.currentGain == 0.0)
        #expect(output == [0, 0, 0, 0])
    }
}
