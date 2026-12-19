import AudioToolbox
import CoreAudio
import Foundation

enum VolumeError: Error, LocalizedError {
    case noOutputDevice
    case notSupported(String)
    case failed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .noOutputDevice:
            "This Mac has no sound output device."
        case .notSupported(let device):
            "The current output (\(device)) doesn’t allow volume control from the Mac. Use your TV or speaker remote."
        case .failed(let status):
            "Couldn’t change the volume (error \(status))."
        }
    }
}

/// Reads and changes the default output device's volume with Core Audio, and
/// reports changes made anywhere on the system.
final class VolumeController {
    static let step: Float = 1 / 16

    var onChange: (() -> Void)?

    private var observedDevice: AudioObjectID?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?
    private var muteListener: AudioObjectPropertyListenerBlock?

    init() {
        startObserving()
    }

    // MARK: Reading

    var defaultOutputDevice: AudioObjectID? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    var deviceName: String? {
        guard let device = defaultOutputDevice else { return nil }
        var address = Self.address(kAudioObjectPropertyName, scope: kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

    var volume: Double? {
        guard let device = defaultOutputDevice else { return nil }
        var address = Self.volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return Double(value)
    }

    var isMuted: Bool {
        guard let device = defaultOutputDevice else { return false }
        var address = Self.muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }

    var canSetVolume: Bool {
        guard let device = defaultOutputDevice else { return false }
        var address = Self.volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr else { return false }
        return settable.boolValue
    }

    // MARK: Changing

    func setVolume(_ level: Double) throws {
        let device = try settableDevice()
        var address = Self.volumeAddress
        var value = Float32(min(max(level, 0), 1))
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        guard status == noErr else { throw VolumeError.failed(status) }
        if value > 0, isMuted {
            try? setMuted(false)
        }
    }

    func step(up: Bool) throws {
        let current = volume ?? 0.5
        let next = current + Double(up ? Self.step : -Self.step)
        // Snap to the same 1/16 steps as the hardware keys.
        try setVolume((next * 16).rounded() / 16)
    }

    func setMuted(_ muted: Bool) throws {
        guard let device = defaultOutputDevice else { throw VolumeError.noOutputDevice }
        var address = Self.muteAddress
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr,
              settable.boolValue else {
            throw VolumeError.notSupported(deviceName ?? "this device")
        }
        var value: UInt32 = muted ? 1 : 0
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        guard status == noErr else { throw VolumeError.failed(status) }
    }

    func toggleMute() throws {
        try setMuted(!isMuted)
    }

    private func settableDevice() throws -> AudioObjectID {
        guard let device = defaultOutputDevice else { throw VolumeError.noOutputDevice }
        guard canSetVolume else { throw VolumeError.notSupported(deviceName ?? "this device") }
        return device
    }

    // MARK: Observation

    private func startObserving() {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        let listener: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.observeCurrentDevice()
                self?.onChange?()
            }
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        deviceListener = listener
        observeCurrentDevice()
    }

    private func observeCurrentDevice() {
        if let device = observedDevice {
            if let volumeListener {
                var address = Self.volumeAddress
                AudioObjectRemovePropertyListenerBlock(device, &address, .main, volumeListener)
            }
            if let muteListener {
                var address = Self.muteAddress
                AudioObjectRemovePropertyListenerBlock(device, &address, .main, muteListener)
            }
        }

        observedDevice = defaultOutputDevice
        guard let device = observedDevice else { return }

        let listener: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.onChange?()
            }
        }
        var volumeAddress = Self.volumeAddress
        if AudioObjectHasProperty(device, &volumeAddress) {
            AudioObjectAddPropertyListenerBlock(device, &volumeAddress, .main, listener)
            volumeListener = listener
        }
        var muteAddress = Self.muteAddress
        if AudioObjectHasProperty(device, &muteAddress) {
            AudioObjectAddPropertyListenerBlock(device, &muteAddress, .main, listener)
            muteListener = listener
        }
    }

    private static var volumeAddress: AudioObjectPropertyAddress {
        address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    }

    private static var muteAddress: AudioObjectPropertyAddress {
        address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
    }

    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
