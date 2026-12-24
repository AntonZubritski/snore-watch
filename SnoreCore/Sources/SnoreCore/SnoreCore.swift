import Foundation

/// Одно окно распознавания: секунды от начала фрагмента и уверенность 0...1.
public struct SnoreWindow: Codable, Equatable {
    public var start: Double
    public var duration: Double
    public var confidence: Double
    public init(start: Double, duration: Double, confidence: Double) {
        self.start = start
        self.duration = duration
        self.confidence = confidence
    }
}

/// Непрерывный кусок записи с одного микрофона.
public struct Segment: Codable, Identifiable, Equatable {
    public var id: UUID
    public var fileName: String
    public var startedAt: Date
    public var duration: Double
    public var inputName: String
    /// false, если часы отключились и писал другой микрофон.
    public var isPreferredInput: Bool
    /// nil, пока фрагмент не разобран.
    public var windows: [SnoreWindow]?
    public var unreadable: Bool

    public init(id: UUID = UUID(), fileName: String, startedAt: Date, duration: Double,
                inputName: String, isPreferredInput: Bool,
                windows: [SnoreWindow]? = nil, unreadable: Bool = false) {
        self.id = id
        self.fileName = fileName
        self.startedAt = startedAt
        self.duration = duration
        self.inputName = inputName
        self.isPreferredInput = isPreferredInput
        self.windows = windows
        self.unreadable = unreadable
    }
}

public struct Episode: Identifiable, Equatable {
    public var start: Date
    public var end: Date
    public var peakConfidence: Double
    public var id: Date { start }
    public var duration: Double { end.timeIntervalSince(start) }
}

public struct Bucket: Identifiable, Equatable {
    public var start: Date
    public var snoreSeconds: Double
    public var id: Date { start }
}

public struct Night: Codable, Identifiable, Equatable {
    public var id: UUID
    public var startedAt: Date
    public var segments: [Segment]

    public init(id: UUID = UUID(), startedAt: Date, segments: [Segment] = []) {
        self.id = id
        self.startedAt = startedAt
        self.segments = segments
    }

    public var recordedSeconds: Double { segments.reduce(0) { $0 + $1.duration } }
    public var otherInputSeconds: Double {
        segments.filter { !$0.isPreferredInput }.reduce(0) { $0 + $1.duration }
    }
    public var pendingCount: Int { segments.filter { $0.windows == nil && !$0.unreadable }.count }
    public var unreadableCount: Int { segments.filter(\.unreadable).count }
    public var endedAt: Date {
        segments.map { $0.startedAt.addingTimeInterval($0.duration) }.max() ?? startedAt
    }

    /// Окна с уверенностью не ниже порога; пересекающиеся слиты, секунды не считаются дважды.
    public func snoreIntervals(threshold: Double) -> [Episode] {
        let hits = segments.flatMap { segment in
            (segment.windows ?? []).filter { $0.confidence >= threshold }.map { window in
                Episode(start: segment.startedAt.addingTimeInterval(window.start),
                        end: segment.startedAt.addingTimeInterval(window.start + window.duration),
                        peakConfidence: window.confidence)
            }
        }
        return Self.merge(hits, gap: 0)
    }

    /// Эпизоды: всхрапы с паузами до maxGap секунд считаются одним эпизодом.
    public func episodes(threshold: Double, maxGap: Double = 20, minDuration: Double = 5) -> [Episode] {
        Self.merge(snoreIntervals(threshold: threshold), gap: maxGap)
            .filter { $0.duration >= minDuration }
    }

    public func snoreSeconds(threshold: Double) -> Double {
        snoreIntervals(threshold: threshold).reduce(0) { $0 + $1.duration }
    }

    /// Секунды храпа по равным отрезкам от начала ночи.
    public func buckets(threshold: Double, size: Double = 600) -> [Bucket] {
        let total = endedAt.timeIntervalSince(startedAt)
        guard total > 0, size > 0 else { return [] }
        var result = (0..<Int((total / size).rounded(.up))).map {
            Bucket(start: startedAt.addingTimeInterval(Double($0) * size), snoreSeconds: 0)
        }
        for interval in snoreIntervals(threshold: threshold) {
            var from = max(0, interval.start.timeIntervalSince(startedAt))
            let to = min(total, interval.end.timeIntervalSince(startedAt))
            while from < to {
                let index = Int(from / size)
                guard index < result.count else { break }
                let edge = min(to, Double(index + 1) * size)
                result[index].snoreSeconds += edge - from
                from = edge
            }
        }
        return result
    }

    /// Фрагмент и секунда внутри него для заданного момента.
    public func locate(_ date: Date) -> (segment: Segment, offset: Double)? {
        for segment in segments {
            let offset = date.timeIntervalSince(segment.startedAt)
            if offset >= 0, offset < segment.duration { return (segment, offset) }
        }
        return nil
    }

    private static func merge(_ items: [Episode], gap: Double) -> [Episode] {
        var result: [Episode] = []
        for item in items.sorted(by: { $0.start < $1.start }) {
            if var last = result.last, item.start.timeIntervalSince(last.end) <= gap {
                last.end = max(last.end, item.end)
                last.peakConfidence = max(last.peakConfidence, item.peakConfidence)
                result[result.count - 1] = last
            } else {
                result.append(item)
            }
        }
        return result
    }
}
