import Foundation

/// Pre-allocated, lock-free audio ring buffer for lookahead playback delay.
/// Delays Zoom's audio by `delayMs` (e.g. 150-250 ms) so Zoom's Speaker View focus switch
/// happens *before* the teacher's first syllable reaches your headphones.
public struct DelayLine: Sendable {
    private var buffer: [Float]
    private var writeFrame: Int = 0
    public let maxFrames: Int
    public let channelCount: Int

    public init(maxFrames: Int, channelCount: Int) {
        self.maxFrames = max(1, maxFrames)
        self.channelCount = max(1, channelCount)
        self.buffer = [Float](repeating: 0, count: self.maxFrames * self.channelCount)
    }

    public mutating func reset() {
        for i in buffer.indices {
            buffer[i] = 0
        }
        writeFrame = 0
    }

    /// Delays interleaved Float32 samples by `delayFrames` (clamped to `0..<maxFrames`).
    /// Safe for in-place (`input == output`) or separate buffers, with zero allocations.
    public mutating func processInterleaved(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        frameCount: Int,
        channels: Int,
        delayFrames: Int
    ) {
        let clampedDelay = max(0, min(maxFrames - 1, delayFrames))
        let chCount = min(channels, channelCount)
        guard frameCount > 0, chCount > 0 else { return }

        if clampedDelay == 0 {
            // Keep recording into the ring buffer so re-enabling lookahead never replays stale audio.
            for frame in 0..<frameCount {
                let inBase = frame * channels
                let writeBase = writeFrame * channelCount
                for ch in 0..<chCount {
                    buffer[writeBase + ch] = input[inBase + ch]
                }
                writeFrame += 1
                if writeFrame >= maxFrames { writeFrame = 0 }
            }
            if UnsafeRawPointer(input) != UnsafeRawPointer(output) {
                output.update(from: input, count: frameCount * channels)
            }
            return
        }

        for frame in 0..<frameCount {
            let inBase = frame * channels
            let writeBase = writeFrame * channelCount
            for ch in 0..<chCount {
                buffer[writeBase + ch] = input[inBase + ch]
            }

            var readFrame = writeFrame - clampedDelay
            if readFrame < 0 { readFrame += maxFrames }
            let readBase = readFrame * channelCount
            for ch in 0..<chCount {
                output[inBase + ch] = buffer[readBase + ch]
            }
            // Pass through any extra channels beyond our ring buffer capacity.
            if channels > chCount {
                for ch in chCount..<channels {
                    output[inBase + ch] = input[inBase + ch]
                }
            }

            writeFrame += 1
            if writeFrame >= maxFrames { writeFrame = 0 }
        }
    }

    /// Delays a single planar channel `channelIndex` by `delayFrames` without advancing `writeFrame`
    /// until `advanceWriteFrame(by:)` is called (so all planar channels share the same write pointer).
    public mutating func processPlanarChannel(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        frameCount: Int,
        channelIndex: Int,
        delayFrames: Int
    ) {
        let clampedDelay = max(0, min(maxFrames - 1, delayFrames))
        guard frameCount > 0, channelIndex >= 0, channelIndex < channelCount else { return }

        if clampedDelay == 0 {
            var w = writeFrame
            for frame in 0..<frameCount {
                buffer[w * channelCount + channelIndex] = input[frame]
                w += 1
                if w >= maxFrames { w = 0 }
            }
            if UnsafeRawPointer(input) != UnsafeRawPointer(output) {
                output.update(from: input, count: frameCount)
            }
            return
        }

        var w = writeFrame
        for frame in 0..<frameCount {
            buffer[w * channelCount + channelIndex] = input[frame]
            var r = w - clampedDelay
            if r < 0 { r += maxFrames }
            output[frame] = buffer[r * channelCount + channelIndex]
            w += 1
            if w >= maxFrames { w = 0 }
        }
    }

    public mutating func advanceWriteFrame(by frameCount: Int) {
        guard frameCount > 0 else { return }
        writeFrame = (writeFrame + frameCount) % maxFrames
    }
}
