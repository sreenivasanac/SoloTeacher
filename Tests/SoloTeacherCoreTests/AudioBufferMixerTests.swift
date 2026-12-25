import Testing
@testable import SoloTeacherCore

@Suite("AudioBufferMixer")
struct AudioBufferMixerTests {
    @Test("Downmixes 2-channel stereo tap cleanly to 1-channel mono Bluetooth HFP output")
    func stereoToMonoDownmix() {
        // 4 stereo frames: (0.2, 0.4), (0.6, 0.8), (-0.4, -0.2), (1.0, 0.0)
        let stereoInput: [Float] = [0.2, 0.4, 0.6, 0.8, -0.4, -0.2, 1.0, 0.0]
        var monoOutput = [Float](repeating: -99, count: 4)
        var delayLine = DelayLine(maxFrames: 64, channelCount: 2)
        var ramper = GainRamper(initialGain: 1.0)

        _ = stereoInput.withUnsafeBufferPointer { inPtr in
            monoOutput.withUnsafeMutableBufferPointer { outPtr in
                AudioBufferMixer.processInterleaved(
                    input: inPtr.baseAddress!,
                    inByteSize: inPtr.count * MemoryLayout<Float>.size,
                    inChannels: 2,
                    output: outPtr.baseAddress!,
                    outByteSize: outPtr.count * MemoryLayout<Float>.size,
                    outChannels: 1,
                    delayLine: &delayLine,
                    delayFrames: 0,
                    ramper: &ramper,
                    targetGain: 1.0,
                    sampleRate: 16_000,
                    fadeDurationMs: 0
                )
            }
        }

        // Expect true mono average per frame: [0.3, 0.7, -0.3, 0.5]
        let expected: [Float] = [0.3, 0.7, -0.3, 0.5]
        for i in 0..<4 {
            #expect(abs(monoOutput[i] - expected[i]) < 1e-5)
        }
    }

    @Test("Stereo-to-mono downmix preserves exact lookahead delay without pitch shift")
    func stereoToMonoWithLookahead() {
        // 4 stereo frames: (1,1), (2,2), (3,3), (4,4)
        let stereoInput: [Float] = [1, 1, 2, 2, 3, 3, 4, 4]
        var monoOutput = [Float](repeating: -1, count: 4)
        var delayLine = DelayLine(maxFrames: 64, channelCount: 2)
        var ramper = GainRamper(initialGain: 1.0)

        _ = stereoInput.withUnsafeBufferPointer { inPtr in
            monoOutput.withUnsafeMutableBufferPointer { outPtr in
                AudioBufferMixer.processInterleaved(
                    input: inPtr.baseAddress!,
                    inByteSize: inPtr.count * MemoryLayout<Float>.size,
                    inChannels: 2,
                    output: outPtr.baseAddress!,
                    outByteSize: outPtr.count * MemoryLayout<Float>.size,
                    outChannels: 1,
                    delayLine: &delayLine,
                    delayFrames: 2,
                    ramper: &ramper,
                    targetGain: 1.0,
                    sampleRate: 16_000,
                    fadeDurationMs: 0
                )
            }
        }

        #expect(monoOutput == [0, 0, 1, 2])
    }

    @Test("Upmixes 1-channel mono input to 2-channel stereo output")
    func monoToStereoUpmix() {
        let monoInput: [Float] = [0.25, -0.5, 0.75]
        var stereoOutput = [Float](repeating: 0, count: 6)
        var delayLine = DelayLine(maxFrames: 64, channelCount: 2)
        var ramper = GainRamper(initialGain: 1.0)

        _ = monoInput.withUnsafeBufferPointer { inPtr in
            stereoOutput.withUnsafeMutableBufferPointer { outPtr in
                AudioBufferMixer.processInterleaved(
                    input: inPtr.baseAddress!,
                    inByteSize: inPtr.count * MemoryLayout<Float>.size,
                    inChannels: 1,
                    output: outPtr.baseAddress!,
                    outByteSize: outPtr.count * MemoryLayout<Float>.size,
                    outChannels: 2,
                    delayLine: &delayLine,
                    delayFrames: 0,
                    ramper: &ramper,
                    targetGain: 1.0,
                    sampleRate: 48_000,
                    fadeDurationMs: 0
                )
            }
        }

        #expect(stereoOutput == [0.25, 0.25, -0.5, -0.5, 0.75, 0.75])
    }

    @Test("Clears nonzero output buffer when input has zero complete frames")
    func clearsOutputOnZeroInputFrames() {
        let emptyInput: [Float] = [0.9] // Only 1 float for 2-channel stereo = 0 complete frames
        var monoOutput: [Float] = [0.5, 0.5, 0.5, 0.5]
        var delayLine = DelayLine(maxFrames: 64, channelCount: 2)
        var ramper = GainRamper(initialGain: 1.0)

        let peak = emptyInput.withUnsafeBufferPointer { inPtr in
            monoOutput.withUnsafeMutableBufferPointer { outPtr in
                AudioBufferMixer.processInterleaved(
                    input: inPtr.baseAddress!,
                    inByteSize: inPtr.count * MemoryLayout<Float>.size,
                    inChannels: 2,
                    output: outPtr.baseAddress!,
                    outByteSize: outPtr.count * MemoryLayout<Float>.size,
                    outChannels: 1,
                    delayLine: &delayLine,
                    delayFrames: 0,
                    ramper: &ramper,
                    targetGain: 1.0,
                    sampleRate: 16_000,
                    fadeDurationMs: 0
                )
            }
        }

        #expect(peak == 0)
        #expect(monoOutput == [0, 0, 0, 0])
    }
}
