import AVFoundation
import CoreAudio
import Foundation

/// Captures a physical microphone explicitly, independent of the system default
/// input: a DJI wireless microphone receiver while one is plugged in, otherwise
/// the Mac's built-in microphone. This prevents a connected Bluetooth headset or
/// the MiRemoteV virtual device from becoming the idle passthrough source.
///
/// The device is read with a CoreAudio IOProc, the same way
/// StableVirtualAudioOutput writes MiRemoteV 2ch. AVCaptureSession, used
/// before, ran a CoreMediaIO conversion graph that cost about 1.6% of a core
/// while idle.
final class BuiltInMicrophoneCapture {
    enum State: Equatable {
        case idle
        case requestingPermission
        case running(deviceName: String)
        case permissionDenied
        case deviceUnavailable
        case failed(message: String)

        var statusText: String {
            switch self {
            case .idle:
                return "电脑麦克风尚未启动"
            case .requestingPermission:
                return "正在请求电脑麦克风权限"
            case let .running(deviceName):
                return "电脑语音：\(deviceName) → MiRemoteV 2ch"
            case .permissionDenied:
                return "未授权电脑麦克风；遥控器语音仍可使用"
            case .deviceUnavailable:
                return "未找到 MacBook 内置麦克风"
            case let .failed(message):
                return "电脑麦克风启动失败：\(message)"
            }
        }
    }

    /// Called on the CoreAudio IO thread with one IO cycle of mono samples and
    /// the device's sample rate. The buffer is only valid during the call;
    /// handlers must not block.
    var onSamples: ((UnsafeBufferPointer<Float>, Double) -> Void)?
    var onStateChange: ((State) -> Void)?

    private static let builtInMicrophoneUID = "BuiltInMicrophoneDevice"
    private static let wirelessMicReceiverName = "Wireless Mic Rx"
    /// A receiver that delivers nothing but zeros this long has no transmitter
    /// linked (switched off, out of range, flat battery), so passthrough falls
    /// back to the next microphone until the receiver has sound again.
    static let receiverSilenceSeconds: Double = 2
    /// Consecutive IO cycles with sound (about 50 ms at 512 frames) before a
    /// silent receiver counts as live again, so a lone glitch does not.
    static let receiverSignalCycles = 5

    private let queue = DispatchQueue(
        label: "com.mivibe.remote.builtin-microphone",
        qos: .userInteractive
    )
    private var startRequested = false

    // Owned by `queue`.
    private var deviceID: AudioDeviceID?
    private var ioProcID: AudioDeviceIOProcID?
    private var devicesListener: AudioObjectPropertyListenerBlock?
    private var sampleRateListener: AudioObjectPropertyListenerBlock?
    /// A receiver passed over for silence, watched by `monitorProcID`.
    private var silentReceiverID: AudioDeviceID?
    private var monitorProcID: AudioDeviceIOProcID?

