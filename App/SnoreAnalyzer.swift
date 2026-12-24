import Combine
import AVFoundation
import SnoreCore
import SoundAnalysis

/// Ищет храп в готовых файлах встроенным классификатором Apple.
/// Работает только на открытом экране: в фоне классификатор может завершаться ошибкой.
@MainActor
final class SnoreAnalyzer: ObservableObject {
    @Published private(set) var activeNight: UUID?
    @Published private(set) var progress = 0.0
    @Published var error: String?

    private let store: NightStore
    private var task: Task<Void, Never>?

    init(store: NightStore) { self.store = store }

    func analyze(_ id: UUID) {
        guard activeNight == nil,
              let saved = store.nights.first(where: { $0.id == id }), saved.pendingCount > 0 else { return }
        activeNight = id
        progress = 0
        error = nil
        task = Task {
            var night = saved
            defer { activeNight = nil }
            for index in night.segments.indices {
                if Task.isCancelled { return }
                let segment = night.segments[index]
                if segment.windows == nil, !segment.unreadable {
                    let url = store.audioURL(segment.fileName)
                    do {
                        night.segments[index].windows = try await Task.detached(priority: .userInitiated) {
                            try Self.classify(url)
                        }.value
                        // Ночь могли удалить, пока шёл разбор.
                        guard store.nights.contains(where: { $0.id == id }) else { return }
                        store.save(night)
                    } catch {
                        // Фрагмент остаётся неразобранным, его можно повторить.
                        self.error = "Разбор остановлен: \(error.localizedDescription)"
                        return
                    }
                }
                progress = Double(index + 1) / Double(night.segments.count)
            }
        }
    }

    func cancel() { task?.cancel() }

    nonisolated private static func classify(_ url: URL) throws -> [SnoreWindow] {
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.windowDuration = CMTime(seconds: 3, preferredTimescale: 48_000)
        request.overlapFactor = 0.5
        let analyzer = try SNAudioFileAnalyzer(url: url)
        let collector = Collector()
        try analyzer.add(request, withObserver: collector)
        analyzer.analyze()
        if let error = collector.error { throw error }
        return collector.windows
    }

    private final class Collector: NSObject, SNResultsObserving {
        var windows: [SnoreWindow] = []
        var error: Error?

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            windows.append(SnoreWindow(
                start: result.timeRange.start.seconds,
                duration: result.timeRange.duration.seconds,
                confidence: result.classification(forIdentifier: "snoring")?.confidence ?? 0))
        }

        func request(_ request: SNRequest, didFailWithError error: Error) { self.error = error }
    }
}
