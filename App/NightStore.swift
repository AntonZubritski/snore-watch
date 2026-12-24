import Combine
import Foundation
import SnoreCore

/// Ночи и звук хранятся только на телефоне и не попадают в резервную копию iCloud.
@MainActor
final class NightStore: ObservableObject {
    @Published private(set) var nights: [Night] = []
    @Published var error: String?

    private let folder: URL

    init() {
        var url = URL.documentsDirectory.appending(path: "Nights", directoryHint: .isDirectory)
        folder = url
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            for file in files where file.pathExtension == "json" {
                do {
                    nights.append(try JSONDecoder().decode(Night.self, from: Data(contentsOf: file)))
                } catch {
                    self.error = "Не удалось прочитать \(file.lastPathComponent)"
                }
            }
            nights.sort { $0.startedAt > $1.startedAt }
        } catch {
            self.error = "Нет доступа к хранилищу: \(error.localizedDescription)"
        }
    }

    func audioURL(_ fileName: String) -> URL { folder.appending(path: fileName) }

    func save(_ night: Night) {
        if let index = nights.firstIndex(where: { $0.id == night.id }) {
            nights[index] = night
        } else {
            nights.insert(night, at: 0)
        }
        do {
            try JSONEncoder().encode(night)
                .write(to: folder.appending(path: "\(night.id).json"), options: .atomic)
        } catch {
            self.error = "Не удалось сохранить ночь: \(error.localizedDescription)"
        }
    }

    func delete(_ night: Night) {
        for segment in night.segments {
            try? FileManager.default.removeItem(at: audioURL(segment.fileName))
        }
        try? FileManager.default.removeItem(at: folder.appending(path: "\(night.id).json"))
        nights.removeAll { $0.id == night.id }
    }
}
