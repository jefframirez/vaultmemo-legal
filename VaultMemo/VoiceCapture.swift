import AVFoundation
import Speech
import SwiftUI

@MainActor
final class VoiceCapture: ObservableObject {
    enum Phase { case idle, preparing, recording, finishing }
    @Published private(set) var phase = Phase.idle
    @Published var text: String {
        didSet {
            if text.isEmpty {
                defaults.removeObject(forKey: "pendingTranscript")
            } else {
                defaults.set(text, forKey: "pendingTranscript")
            }
        }
    }
    @Published var message: String?
    @Published var needsSettings = false

    private let defaults: UserDefaults
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var id = UUID()
    private var prefix = ""
    private var hasTap = false
    private var sessionActive = false
    private var finalization: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        text = defaults.string(forKey: "pendingTranscript") ?? ""
    }

    func start() async {
        guard phase == .idle else { return }
        phase = .preparing
        needsSettings = false
        message = nil
        id = UUID()
        let sessionID = id
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard id == sessionID else { return }
        guard speech == .authorized else {
            needsSettings = true
            fail("Allow speech recognition in Settings to transcribe a memo.")
            return
        }
        let mic = await AVAudioApplication.requestRecordPermission()
        guard id == sessionID else { return }
        guard mic else {
            needsSettings = true
            fail("Allow microphone access in Settings to record a memo.")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: .current),
              recognizer.supportsOnDeviceRecognition else {
            fail("On-device transcription is unavailable for this language on this device.")
            return
        }
        guard recognizer.isAvailable else {
            fail("Speech recognition is temporarily unavailable. Try Record again.")
            return
        }

        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            sessionActive = true
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                fail("No microphone input is available. Connect a microphone and try again.")
                return
            }
            let bufferRequest = SFSpeechAudioBufferRecognitionRequest()
            bufferRequest.requiresOnDeviceRecognition = true
            bufferRequest.shouldReportPartialResults = true
            bufferRequest.addsPunctuation = true
            bufferRequest.taskHint = .dictation
            request = bufferRequest
            prefix = text.trimmingCharacters(in: .whitespacesAndNewlines)
            recognition = recognizer.recognitionTask(with: bufferRequest,
                resultHandler: handler(for: sessionID))
            Self.attachTap(input, format: format, request: bufferRequest)
            hasTap = true
            engine.prepare()
            try engine.start()
            phase = .recording
        } catch {
            fail(error.localizedDescription)
        }
    }

    // AVAudioEngine invokes its tap on an audio thread.
    private nonisolated static func attachTap(_ node: AVAudioInputNode, format: AVAudioFormat,
                                               request: SFSpeechAudioBufferRecognitionRequest) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private nonisolated func handler(for sessionID: UUID)
        -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { [weak self] result, error in
            let words = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true
            let problem = error?.localizedDescription
            DispatchQueue.main.async {
                guard let self, self.id == sessionID else { return }
                if let words, !words.isEmpty {
                    self.text = [self.prefix, words].filter { !$0.isEmpty }.joined(separator: "\n")
                }
                if finished || problem != nil {
                    if let problem, self.phase != .finishing || self.text.isEmpty {
                        self.message = problem
                    }
                    self.releaseSession()
                }
            }
        }
    }

    func stop() {
        guard phase == .recording else { return }
        phase = .finishing
        stopInput()
        request?.endAudio()
        // Allow Speech to deliver trailing words. Keep the last partial if it stalls.
        finalization = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            releaseSession()
        }
    }

    func interrupt() {
        if phase == .recording { stop() }
        if phase == .preparing { releaseSession() }
    }

    private func stopInput() {
        if engine.isRunning { engine.stop() }
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
    }

    private func fail(_ description: String) {
        message = description
        releaseSession()
    }

    private func releaseSession() {
        id = UUID()
        finalization?.cancel()
        finalization = nil
        stopInput()
        recognition?.cancel()
        recognition = nil
        request = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
        phase = .idle
    }
}
