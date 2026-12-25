import CoreAudio
import Foundation
import os
import SoloTeacherCore

/// Lock-free / non-blocking bridge between the UI thread and the real-time CoreAudio IOProc.
/// Uses `withLockIfAvailable` on the audio thread so the IOProc never blocks on UI writes.
nonisolated final class AudioGainBridge: Sendable {
    private struct State: Sendable {
        var targetGain: Float = 1.0
        var fadeDurationMs: Double = 90.0
        var lookaheadMs: Double = 200.0
        var lastPeakLevel: Float = 0.0
        var appliedGain: Float = 1.0
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func setTarget(gain: Float, fadeDurationMs: Double, lookaheadMs: Double) {
        lock.withLock { state in
            state.targetGain = max(0, min(1, gain))
            state.fadeDurationMs = max(0, min(500, fadeDurationMs))
            state.lookaheadMs = max(0, min(400, lookaheadMs))
        }
    }

    func snapshotForUI() -> (appliedGain: Float, peakLevel: Float) {
        lock.withLock { ($0.appliedGain, $0.lastPeakLevel) }
    }

    /// Called exclusively from the real-time CoreAudio IOProc thread. Never blocks.
    func readTargetNonBlocking(
        fallbackGain: Float,
        fallbackFadeMs: Double,
        fallbackLookaheadMs: Double
    ) -> (Float, Double, Double) {
        lock.withLockIfAvailable { ($0.targetGain, $0.fadeDurationMs, $0.lookaheadMs) }
            ?? (fallbackGain, fallbackFadeMs, fallbackLookaheadMs)
    }

    /// Called exclusively from the real-time CoreAudio IOProc thread. Never blocks.
    func reportTelemetryNonBlocking(appliedGain: Float, peakLevel: Float) {
        _ = lock.withLockIfAvailable { state in
            state.appliedGain = appliedGain
            state.lastPeakLevel = peakLevel
        }
    }
}

/// Captures Zoom Desktop's audio via macOS CoreAudio Process Tap (`mutedWhenTapped`)
/// and replays it to the user's current output device with smooth gain ramping.
///
/// If SoloTeacher stops or crashes, the private tap is automatically destroyed by macOS
/// and Zoom's normal audio output immediately resumes.
final class ZoomAudioTap {
    enum Status: Equatable, Sendable {
        case idle
        case waitingForZoomAudio
        case active(outputDeviceName: String, tappedProcessCount: Int)
        case failed(String)
    }

    let gainBridge = AudioGainBridge()

    private(set) var status: Status = .idle {
        didSet {
            if status != oldValue {
                onStatusChange?(status)
            }
        }
    }

    var onStatusChange: ((Status) -> Void)?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tappedProcessIDs: [AudioObjectID] = []
    private var currentOutputDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private var isMonitoring = false

    private let listenerQueue = DispatchQueue(label: "com.sreenivasanac.soloteacher.coreaudio-listeners")
    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?
    private var processListListenerBlock: AudioObjectPropertyListenerBlock?
    private var outputSampleRateListenerBlock: AudioObjectPropertyListenerBlock?
    private var observedOutputDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private var outputSampleRateListenerGeneration: UInt64 = 0

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        installHardwareListeners()
        refreshTapIfNeeded(forceRebuild: false)
    }

    func stopMonitoring() {
        isMonitoring = false
        removeHardwareListeners()
        teardownTap()
        status = .idle
    }

    func setTargetGain(_ gain: Float, fadeDurationMs: Double, lookaheadMs: Double) {
        gainBridge.setTarget(gain: gain, fadeDurationMs: fadeDurationMs, lookaheadMs: lookaheadMs)
    }

    func refreshTapIfNeeded(forceRebuild: Bool = false) {
        guard isMonitoring else { return }

        let zoomIDs = CoreAudioHelpers.zoomProcessObjectIDs(bundlePrefixes: AppConfig.zoomBundleIDPrefixes)
        guard !zoomIDs.isEmpty else {
            teardownTap()
            status = .waitingForZoomAudio
            return
        }

        let outputDeviceID: AudioDeviceID
        do {
            outputDeviceID = try CoreAudioHelpers.defaultOutputDeviceID()
        } catch {
            teardownTap()
            status = .failed(error.localizedDescription)
            return
        }

        let needsRebuild = forceRebuild
            || tapID == kAudioObjectUnknown
            || Set(zoomIDs) != Set(tappedProcessIDs)
            || outputDeviceID != currentOutputDeviceID

        guard needsRebuild else { return }

        teardownTap()

        do {
            try buildTap(processObjectIDs: zoomIDs, outputDeviceID: outputDeviceID)
            let deviceName = CoreAudioHelpers.deviceName(outputDeviceID) ?? "System Output"
            status = .active(outputDeviceName: deviceName, tappedProcessCount: zoomIDs.count)
        } catch {
            teardownTap()
            status = .failed(error.localizedDescription)
        }
    }

    private func buildTap(processObjectIDs: [AudioObjectID], outputDeviceID: AudioDeviceID) throws {
        guard let outputUID = CoreAudioHelpers.deviceUID(outputDeviceID) else {
            throw CoreAudioError.noOutputDevice
        }

        let tapDescription = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        tapDescription.uuid = UUID()
        tapDescription.name = "\(AppConfig.appName) Zoom Tap"
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .mutedWhenTapped

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &newTapID)
        guard tapStatus == noErr, newTapID != kAudioObjectUnknown else {
            throw CoreAudioError.osStatus(tapStatus, "AudioHardwareCreateProcessTap failed")
        }
        self.tapID = newTapID

        guard let tapUID = CoreAudioHelpers.stringProperty(objectID: newTapID, selector: kAudioTapPropertyUID) else {
            throw CoreAudioError.tapUIDUnavailable
        }

        let aggregateUID = "\(AppConfig.bundleIdentifier).agg.\(UUID().uuidString)"
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "\(AppConfig.appName) Aggregate",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var newAggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &newAggregateID)
        guard aggStatus == noErr, newAggregateID != kAudioObjectUnknown else {
            throw CoreAudioError.osStatus(aggStatus, "AudioHardwareCreateAggregateDevice failed")
        }
        self.aggregateID = newAggregateID

        let sampleRate = CoreAudioHelpers.nominalSampleRate(newAggregateID)
        let tapInputOffset = CoreAudioHelpers.inputStreamCount(outputDeviceID)
        let bridge = self.gainBridge
        let initialSnapshot = bridge.snapshotForUI()
        let audioState = RealtimeAudioState(
            ramper: GainRamper(initialGain: initialSnapshot.appliedGain),
            lastTargetGain: initialSnapshot.appliedGain,
            lastFadeMs: 90.0,
            lastLookaheadMs: 200.0,
            sampleRate: sampleRate,
            tapInputBufferOffset: tapInputOffset
        )

        var newIOProcID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&newIOProcID, newAggregateID, nil) {
            _, inInputData, _, outOutputData, _ in
            audioState.process(inInputData: inInputData, outOutputData: outOutputData, bridge: bridge)
        }
        guard ioStatus == noErr, let validIOProcID = newIOProcID else {
            throw CoreAudioError.osStatus(ioStatus, "AudioDeviceCreateIOProcIDWithBlock failed")
        }
        self.ioProcID = validIOProcID

        let startStatus = AudioDeviceStart(newAggregateID, validIOProcID)
        guard startStatus == noErr else {
            throw CoreAudioError.osStatus(startStatus, "AudioDeviceStart failed")
        }

        self.tappedProcessIDs = processObjectIDs
        self.currentOutputDeviceID = outputDeviceID
        installOutputSampleRateListener(on: outputDeviceID)
    }

    private func teardownTap() {
        removeOutputSampleRateListener()
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil

        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }

        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }

        tappedProcessIDs = []
        currentOutputDeviceID = AudioDeviceID(kAudioObjectUnknown)
    }

    private func installHardwareListeners() {
        var outputAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let outputBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshTapIfNeeded(forceRebuild: true)
            }
        }
        defaultOutputListenerBlock = outputBlock
        AudioObjectAddPropertyListenerBlock(CoreAudioHelpers.systemObjectID, &outputAddr, listenerQueue, outputBlock)

        var procAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let procBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshTapIfNeeded(forceRebuild: false)
            }
        }
        processListListenerBlock = procBlock
        AudioObjectAddPropertyListenerBlock(CoreAudioHelpers.systemObjectID, &procAddr, listenerQueue, procBlock)
    }

    private func installOutputSampleRateListener(on deviceID: AudioDeviceID) {
        removeOutputSampleRateListener()
        guard deviceID != kAudioObjectUnknown else { return }
        outputSampleRateListenerGeneration &+= 1
        let expectedGeneration = outputSampleRateListenerGeneration
        var rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.outputSampleRateListenerGeneration == expectedGeneration else { return }
                // Bluetooth headsets switch sample rate & channels (e.g. 48 kHz stereo <-> 16 kHz mono HFP).
                // Rebuild the aggregate device so sampleRate and stream formats stay in sync.
                self.refreshTapIfNeeded(forceRebuild: true)
            }
        }
        outputSampleRateListenerBlock = block
        observedOutputDeviceID = deviceID
        AudioObjectAddPropertyListenerBlock(deviceID, &rateAddr, listenerQueue, block)
    }

    private func removeOutputSampleRateListener() {
        outputSampleRateListenerGeneration &+= 1
        if let block = outputSampleRateListenerBlock, observedOutputDeviceID != kAudioObjectUnknown {
            var rateAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(observedOutputDeviceID, &rateAddr, listenerQueue, block)
        }
        outputSampleRateListenerBlock = nil
        observedOutputDeviceID = AudioDeviceID(kAudioObjectUnknown)
    }

    private func removeHardwareListeners() {
        removeOutputSampleRateListener()
        if let outputBlock = defaultOutputListenerBlock {
            var outputAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(CoreAudioHelpers.systemObjectID, &outputAddr, listenerQueue, outputBlock)
            defaultOutputListenerBlock = nil
        }

        if let procBlock = processListListenerBlock {
            var procAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(CoreAudioHelpers.systemObjectID, &procAddr, listenerQueue, procBlock)
            processListListenerBlock = nil
        }
    }

    deinit {
        if let ioProcID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
    }
}

