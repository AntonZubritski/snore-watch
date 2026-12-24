import SnoreCore
import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: NightStore
    @EnvironmentObject private var recorder: NightRecorder
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            List {
                if recorder.isRecording { recordingSection } else { setupSection }
                if let text = recorder.message ?? store.error {
                    Text(text).foregroundStyle(.orange)
                }
                if !recorder.isRecording { nightsSection }
            }
            .navigationTitle("Храп")
        }
        .onChange(of: phase, initial: true) { _, new in
            if new == .active { recorder.appBecameActive() }
        }
    }

    private var setupSection: some View {
        Section {
            Picker("Микрофон", selection: $recorder.selectedID) {
                Text("Не выбран").tag(String?.none)
                ForEach(recorder.inputs) { input in
                    Text(input.name).tag(Optional(input.id))
                }
                if let id = recorder.selectedID, !recorder.inputs.contains(where: { $0.id == id }) {
                    Text("Не подключён").tag(Optional(id))
                }
            }
            Button("Обновить список") { recorder.refreshInputs() }
            Button {
                Task { await recorder.start() }
            } label: {
                Text(recorder.isStarting ? "Подключаюсь…" : "Начать ночь").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(recorder.isStarting)
        } footer: {
            Text("Поставьте iPhone на зарядку, полностью зарядите часы. Экран можно выключить, но приложение не закрывайте.")
        }
    }

    private var recordingSection: some View {
        Section("Идёт запись") {
            if let start = recorder.startedAt {
                LabeledContent("Время") { Text(start, style: .timer).monospacedDigit() }
            }
            LabeledContent("Микрофон", value: recorder.currentInput)
            if !recorder.onPreferredInput {
                Text("Часы не подключены. Пишу с другого микрофона.").foregroundStyle(.orange)
            }
            ProgressView(value: Double(min(max(recorder.level + 60, 0), 60)), total: 60) {
                Text("Уровень звука")
            }
            Button("Закончить", role: .destructive) { recorder.stop() }
        }
    }

    private var nightsSection: some View {
        Section("Ночи") {
            if store.nights.isEmpty {
                Text("Пока нет записей").foregroundStyle(.secondary)
            }
            ForEach(store.nights) { night in
                NavigationLink {
                    NightView(id: night.id)
                } label: {
                    VStack(alignment: .leading) {
                        Text(night.startedAt, format: .dateTime.day().month().hour().minute())
                        Text("Записано \(formatted(night.recordedSeconds))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { store.nights[$0] }.forEach(store.delete)
            }
        }
    }
}

func formatted(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    if total >= 3600 { return "\(total / 3600) ч \(total % 3600 / 60) мин" }
    if total >= 60 { return "\(total / 60) мин \(total % 60) с" }
    return "\(total) с"
}