    // Only touched on the IO thread (reset on `queue` while it is stopped).
    private var downmixScratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: 4_096)
    private var silence = SilenceDetector(limitFrames: 0)
    // Only touched on the monitor's IO thread (reset on `queue` likewise).
    private var monitorSignalReported = false
    private var monitorSignalCycles = 0

    private(set) var state: State = .idle {
        didSet {
            guard state != oldValue else { return }
            DispatchQueue.main.async { [weak self, state] in
                self?.onStateChange?(state)
            }
        }
    }

    deinit {
        // No other reference exists any more, so no queue hop is needed (and a
        // sync onto `queue` could deadlock if the last release happened there).
        removeDevicesListener()
        stopMonitor()
        stopDevice()
        downmixScratch.deallocate()
    }

    func start() {
        guard !startRequested else { return }
        startRequested = true
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            state = .requestingPermission
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.configureAndStart()
                } else {
                    self.state = .permissionDenied
                }
            }
        default:
            state = .permissionDenied
        }
    }

    func stop() {
        startRequested = false
        queue.async { [weak self] in
            guard let self else { return }
            self.removeDevicesListener()
            self.stopMonitor()
            self.stopDevice()
            self.state = .idle
        }
    }

    func retry() {
        guard !queue.sync(execute: { ioProcID != nil }) else { return }
        startRequested = false
        start()
    }

    private func configureAndStart() {
        queue.async { [weak self] in
            guard let self, self.startRequested else { return }
            self.addDevicesListener()
            guard self.ioProcID == nil else { return }
            self.startDevice()
        }
    }

    // MARK: - Device (on `queue`)

    /// Starts the best microphone that will start, trying them in priority order.
    private func startDevice() {
        let candidates = candidates(in: CoreAudioDeviceCatalog.inputDevices())
        guard !candidates.isEmpty else {
            state = .deviceUnavailable
            AppLogger.shared.write("AUDIO BUILTIN_CAPTURE failed reason=device_unavailable")
            return
        }
        // Only a device with something to fall back to is watched for silence.
        for (index, device) in candidates.enumerated()
            where start(device, watchForSilence: index < candidates.count - 1) {
            return
        }
    }

    /// The priority list without a receiver that was passed over for silence.
    private func candidates(in inputDevices: [AudioDeviceInfo]) -> [AudioDeviceInfo] {
        Self.microphoneCandidates(in: inputDevices).filter { $0.id != silentReceiverID }
    }

    /// On failure sets `state`, logs, and returns false.
    private func start(_ device: AudioDeviceInfo, watchForSilence: Bool) -> Bool {
        guard let format = CoreAudioDeviceCatalog.inputStreamFormat(for: device.id),
              Self.isSupported(format)
        else {
            state = .failed(message: "麦克风格式不受支持")
            AppLogger.shared.write("AUDIO BUILTIN_CAPTURE failed reason=unsupported_format device=\(device.name)")
            return false
        }

        let sampleRate = format.mSampleRate
        let id = device.id
        silence = SilenceDetector(
            limitFrames: watchForSilence ? Int(sampleRate * Self.receiverSilenceSeconds) : 0
        )
        var procID: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcIDWithBlock(
            &procID,
            device.id,
            nil
        ) { [weak self] _, inputData, _, _, _ in
            self?.deliver(inputData, sampleRate: sampleRate, deviceID: id)
        }
        guard createStatus == noErr, let procID else {
            state = .failed(message: "无法建立采集通道")
            AppLogger.shared.write(
                "AUDIO BUILTIN_CAPTURE failed reason=create_ioproc error=\(createStatus) device=\(device.name)"
            )
            return false
        }
        let startStatus = AudioDeviceStart(device.id, procID)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(device.id, procID)
            state = .failed(message: "采集会话未运行")
            AppLogger.shared.write(
                "AUDIO BUILTIN_CAPTURE failed reason=start_device error=\(startStatus) device=\(device.name)"
            )
            return false
        }

        deviceID = device.id
        ioProcID = procID
        addSampleRateListener(deviceID: device.id)
        state = .running(deviceName: device.name)
        AppLogger.shared.write(
            "AUDIO BUILTIN_CAPTURE started device=\(device.name) " +
                "rate=\(Int(sampleRate)) channels=\(format.mChannelsPerFrame)"
        )
        return true
    }

    private func stopDevice() {
        guard let deviceID, let ioProcID else { return }
        removeSampleRateListener(deviceID: deviceID)
        AudioDeviceStop(deviceID, ioProcID)
        AudioDeviceDestroyIOProcID(deviceID, ioProcID)
        self.deviceID = nil
        self.ioProcID = nil
    }

    /// The device list changed: move to the best microphone now present, so a
    /// receiver that is plugged in takes over and one that goes away hands back
    /// to the built-in microphone.
    private func reconcileDevices() {
        guard startRequested else { return }
        let inputDevices = CoreAudioDeviceCatalog.inputDevices()
        if let silentReceiverID, !inputDevices.contains(where: { $0.id == silentReceiverID }) {
            stopMonitor()
        }
        if let deviceID {
            guard candidates(in: inputDevices).first?.id != deviceID else { return }
            let reason = inputDevices.contains { $0.id == deviceID } ? "better_device" : "device_removed"
            stopDevice()
            AppLogger.shared.write("AUDIO BUILTIN_CAPTURE stopped reason=\(reason)")
            startDevice()
            return
        }
        switch state {
        case .deviceUnavailable, .failed:
            startDevice()
        default:
            break
        }
    }

    /// The receiver delivered only zeros for `receiverSilenceSeconds`: capture
    /// the next microphone, and watch the receiver until it has sound again.
    private func receiverWentSilent(_ id: AudioDeviceID) {
        guard startRequested, deviceID == id else { return }
        stopDevice()
        silentReceiverID = id
        AppLogger.shared.write("AUDIO BUILTIN_CAPTURE stopped reason=receiver_silent")
        startDevice()
        startMonitor(id)
    }

    /// The silent receiver delivered sound: go back to it.
    private func receiverSignalReturned(_ id: AudioDeviceID) {
        guard startRequested, silentReceiverID == id else { return }
        stopMonitor()
        AppLogger.shared.write("AUDIO BUILTIN_CAPTURE receiver_signal_returned")
        reconcileDevices()
    }

    /// If the monitor cannot start, the receiver stays passed over until it
    /// is unplugged.
    private func startMonitor(_ id: AudioDeviceID) {
        monitorSignalReported = false
        monitorSignalCycles = 0
        var procID: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, id, nil) {
            [weak self] _, inputData, _, _, _ in
            self?.watch(inputData, deviceID: id)
        }
        guard createStatus == noErr, let procID else {
            AppLogger.shared.write("AUDIO BUILTIN_CAPTURE monitor_failed reason=create_ioproc error=\(createStatus)")
            return
        }
        let startStatus = AudioDeviceStart(id, procID)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(id, procID)
            AppLogger.shared.write("AUDIO BUILTIN_CAPTURE monitor_failed reason=start_device error=\(startStatus)")
            return
        }
        monitorProcID = procID
    }

    /// Stops watching the silent receiver and lets it be a candidate again.
    private func stopMonitor() {
        if let silentReceiverID, let monitorProcID {
            AudioDeviceStop(silentReceiverID, monitorProcID)
            AudioDeviceDestroyIOProcID(silentReceiverID, monitorProcID)
        }
        monitorProcID = nil
        silentReceiverID = nil
    }

    /// Another app changed the microphone's sample rate. The IOProc reports
    /// the rate it was started with, so start it again.
    private func restartForNewSampleRate() {
        guard startRequested, ioProcID != nil else { return }
        stopDevice()
        AppLogger.shared.write("AUDIO BUILTIN_CAPTURE restarting reason=sample_rate_change")
        startDevice()
    }

    private func addDevicesListener() {
        guard devicesListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.reconcileDevices()
        }
        var address = Self.address(kAudioHardwarePropertyDevices)
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, queue, listener
        ) == noErr {
            devicesListener = listener
        }
    }

    private func removeDevicesListener() {
        guard let listener = devicesListener else { return }
        var address = Self.address(kAudioHardwarePropertyDevices)
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, queue, listener
        )
        devicesListener = nil
    }

    private func addSampleRateListener(deviceID: AudioDeviceID) {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.restartForNewSampleRate()
        }
        var address = Self.address(kAudioDevicePropertyNominalSampleRate)
        if AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, listener) == noErr {
            sampleRateListener = listener
        }
    }

    private func removeSampleRateListener(deviceID: AudioDeviceID) {
        guard let listener = sampleRateListener else { return }
        var address = Self.address(kAudioDevicePropertyNominalSampleRate)
        AudioObjectRemovePropertyListenerBlock(deviceID, &address, queue, listener)
        sampleRateListener = nil
    }

    // MARK: - IO thread

    private func deliver(
        _ inputData: UnsafePointer<AudioBufferList>,
        sampleRate: Double,
        deviceID: AudioDeviceID
    ) {
        guard let onSamples else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: inputData)
        )
        guard let mono = Self.monoSamples(buffers, scratch: &downmixScratch) else { return }
        // Judged on the raw channels, as `watch` does: a downmix can cancel out.
        if silence.isWatching,
           silence.feed(frames: mono.count, hasSignal: Self.hasSignal(buffers)) {
            queue.async { [weak self] in self?.receiverWentSilent(deviceID) }
        }
        onSamples(mono, sampleRate)
    }

    private func watch(_ inputData: UnsafePointer<AudioBufferList>, deviceID: AudioDeviceID) {
        guard !monitorSignalReported else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        monitorSignalCycles = Self.hasSignal(buffers) ? monitorSignalCycles + 1 : 0
        guard monitorSignalCycles >= Self.receiverSignalCycles else { return }
        monitorSignalReported = true
        queue.async { [weak self] in self?.receiverSignalReturned(deviceID) }
    }

    // MARK: - Pure helpers

    /// Passthrough sources, best first: a DJI wireless microphone receiver
    /// (matched by name or UID), then the built-in microphone.
    static func microphoneCandidates(in inputDevices: [AudioDeviceInfo]) -> [AudioDeviceInfo] {
        let receiver = inputDevices.first {
            $0.name.localizedCaseInsensitiveContains(wirelessMicReceiverName) ||
                $0.uid.localizedCaseInsensitiveContains(wirelessMicReceiverName)
        }
        return [receiver, builtInMicrophone(in: inputDevices)].compactMap { $0 }
    }

    /// True if any sample of any buffer is a non-zero number (NaN is not).
    static func hasSignal(_ buffers: UnsafeMutableAudioBufferListPointer) -> Bool {
        buffers.contains { buffer in
            guard let data = buffer.mData else { return false }
            return UnsafeBufferPointer(
                start: data.assumingMemoryBound(to: Float.self),
                count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            ).contains { $0.magnitude > 0 }
        }
    }

    static func builtInMicrophone(in inputDevices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        inputDevices.first { $0.uid == builtInMicrophoneUID } ?? inputDevices.first {
            $0.name.localizedCaseInsensitiveContains("MacBook")
        }
    }

    static func isSupported(_ format: AudioStreamBasicDescription) -> Bool {
        format.mFormatID == kAudioFormatLinearPCM &&
            format.mBitsPerChannel == 32 &&
            format.mFormatFlags & kAudioFormatFlagIsFloat != 0 &&
            format.mSampleRate > 0
    }

    /// One IO cycle as mono samples. A single mono buffer is returned as is,
    /// without copying; otherwise every channel of every buffer is averaged per
    /// frame into `scratch`, which grows if it is too small.
    static func monoSamples(
        _ buffers: UnsafeMutableAudioBufferListPointer,
        scratch: inout UnsafeMutableBufferPointer<Float>
    ) -> UnsafeBufferPointer<Float>? {
        guard let first = buffers.first, let firstData = first.mData else { return nil }
        let frameCount = Int(first.mDataByteSize) /
            MemoryLayout<Float>.size /
            max(1, Int(first.mNumberChannels))
        guard frameCount > 0 else { return nil }
        if buffers.count == 1, first.mNumberChannels <= 1 {
            return UnsafeBufferPointer(
                start: firstData.assumingMemoryBound(to: Float.self),
                count: frameCount
            )
        }

        if scratch.count < frameCount {
            scratch.deallocate()
            scratch = .allocate(capacity: frameCount)
        }
        let mono = UnsafeMutableBufferPointer(rebasing: scratch[0..<frameCount])
        mono.update(repeating: 0)
        var channelTotal = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let channels = max(1, Int(buffer.mNumberChannels))
            let values = data.assumingMemoryBound(to: Float.self)
            let frames = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels)
            for frame in 0..<frames {
                for channel in 0..<channels {
                    mono[frame] += values[frame * channels + channel]
                }
            }
            channelTotal += channels
        }
        guard channelTotal > 0 else { return nil }
        let divisor = Float(channelTotal)
        for frame in 0..<frameCount {
            mono[frame] /= divisor
        }
        return UnsafeBufferPointer(mono)
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}

/// Counts a run of IO cycles whose samples are all exactly zero. A real
/// microphone always has a noise floor, so only a source with nothing behind
/// it (such as a receiver with no transmitter linked) delivers digital silence.
struct SilenceDetector {
    /// Frames of digital silence that count as silent; 0 turns it off.
    let limitFrames: Int
    private(set) var silentFrames = 0
    private(set) var tripped = false

    init(limitFrames: Int) {
        self.limitFrames = limitFrames
    }

    var isWatching: Bool { limitFrames > 0 && !tripped }

    /// True exactly once: on the cycle where the run of silence reaches the limit.
    mutating func feed(frames: Int, hasSignal: Bool) -> Bool {
        guard isWatching else { return false }
        guard !hasSignal else {
            silentFrames = 0
            return false
        }
        silentFrames += frames
        tripped = silentFrames >= limitFrames
        return tripped
    }
}
