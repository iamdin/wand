import XCTest
@testable import WandCore

final class HCIStreamTests: XCTestCase {
    func testStartedRequiresFirstNonemptyPacketAndIsNotRepeated() {
        let h = StreamHarness()
        h.queue.sync {
            h.stream.start()
            h.stream.start()
            XCTAssertEqual(h.connections.count, 1)
            XCTAssertTrue(h.events.isEmpty)
            h.connections[0].emit(.packet(Data()))
            XCTAssertTrue(h.events.isEmpty)
            h.connections[0].emit(.packet(Data([1])))
            h.connections[0].emit(.packet(Data([2])))
            XCTAssertEqual(h.events, ["started", "packet", "packet"])
            h.runJob(after: 10)
            XCTAssertEqual(h.events, ["started", "packet", "packet"])
            h.stream.stop()
        }
    }

    func testFailureRetriesOnceAndIgnoresOldConnectionCallbacks() {
        let h = StreamHarness()
        h.queue.sync {
            h.stream.start()
            let old = h.connections[0]
            old.emit(.failed("interrupted"))
            old.emit(.failed("cancelled"))
            XCTAssertTrue(old.cancelled)
            XCTAssertEqual(h.events, ["failed"])
            XCTAssertEqual(h.jobs.filter { $0.delay == 1 }.count, 1)
            h.runJob(after: 1)
            XCTAssertEqual(h.connections.count, 2)
            old.emit(.packet(Data([1])))
            old.emit(.failed("late reply"))
            XCTAssertEqual(h.events, ["failed"])
            h.connections[1].emit(.packet(Data([2])))
            XCTAssertEqual(h.events, ["failed", "started", "packet"])
            h.stream.stop()
        }
    }

    func testBackoffIsCappedAndResetsOnlyAfterData() {
        let h = StreamHarness()
        h.queue.sync {
            h.stream.start()
            for delay: TimeInterval in [1, 2, 4, 8, 16, 30, 30] {
                h.connections.last!.emit(.failed("unavailable"))
                XCTAssertEqual(h.jobs.last?.delay, delay)
                h.runJob(after: delay)
            }
            h.connections.last!.emit(.packet(Data([1])))
            h.connections.last!.emit(.failed("interrupted"))
            XCTAssertEqual(h.jobs.last?.delay, 1)
            h.stream.stop()
        }
    }

    func testStopCancelsRetryAndAllowsExplicitRestart() {
        let h = StreamHarness()
        h.queue.sync {
            h.stream.start()
            h.connections[0].emit(.failed("invalid"))
            h.stream.stop()
            h.runJob(after: 1)
            h.runJob(after: 10)
            XCTAssertEqual(h.connections.count, 1)
            h.stream.start()
            XCTAssertEqual(h.connections.count, 2)
            h.connections[0].emit(.packet(Data([1])))
            XCTAssertEqual(h.events, ["failed"])
            h.connections[1].emit(.packet(Data([2])))
            XCTAssertEqual(h.events, ["failed", "started", "packet"])
            h.stream.stop()
            XCTAssertTrue(h.connections[1].cancelled)
        }
    }

    func testSilentStartupTimesOutAndRetries() {
        let h = StreamHarness()
        h.queue.sync {
            h.stream.start()
            h.runJob(after: 10)
            XCTAssertEqual(h.events, ["failed"])
            XCTAssertTrue(h.connections[0].cancelled)
            h.runJob(after: 1)
            XCTAssertEqual(h.connections.count, 2)
            h.stream.stop()
        }
    }

    func testHandlerCanStopOnStartedWithoutReceivingPacket() {
        let queue = DispatchQueue(label: "test.hci.stop")
        let connection = FakePacketConnection()
        var events: [String] = []
        var stream: HCIStream!
        stream = HCIStream(queue: queue, makeConnection: { connection }, schedule: { _, _ in }) { event in
            switch event {
            case .started: events.append("started"); stream.stop()
            case .packet: events.append("packet")
            case .failed: events.append("failed")
            }
        }
        queue.sync {
            stream.start()
            connection.emit(.packet(Data([1])))
            XCTAssertEqual(events, ["started"])
            XCTAssertTrue(connection.cancelled)
        }
        stream = nil
    }
}

private final class FakePacketConnection: HCIPacketConnection {
    var receive: ((HCIPacketEvent) -> Void)?
    var cancelled = false
    func start(_ receive: @escaping (HCIPacketEvent) -> Void) { self.receive = receive }
    func cancel() { cancelled = true }
    // Intentionally allow late callbacks after cancel to test generation checks.
    func emit(_ event: HCIPacketEvent) { receive?(event) }
}

private final class StreamHarness {
    let queue = DispatchQueue(label: "test.hci")
    var connections: [FakePacketConnection] = []
    var jobs: [(delay: TimeInterval, work: () -> Void)] = []
    var events: [String] = []
    lazy var stream = HCIStream(queue: queue, makeConnection: { [unowned self] in
        let connection = FakePacketConnection()
        connections.append(connection)
        return connection
    }, schedule: { [unowned self] delay, work in
        jobs.append((delay, work))
    }) { [unowned self] event in
        switch event {
        case .started: events.append("started")
        case .packet: events.append("packet")
        case .failed: events.append("failed")
        }
    }

    func runJob(after delay: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        guard let index = jobs.firstIndex(where: { $0.delay == delay }) else {
            return XCTFail("missing scheduled job at \(delay)s", file: file, line: line)
        }
        jobs.remove(at: index).work()
    }
}