/// Owned exclusively by the CoreAudio IOProc real-time thread (single-writer, single-reader).
nonisolated private final class RealtimeAudioState: @unchecked Sendable {
    var ramper: GainRamper
    var delayLine: DelayLine
    var lastTargetGain: Float
    var lastFadeMs: Double
    var lastLookaheadMs: Double
    let sampleRate: Double
    /// Number of input streams contributed by the output sub-device (e.g. a duplex USB headset's mic).
    /// The aggregate device appends the process tap stream after the sub-device's input streams.
    let tapInputBufferOffset: Int

    init(
        ramper: GainRamper,
        lastTargetGain: Float,
        lastFadeMs: Double,
        lastLookaheadMs: Double,
        sampleRate: Double,
        tapInputBufferOffset: Int
    ) {
        self.ramper = ramper
        // Pre-allocate 0.5 seconds of stereo ring buffer (zero real-time allocations).
        let maxDelayFrames = max(4096, Int(ceil(sampleRate * 0.5)))
        self.delayLine = DelayLine(maxFrames: maxDelayFrames, channelCount: 2)
        self.lastTargetGain = lastTargetGain
        self.lastFadeMs = lastFadeMs
        self.lastLookaheadMs = lastLookaheadMs
        self.sampleRate = sampleRate
        self.tapInputBufferOffset = max(0, tapInputBufferOffset)
    }

    func process(
        inInputData: UnsafePointer<AudioBufferList>,
        outOutputData: UnsafeMutablePointer<AudioBufferList>,
        bridge: AudioGainBridge
    ) {
        let (targetGain, fadeMs, lookaheadMs) = bridge.readTargetNonBlocking(
            fallbackGain: lastTargetGain,
            fallbackFadeMs: lastFadeMs,
            fallbackLookaheadMs: lastLookaheadMs
        )
        lastTargetGain = targetGain
        lastFadeMs = fadeMs
        lastLookaheadMs = lookaheadMs
        let delayFrames = Int(round((lookaheadMs / 1000.0) * sampleRate))

        let inputBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        let outputBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)

        let tapStart = min(tapInputBufferOffset, inputBuffers.count)
        let tapBufferCount = inputBuffers.count - tapStart
        guard tapBufferCount > 0, outputBuffers.count > 0 else {
            zeroOutput(outputBuffers)
            return
        }

        var peak: Float = 0

        if tapBufferCount == 1 && outputBuffers.count == 1 {
            // Interleaved tap -> interleaved output (handles stereo->stereo, stereo->mono Bluetooth HFP, mono->stereo).
            let inBuf = inputBuffers[tapStart]
            let outBuf = outputBuffers[0]
            guard let inRaw = inBuf.mData, let outRaw = outBuf.mData else {
                zeroOutput(outputBuffers)
                return
            }
            peak = AudioBufferMixer.processInterleaved(
                input: inRaw.assumingMemoryBound(to: Float.self),
                inByteSize: Int(inBuf.mDataByteSize),
                inChannels: max(1, Int(inBuf.mNumberChannels)),
                output: outRaw.assumingMemoryBound(to: Float.self),
                outByteSize: Int(outBuf.mDataByteSize),
                outChannels: max(1, Int(outBuf.mNumberChannels)),
                delayLine: &delayLine,
                delayFrames: delayFrames,
                ramper: &ramper,
                targetGain: targetGain,
                sampleRate: sampleRate,
                fadeDurationMs: fadeMs
            )
        } else if tapBufferCount == 1 && outputBuffers.count >= 2 && inputBuffers[tapStart].mNumberChannels >= 2 {
            // Interleaved stereo tap -> planar multi-buffer output (de-interleave with coherent gain ramp).
            let inBuf = inputBuffers[tapStart]
            guard let inRaw = inBuf.mData else {
                zeroOutput(outputBuffers)
                return
            }
            let inChannels = Int(inBuf.mNumberChannels)
            let inFrames = Int(inBuf.mDataByteSize) / (MemoryLayout<Float>.size * inChannels)
            let mappedOutputs = min(inChannels, outputBuffers.count)
            let inPtr = inRaw.assumingMemoryBound(to: Float.self)
            let startRamper = ramper
            var finalRamper = ramper
            var processedFrames = 0

            for ch in 0..<mappedOutputs {
                let outBuf = outputBuffers[ch]
                guard let outRaw = outBuf.mData else { continue }
                let outFrames = Int(outBuf.mDataByteSize) / MemoryLayout<Float>.size
                let frameCount = min(inFrames, outFrames)
                processedFrames = max(processedFrames, frameCount)
                let outPtr = outRaw.assumingMemoryBound(to: Float.self)
                // Copy de-interleaved channel into outPtr first, then delay + gain in-place.
                for frame in 0..<frameCount {
                    outPtr[frame] = inPtr[frame * inChannels + ch]
                }
                if ch < delayLine.channelCount {
                    delayLine.processPlanarChannel(
                        input: outPtr,
                        output: outPtr,
                        frameCount: frameCount,
                        channelIndex: ch,
                        delayFrames: delayFrames
                    )
                }
                var chRamper = startRamper
                let p = chRamper.processPlanar(
                    input: outPtr,
                    output: outPtr,
                    frameCount: frameCount,
                    targetGain: targetGain,
                    sampleRate: sampleRate,
                    fadeDurationMs: fadeMs
                )
                if p > peak { peak = p }
                finalRamper = chRamper
            }
            delayLine.advanceWriteFrame(by: processedFrames)
            ramper = finalRamper
            if outputBuffers.count > mappedOutputs {
                zeroOutput(outputBuffers, startingAt: mappedOutputs)
            }
        } else {
            // Planar tap -> planar output.
            let pairCount = min(tapBufferCount, outputBuffers.count)
            let startRamper = ramper
            var finalRamper = ramper
            var processedFrames = 0
            for index in 0..<pairCount {
                let inBuf = inputBuffers[tapStart + index]
                let outBuf = outputBuffers[index]
                guard let inRaw = inBuf.mData, let outRaw = outBuf.mData else { continue }
                let byteCount = min(Int(inBuf.mDataByteSize), Int(outBuf.mDataByteSize))
                let frameCount = byteCount / MemoryLayout<Float>.size
                processedFrames = max(processedFrames, frameCount)
                let inPtr = inRaw.assumingMemoryBound(to: Float.self)
                let outPtr = outRaw.assumingMemoryBound(to: Float.self)

                if index < delayLine.channelCount {
                    delayLine.processPlanarChannel(
                        input: inPtr,
                        output: outPtr,
                        frameCount: frameCount,
                        channelIndex: index,
                        delayFrames: delayFrames
                    )
                } else {
                    outPtr.update(from: inPtr, count: frameCount)
                }

                var channelRamper = startRamper
                let chPeak = channelRamper.processPlanar(
                    input: outPtr,
                    output: outPtr,
                    frameCount: frameCount,
                    targetGain: targetGain,
                    sampleRate: sampleRate,
                    fadeDurationMs: fadeMs
                )
                if chPeak > peak { peak = chPeak }
                finalRamper = channelRamper
            }
            delayLine.advanceWriteFrame(by: processedFrames)
            ramper = finalRamper
            if outputBuffers.count > pairCount {
                zeroOutput(outputBuffers, startingAt: pairCount)
            }
        }

        bridge.reportTelemetryNonBlocking(appliedGain: ramper.currentGain, peakLevel: peak)
    }

    private func zeroOutput(_ outputBuffers: UnsafeMutableAudioBufferListPointer, startingAt start: Int = 0) {
        guard start < outputBuffers.count else { return }
        for index in start..<outputBuffers.count {
            if let outRaw = outputBuffers[index].mData {
                memset(outRaw, 0, Int(outputBuffers[index].mDataByteSize))
            }
        }
    }
}
