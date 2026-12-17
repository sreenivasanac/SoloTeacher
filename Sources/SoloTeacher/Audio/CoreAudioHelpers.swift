import CoreAudio
import Foundation

enum CoreAudioError: LocalizedError {
    case osStatus(OSStatus, String)
    case noOutputDevice
    case tapUIDUnavailable

    var errorDescription: String? {
        switch self {
        case .osStatus(let status, let context):
            return "\(context) (CoreAudio OSStatus \(status))"
        case .noOutputDevice:
            return "No default audio output device found."
        case .tapUIDUnavailable:
            return "Could not read UID for the CoreAudio process tap."
        }
    }
}

struct AudioProcessInfo: Sendable, Equatable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
}

nonisolated enum CoreAudioHelpers {
    static let systemObjectID = AudioObjectID(kAudioObjectSystemObject)

    static func defaultOutputDeviceID() throws -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(systemObjectID, &address, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            throw CoreAudioError.noOutputDevice
        }
        return deviceID
    }

    static func deviceUID(_ deviceID: AudioDeviceID) -> String? {
        stringProperty(
            objectID: deviceID,
            selector: kAudioDevicePropertyDeviceUID
        )
    }

    static func deviceName(_ deviceID: AudioDeviceID) -> String? {
        stringProperty(
            objectID: deviceID,
            selector: kAudioObjectPropertyName
        )
    }

    static func nominalSampleRate(_ deviceID: AudioDeviceID) -> Double {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 48_000
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        return (status == noErr && rate > 0) ? rate : 48_000
    }

    static func inputStreamCount(_ deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr else {
            return 0
        }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    static func stringProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        guard status == noErr, let cfString = value?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }

    static func audioProcesses() -> [AudioProcessInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObjectID, &address, 0, nil, &size) == noErr,
              size > 0
        else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objectIDs = Array(repeating: AudioObjectID(kAudioObjectUnknown), count: count)
        guard AudioObjectGetPropertyData(systemObjectID, &address, 0, nil, &size, &objectIDs) == noErr else {
            return []
        }

        return objectIDs.compactMap { objID in
            guard objID != kAudioObjectUnknown else { return nil }
            let bundleID = stringProperty(objectID: objID, selector: kAudioProcessPropertyBundleID) ?? ""
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(objID, &pidAddr, 0, nil, &pidSize, &pid)

            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(objID, &runAddr, 0, nil, &runSize, &running)

            return AudioProcessInfo(
                objectID: objID,
                pid: pid,
                bundleID: bundleID,
                isRunningOutput: running != 0
            )
        }
    }

    static func zoomProcessObjectIDs(bundlePrefixes: [String]) -> [AudioObjectID] {
        let all = audioProcesses()
        return all.compactMap { proc in
            let matchesPrefix = bundlePrefixes.contains { prefix in
                proc.bundleID.lowercased().hasPrefix(prefix.lowercased())
            }
            return matchesPrefix ? proc.objectID : nil
        }
    }
}
