import Foundation
import Speech
import AVFoundation

/// Speaking instead of typing, for the main chat's box on the Mac and the iPhone (the iPhone project uses this same
/// file). Apple's own speech recognition, on the device when it can be. What you say goes into the box as you say it,
/// so you can check it before you send. It stops when you tap again, after 2 s of quiet, or after a minute.
/// The first time, macOS / iOS ask for the microphone and for speech recognition.
@MainActor
final class VoiceInput: ObservableObject {
    static let shared = VoiceInput()
    /// Which box is listening ("" when none).
    @Published private(set) var owner = ""
    /// Why it can't listen, in words for you.
    @Published var problem: String?
    /// Read by the Mac's call check: our own listening is not a call.
    nonisolated(unsafe) static var isListening = false

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var quiet: Task<Void, Never>?, cap: Task<Void, Never>?
    private var base = "", write: ((String) -> Void)?

    func listening(_ id: String) -> Bool { owner == id }

    /// Tap the mic: start listening for box `id`, or stop if it already is. `text` is what's in the box now; what
    /// you say goes after it.
    func toggle(_ id: String, text: String, write: @escaping (String) -> Void) {
        if owner == id { stop(); return }
        stop()
        problem = nil
        Task {
            guard await Self.allowed() else {
                #if os(macOS)
                problem = "Gremlets can't hear you. Turn on Microphone and Speech Recognition for Gremlets in System Settings → Privacy & Security."
                #else
                problem = "Gremlets can't hear you. Turn on Microphone and Speech Recognition in Settings → Gremlets."
                #endif
                return
            }
            start(id, text: text, write: write)
        }
    }

    private func start(_ id: String, text: String, write: @escaping (String) -> Void) {
        guard let r = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(), r.isAvailable else {
            problem = "Speech recognition isn't available right now. Check the internet connection, or type it."
            return
        }
        #if os(iOS)
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.record, mode: .measurement, options: .duckOthers)
            try s.setActive(true, options: .notifyOthersOnDeactivation)
        } catch { problem = "The microphone is busy."; return }
        #endif
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if r.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { problem = "No microphone found."; end(); return }
        Self.tap(input, format, req)
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); problem = "The microphone wouldn't start."; end(); return }

        recognizer = r; request = req; owner = id; Self.isListening = true
        base = text.trimmingCharacters(in: .whitespacesAndNewlines); self.write = write
        task = r.recognitionTask(with: req) { [weak self] result, error in
            let said = result?.bestTranscription.formattedString, final = result?.isFinal ?? false, failed = error != nil
            Task { @MainActor in self?.heard(said, final: final || failed, request: req) }
        }
        cap = Task { [weak self] in try? await Task.sleep(for: .seconds(60)); self?.stop() }
    }

    private func heard(_ said: String?, final: Bool, request req: SFSpeechAudioBufferRecognitionRequest) {
        guard req === request else { return }
        if let said, !said.isEmpty {
            write?(Self.join(base, said))
            quiet?.cancel()
            quiet = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.stop()
            }
        }
        if final { stop() }
    }

    /// Stop listening; what was heard stays in the box.
    func stop() {
        guard request != nil || owner != "" else { return }
        quiet?.cancel(); cap?.cancel()
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        end()
    }

    private func end() {
        request = nil; task = nil; recognizer = nil; write = nil
        owner = ""; Self.isListening = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// What was in the box, then what you said.
    nonisolated static func join(_ base: String, _ said: String) -> String {
        base.isEmpty ? said : base + " " + said
    }

    /// Off the main actor: the tap runs on the audio thread.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ req: SFSpeechAudioBufferRecognitionRequest) {
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in req.append(buf) }
    }

    /// Asks for speech recognition and the microphone the first time; after that, says what was chosen.
    private nonisolated static func allowed() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: c.resume(returning: true)
            case .notDetermined: SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            default: c.resume(returning: false)
            }
        }
        guard speech else { return false }
        #if os(macOS)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #else
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        default: return false
        }
        #endif
    }
}
