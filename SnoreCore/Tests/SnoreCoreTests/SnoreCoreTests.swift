import XCTest
@testable import SnoreCore

final class SnoreCoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func night(_ windows: [SnoreWindow], duration: Double = 1200) -> Night {
        Night(startedAt: t0, segments: [
            Segment(fileName: "a.m4a", startedAt: t0, duration: duration,
                    inputName: "Watch", isPreferredInput: true, windows: windows)
        ])
    }

    func testOverlappingWindowsAreNotCountedTwice() {
        let n = night([.init(start: 0, duration: 3, confidence: 0.9),
                       .init(start: 1.5, duration: 3, confidence: 0.8)])
        XCTAssertEqual(n.snoreSeconds(threshold: 0.5), 4.5, accuracy: 0.001)
    }

    func testThresholdFiltersWindows() {
        let n = night([.init(start: 0, duration: 3, confidence: 0.4)])
        XCTAssertEqual(n.snoreSeconds(threshold: 0.5), 0)
        XCTAssertEqual(n.snoreSeconds(threshold: 0.4), 3, accuracy: 0.001)
    }

    func testPausesJoinIntoEpisodesAndShortOnesDrop() {
        let n = night([.init(start: 0, duration: 3, confidence: 0.7),
                       .init(start: 10, duration: 3, confidence: 0.9),
                       .init(start: 100, duration: 3, confidence: 0.9)])
        let e = n.episodes(threshold: 0.5)
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].duration, 13, accuracy: 0.001)
        XCTAssertEqual(e[0].peakConfidence, 0.9)
    }

    func testBucketsSplitAtEdge() {
        let b = night([.init(start: 598, duration: 4, confidence: 1)]).buckets(threshold: 0.5)
        XCTAssertEqual(b.count, 2)
        XCTAssertEqual(b[0].snoreSeconds, 2, accuracy: 0.001)
        XCTAssertEqual(b[1].snoreSeconds, 2, accuracy: 0.001)
    }

    func testLocateAndGapsBetweenSegments() {
        var n = night([], duration: 100)
        n.segments.append(Segment(fileName: "b.m4a", startedAt: t0.addingTimeInterval(130),
                                  duration: 50, inputName: "iPhone", isPreferredInput: false))
        XCTAssertNil(n.locate(t0.addingTimeInterval(110)))
        XCTAssertEqual(n.locate(t0.addingTimeInterval(140))?.segment.fileName, "b.m4a")
        XCTAssertEqual(n.recordedSeconds, 150)
        XCTAssertEqual(n.otherInputSeconds, 50)
        XCTAssertEqual(n.pendingCount, 1)
    }

    func testEmptyNight() {
        let n = Night(startedAt: t0)
        XCTAssertTrue(n.buckets(threshold: 0.5).isEmpty)
        XCTAssertTrue(n.episodes(threshold: 0.5).isEmpty)
    }
}
