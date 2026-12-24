import Combine
import AVFoundation
import SnoreCore

struct MicInput: Identifiable, Hashable {
    let id: String
    let name: String
    let isBluetooth: Bool
}

/// Пишет ночь пятиминутными файлами: при сбое теряется не больше одного.
/// Если часы отключились, пишет с доступного микрофона и возвращается к часам.
@MainActor
final class NightRecorder: ObservableObject {
    @Published private(set) var inputs: [MicInput] = []
    @Published var selectedID: String? {
        didSet { UserDefaults.standard.set(selectedID, forKey: "inputID") }
    }
    @Published private(set) var isRecording = false
    @Published private(set) var isStarting = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var currentInput = ""
    @Published private(set) var onPreferredInput = true
    @Published private(set) var level: Float = -160
    @Published var message: String?

    private let store: NightStore
    private let session = AVAudioSession.sharedInstance()
    private let segmentLength: Double = 300
    private var night: Night?
    private var recorder: AVAudioRecorder?
    private var segment: Segment?
    private var segmentInputID: String?
    private var timer: Timer?
    private var routeTask: Task<Void, Never>?
    private var interrupted = false
    private var lastRetry = Date.distantPast
    private var observers: [NSObjectProtocol] = []

    init(store: NightStore) {
        self.store = store
        selectedID = UserDefaults.standard.string(forKey: "inputID")
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.routeChanged() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in
                self?.interruption(began: raw == AVAudioSession.InterruptionType.began.rawValue)
            }
        })
    }

    func refreshInputs() {
        if !isRecording {
            do { try configure() } catch { message = error.localizedDescription }
        }
        inputs = (session.availableInputs ?? []).map {
            MicInput(id: $0.uid, name: $0.portName, isBluetooth: $0.portType == .bluetoothHFP)
        }
        if selectedID == nil { selectedID = inputs.first(where: \.isBluetooth)?.id }
    }

    func start() async {
        guard !isRecording, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        message = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            message = "Разрешите доступ к микрофону в Настройках iPhone."
            return
        }
        refreshInputs()
        guard let selectedID else {
            message = "Выберите микрофон часов."
            return
        }
        do {
            try configure()
            try session.setActive(true)
            // Bluetooth-каналу нужно время, чтобы открыться.
            for _ in 0..<10 {
                try selectPreferred()
                if session.currentRoute.inputs.first?.uid == selectedID { break }
                try await Task.sleep(for: .milliseconds(500))
            }
            guard session.currentRoute.inputs.first?.uid == selectedID else {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                message = "Выбранный микрофон не отвечает. Проверьте Bluetooth и попробуйте снова."
                return
            }
            let now = Date()
            night = Night(startedAt: now)
            try beginSegment()
            startedAt = now
            interrupted = false
            isRecording = true
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } catch {
            recorder?.stop()
            recorder = nil
            segment = nil
            night = nil
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            message = "Запись не началась: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        timer?.invalidate()
        timer = nil
        routeTask?.cancel()
        endSegment()
        night = nil
        startedAt = nil
        level = -160
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// После звонка система не всегда сообщает, что микрофон снова свободен.
    func appBecameActive() {
        if isRecording, recorder?.isRecording != true {
            interrupted = false
            lastRetry = .distantPast
            tick()
        } else if !isRecording {
            refreshInputs()
        }
    }

    // MARK: - Private

    private func configure() throws {
        try session.setCategory(.record, mode: .default, options: [.allowBluetooth])
    }

    private func selectPreferred() throws {
        guard let port = session.availableInputs?.first(where: { $0.uid == selectedID }),
              session.currentRoute.inputs.first?.uid != port.uid else { return }
        try session.setPreferredInput(port)
    }

    private func beginSegment() throws {
        let input = session.currentRoute.inputs.first
        let name = "\(UUID().uuidString).m4a"
        let recorder = try AVAudioRecorder(url: store.audioURL(name), settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000
        ])
        recorder.isMeteringEnabled = true
        guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
        self.recorder = recorder
        segmentInputID = input?.uid
        currentInput = input?.portName ?? "Неизвестный микрофон"
        onPreferredInput = input?.uid == selectedID
        segment = Segment(fileName: name, startedAt: Date(), duration: 0,
                          inputName: currentInput, isPreferredInput: onPreferredInput)
    }

    private func endSegment() {
        guard let recorder, var finished = segment else { return }
        // После прерывания currentTime равен нулю, поэтому длину берём из файла.
        recorder.stop()
        self.recorder = nil
        segment = nil
        let url = store.audioURL(finished.fileName)
        if let file = try? AVAudioFile(forReading: url), file.length > 0 {
            finished.duration = Double(file.length) / file.processingFormat.sampleRate
        } else {
            finished.unreadable = true
        }
        night?.segments.append(finished)
        if let night { store.save(night) }
    }

    private func tick() {
        guard isRecording, !interrupted else { return }
        if let recorder, recorder.isRecording {
            recorder.updateMeters()
            level = recorder.averagePower(forChannel: 0)
            if recorder.currentTime >= segmentLength { restartSegment() }
        } else if Date().timeIntervalSince(lastRetry) >= 5 {
            restartSegment()
        }
    }

    private func restartSegment() {
        lastRetry = Date()
        endSegment()
        do {
            try session.setActive(true)
            try? selectPreferred()
            try beginSegment()
            message = nil
        } catch {
            message = "Запись прервалась, пробую снова: \(error.localizedDescription)"
        }
    }

    private func routeChanged() {
        guard isRecording else {
            if !isStarting {
                inputs = (session.availableInputs ?? []).map {
                    MicInput(id: $0.uid, name: $0.portName, isBluetooth: $0.portType == .bluetoothHFP)
                }
            }
            return
        }
        // Переключение приходит серией уведомлений: ждём, пока маршрут успокоится.
        routeTask?.cancel()
        routeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self, self.isRecording, !self.interrupted else { return }
            try? self.selectPreferred()
            if self.session.currentRoute.inputs.first?.uid != self.segmentInputID {
                self.restartSegment()
            }
        }
    }

    private func interruption(began: Bool) {
        guard isRecording else { return }
        interrupted = began
        if began {
            endSegment()
            message = "Запись на паузе: микрофон занял звонок или другое приложение."
        } else {
            restartSegment()
        }
    }
}
