import Charts
import SnoreCore
import SwiftUI
import UIKit

struct NightView: View {
    let id: UUID
    @EnvironmentObject private var store: NightStore
    @EnvironmentObject private var analyzer: SnoreAnalyzer
    @EnvironmentObject private var recorder: NightRecorder
    @StateObject private var player = ClipPlayer()
    @AppStorage("threshold") private var threshold = 0.5
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let night = store.nights.first(where: { $0.id == id }) {
                content(night)
            } else {
                ContentUnavailableView("Запись удалена", systemImage: "moon.zzz")
            }
        }
        .navigationTitle("Ночь")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase, initial: true) { _, new in
            if new == .active { analyzer.analyze(id) } else if new == .background { analyzer.cancel() }
        }
        .onChange(of: analyzer.activeNight, initial: true) { _, active in
            UIApplication.shared.isIdleTimerDisabled = active != nil
        }
        .onDisappear {
            analyzer.cancel()
            player.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    @ViewBuilder
    private func content(_ night: Night) -> some View {
        let episodes = night.episodes(threshold: threshold)
        let snore = night.snoreSeconds(threshold: threshold)
        List {
            if night.pendingCount > 0 {
                Section {
                    if analyzer.activeNight == id {
                        ProgressView(value: analyzer.progress) { Text("Ищу храп. Не закрывайте экран.") }
                    } else {
                        Button("Продолжить разбор") { analyzer.analyze(id) }
                    }
                    if let error = analyzer.error { Text(error).foregroundStyle(.orange) }
                }
            }
            Section("Итог") {
                LabeledContent("Записано", value: formatted(night.recordedSeconds))
                LabeledContent("Храп", value: formatted(snore))
                if night.recordedSeconds > 0 {
                    LabeledContent("Доля записи",
                                   value: (snore / night.recordedSeconds).formatted(.percent.precision(.fractionLength(0))))
                }
                LabeledContent("Эпизодов", value: "\(episodes.count)")
                if night.otherInputSeconds > 0 {
                    LabeledContent("Без микрофона часов", value: formatted(night.otherInputSeconds))
                }
                if night.unreadableCount > 0 {
                    LabeledContent("Повреждено фрагментов", value: "\(night.unreadableCount)")
                }
            }
            Section("Минуты храпа за каждые 10 минут") {
                Chart(night.buckets(threshold: threshold)) { bucket in
                    BarMark(x: .value("Время", bucket.start.addingTimeInterval(300)),
                            y: .value("Минуты", bucket.snoreSeconds / 60),
                            width: .fixed(5))
                }
                .chartXScale(domain: night.startedAt...max(night.endedAt, night.startedAt.addingTimeInterval(600)))
                .chartYScale(domain: 0...10)
                .frame(height: 200)
            }
            Section {
                Slider(value: $threshold, in: 0.2...0.9, step: 0.05) { Text("Порог") }
            } header: {
                Text("Порог уверенности: \(threshold.formatted(.percent.precision(.fractionLength(0))))")
            } footer: {
                Text("Ниже порог – больше находок и больше ошибок. Проверьте себя, послушав эпизоды.")
            }
            Section("Эпизоды") {
                if episodes.isEmpty { Text("Не найдены").foregroundStyle(.secondary) }
                ForEach(episodes) { episode in
                    Button {
                        player.toggle(episode, in: night, store: store)
                    } label: {
                        HStack {
                            Image(systemName: player.playing == episode.start ? "stop.fill" : "play.fill")
                            Text(episode.start, format: .dateTime.hour().minute().second())
                            Spacer()
                            Text(formatted(episode.duration)).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(recorder.isRecording)
                }
                if let error = player.error { Text(error).foregroundStyle(.orange) }
            }
            Section {
                Text("Это не медицинский прибор. Отсутствие находок не исключает апноэ.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
