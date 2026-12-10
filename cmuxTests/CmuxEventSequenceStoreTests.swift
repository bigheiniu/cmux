import XCTest

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

final class CmuxEventSequenceStoreTests: XCTestCase {
    func testDurablePublishDoesNotPersistSequenceForEveryEvent() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-event-sequence-lease-\(UUID().uuidString)", isDirectory: true)
        let logURL = directory.appendingPathComponent("events.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }

        let bus = CmuxEventBus(retainedEventLimit: 4, eventLogURL: logURL)
        await bus.waitUntilRestored()

        bus.publish(name: "one", category: "test", source: "test")
        bus.flushEventLogForTesting()
        let sequenceURL = logURL.appendingPathExtension("seq")
        let firstHighWater = try XCTUnwrap(Int64(String(contentsOf: sequenceURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertGreaterThan(firstHighWater, Int64(1))

        bus.publish(name: "two", category: "test", source: "test")
        bus.flushEventLogForTesting()
        let secondHighWater = try XCTUnwrap(Int64(String(contentsOf: sequenceURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual(secondHighWater, firstHighWater)
    }

    func testDuplicateReplayRebasesAbovePersistedHighWater() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-event-sequence-rebase-\(UUID().uuidString)", isDirectory: true)
        let logURL = directory.appendingPathComponent("events.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }

        let first: [String: Any] = ["type": "event", "seq": 1, "name": "first"]
        let duplicate: [String: Any] = ["type": "event", "seq": 1, "name": "duplicate"]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lines = try [first, duplicate].map { try XCTUnwrap(CmuxEventBus.encodeLine($0)) }.joined(separator: "\n") + "\n"
        try lines.write(to: logURL, atomically: true, encoding: .utf8)
        try "100\n".write(to: logURL.appendingPathExtension("seq"), atomically: true, encoding: .utf8)

        let bus = CmuxEventBus(retainedEventLimit: 4, eventLogURL: logURL)
        await bus.waitUntilRestored()
        let replay = bus.subscribe(afterSequence: 0, names: [], categories: [])
        defer { bus.unsubscribe(replay.subscription) }

        XCTAssertEqual(replay.replay.compactMap { CmuxEventBus.int64($0["seq"]) }, [1, 101])
    }

    func testDuplicateReplayPreservesFollowingUniqueSequence() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-event-sequence-rebase-order-\(UUID().uuidString)", isDirectory: true)
        let logURL = directory.appendingPathComponent("events.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }

        let records: [[String: Any]] = [
            ["type": "event", "seq": 1, "name": "first"],
            ["type": "event", "seq": 1, "name": "duplicate"],
            ["type": "event", "seq": 2, "name": "unique"]
        ]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lines = try records.map { try XCTUnwrap(CmuxEventBus.encodeLine($0)) }.joined(separator: "\n") + "\n"
        try lines.write(to: logURL, atomically: true, encoding: .utf8)

        let bus = CmuxEventBus(retainedEventLimit: 4, eventLogURL: logURL)
        await bus.waitUntilRestored()
        let replay = bus.subscribe(afterSequence: 0, names: [], categories: [])
        defer { bus.unsubscribe(replay.subscription) }

        let sequencesByName: [String: Int64] = Dictionary(uniqueKeysWithValues: replay.replay.compactMap { event in
            guard let name = event["name"] as? String else { return nil }
            guard let sequence = CmuxEventBus.int64(event["seq"]) else { return nil }
            return (name, sequence)
        })
        XCTAssertEqual(sequencesByName["first"], Int64(1))
        XCTAssertEqual(sequencesByName["unique"], Int64(2))
        XCTAssertEqual(sequencesByName["duplicate"], Int64(3))
    }

    func testSequenceStoresSharingFileLeaseUniqueRanges() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-event-sequence-shared-\(UUID().uuidString)", isDirectory: true)
        let logURL = directory.appendingPathComponent("events.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }

        let firstStore = CmuxEventSequenceStore(eventLogURL: logURL, blockSize: 8)
        let secondStore = CmuxEventSequenceStore(eventLogURL: logURL, blockSize: 8)
        var values: [Int64] = []

        for _ in 0..<64 {
            values.append(try XCTUnwrap(firstStore.allocate()))
            values.append(try XCTUnwrap(secondStore.allocate()))
        }

        XCTAssertEqual(values.count, 128)
        XCTAssertEqual(Set(values).count, values.count)
    }

    /// Another process (a unit-test host's resetForTesting) deleted the shared
    /// sidecar while this process was running; its next lease restarted at 1, so
    /// a reconnecting subscriber replayed hours of retained events above its cursor.
    func testLeaseNeverGoesBackwardWhenTheSidecarIsDeleted() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-event-sequence-deleted-\(UUID().uuidString)", isDirectory: true)
        let logURL = directory.appendingPathComponent("events.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = CmuxEventSequenceStore(eventLogURL: logURL, blockSize: 2)
        var last: Int64 = 0
        for _ in 0..<5 {
            last = try XCTUnwrap(store.allocate())
        }
        try FileManager.default.removeItem(at: logURL.appendingPathExtension("seq"))
        for _ in 0..<4 {
            let next = try XCTUnwrap(store.allocate())
            XCTAssertGreaterThan(next, last)
            last = next
        }
    }

    func testBusNeverIssuesASequenceBelowOneItHasRetained() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cmux-event-sequence-bus-floor-\(UUID().uuidString)", isDirectory: true)
        let logURL = directory.appendingPathComponent("events.jsonl")
        defer { try? FileManager.default.removeItem(at: directory) }

        let bus = CmuxEventBus(retainedEventLimit: 64, eventLogURL: logURL)
        await bus.waitUntilRestored()
        for _ in 0..<3 {
            bus.publish(name: "before", category: "test", source: "test")
        }
        bus.flushEventLogForTesting()
        let before = bus.latestSequence
        try FileManager.default.removeItem(at: logURL.appendingPathExtension("seq"))
        for _ in 0..<300 {  // more than one default lease
            bus.publish(name: "after", category: "test", source: "test")
        }
        bus.flushEventLogForTesting()
        let afterSequences = bus.retainedSnapshot()
            .filter { ($0["name"] as? String) == "after" }
            .compactMap { CmuxEventBus.int64($0["seq"]) }
        XCTAssertEqual(afterSequences.count, 64)
        XCTAssertTrue(afterSequences.allSatisfy { $0 > before })
    }

    func testTestProcessesNeverUseTheUsersEventLog() {
        let home = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cmuxterm", isDirectory: true).standardizedFileURL.path
        let url = CmuxEventBus.defaultEventLogURL().standardizedFileURL.path
        XCTAssertFalse(url.hasPrefix(home + "/"), url)
        XCTAssertEqual(
            CmuxEventBus.defaultEventLogURL(environment: ["CMUX_EVENT_LOG_PATH": "/tmp/x/events.jsonl"]).path,
            "/tmp/x/events.jsonl"
        )
        XCTAssertEqual(
            CmuxEventBus.defaultEventLogURL(environment: [:]).standardizedFileURL.path,
            home + "/events.jsonl"
        )
        XCTAssertTrue(CmuxEventBus.isUserEventLog(CmuxEventBus.defaultEventLogURL(environment: [:])))
    }
}
