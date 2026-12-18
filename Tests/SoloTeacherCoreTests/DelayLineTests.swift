import Testing
@testable import SoloTeacherCore

@Suite("DelayLine")
struct DelayLineTests {
    @Test("Delays interleaved stereo signal by exact number of frames")
    func interleavedDelay() {
        var delay = DelayLine(maxFrames: 16, channelCount: 2)
        // 6 stereo frames: (1,10), (2,20), (3,30), (4,40), (5,50), (6,60)
        let input: [Float] = [1, 10, 2, 20, 3, 30, 4, 40, 5, 50, 6, 60]
        var output = [Float](repeating: -1, count: input.count)

        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                delay.processInterleaved(
                    input: inPtr.baseAddress!,
                    output: outPtr.baseAddress!,
                    frameCount: 6,
                    channels: 2,
                    delayFrames: 2
                )
            }
        }

        // First 2 frames are silence (0, 0), followed by frames 1..4
        #expect(output == [0, 0, 0, 0, 1, 10, 2, 20, 3, 30, 4, 40])
    }

    @Test("0 delay passes audio through unchanged")
    func zeroDelayPassthrough() {
        var delay = DelayLine(maxFrames: 16, channelCount: 2)
        let input: [Float] = [0.25, -0.25, 0.5, -0.5]
        var output = [Float](repeating: 0, count: input.count)

        input.withUnsafeBufferPointer { inPtr in
            output.withUnsafeMutableBufferPointer { outPtr in
                delay.processInterleaved(
                    input: inPtr.baseAddress!,
                    output: outPtr.baseAddress!,
                    frameCount: 2,
                    channels: 2,
                    delayFrames: 0
                )
            }
        }

        #expect(output == input)
    }
}
