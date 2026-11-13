@testable import CmuxMobileChief
import Darwin
import Foundation
import Testing

// TEMPORARY diagnostic (not for merge): why god's first Home window costs more under load.

private func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

final class DiagLoad: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var tasks: [Task<Int, Never>] = []
    init(wire: Data, count: Int, priority: TaskPriority, pool: Bool) {
        tasks = (0..<count).map { _ in
            Task.detached(priority: priority) { [self] in
                var parsed = 0
                while !self.isStopped {
                    if pool {
                        autoreleasepool { if (try? MacHomeReply(line: wire)) != nil { parsed += 1 } }
                    } else if (try? MacHomeReply(line: wire)) != nil { parsed += 1 }
                }
                return parsed
            }
        }
    }
    private var isStopped: Bool { lock.withLock { stopped } }
    func stop() async -> Int {
        lock.withLock { stopped = true }
        var total = 0
        for task in tasks { total += await task.value }
        return total
    }
}

@MainActor
@Suite("HomeListDiag", .serialized)
struct HomeListDiagTests {
    static func out(_ text: String) {
        print("DIAG \(text)")
        Issue.record("DIAG \(text)")
    }

    static func ms(_ d: Duration) -> Double { InstantPerfReport.ms(d) }
    static func med(_ v: [Double]) -> String { String(format: "%.3f", InstantPerfReport.median(v)) }
    static func p(_ v: [Double], _ q: Double) -> String {
        let s = v.sorted(); return String(format: "%.3f", s[min(s.count - 1, Int(Double(s.count) * q))])
    }

    static func screen(_ size: InstantPerfSize) throws -> Double {
        let wire = HomeInboxFixture.firstWindowWire(size)
        return ms(try ContinuousClock().measure { _ = MacHomeList(try MacHomeReply(line: wire).rows) })
    }

    /// Component times for one window: JSON only, rows from parsed dicts, dates, previews.
    static func parts(_ size: InstantPerfSize) throws -> [Double] {
        let wire = HomeInboxFixture.firstWindowWire(size)
        let clock = ContinuousClock()
        var obj: [String: Any] = [:]
        let tJSON = ms(try clock.measure { obj = try JSONSerialization.jsonObject(with: wire) as? [String: Any] ?? [:] })
        let rowsWire = (obj["data"] as? [String: Any])?["rows"] as? [[String: Any]] ?? []
        let tRows = ms(clock.measure { _ = rowsWire.compactMap(MacHomeRow.init(wire:)) })
        let stamps = rowsWire.map { $0["activity_at"] as? String }
        let tDates = ms(clock.measure { for s in stamps { _ = MacHomeRow.time(s) } })
        let previews = rowsWire.map { $0["preview"] as? String ?? "" }
        let tPreview = ms(clock.measure { for s in previews { _ = plainPreview(s) } })
        let tFail = ms(clock.measure { for s in previews { _ = ChiefTurnFailure.previewText(s) } })
        return [tJSON, tRows, tDates, tPreview, tFail]
    }

    static func shapes(_ size: InstantPerfSize) {
        let wire = HomeInboxFixture.firstWindowWire(size)
        let obj = (try? JSONSerialization.jsonObject(with: wire)) as? [String: Any]
        let rows = (obj?["data"] as? [String: Any])?["rows"] as? [[String: Any]] ?? []
        var tick = 0, marker = 0, fold = 0, chiefs = 0, pinned = 0, previewBytes = 0
        var per: [String] = []
        for row in rows {
            let pv = row["preview"] as? String ?? ""
            previewBytes += pv.utf8.count
            let t = pv.utf8.contains(UInt8(ascii: "`")); if t { tick += 1 }
            let m = pv.utf8.contains { [42, 95, 96, 35, 62].contains($0) }; if m { marker += 1 }
            if row["chief"] is String { chiefs += 1 }
            if row["pinned"] as? Bool == true { pinned += 1 }
            per.append("\(pv.utf8.count)\(t ? "t" : "")")
            _ = fold
        }
        out("shape \(size): wire \(wire.count) B, rows \(rows.count), preview bytes \(previewBytes), backtick rows \(tick), marker rows \(marker), chiefs \(chiefs), pinned \(pinned); per-row preview bytes: \(per.joined(separator: " "))")
    }

    static func interleaved(_ label: String, rounds: Int) throws {
        var s: [Double] = [], g: [Double] = []
        var ps: [[Double]] = [], pg: [[Double]] = []
        for r in 0..<rounds {
            if r % 2 == 0 { s.append(try screen(.small)); g.append(try screen(.god)) }
            else { g.append(try screen(.god)); s.append(try screen(.small)) }
            ps.append(try parts(.small)); pg.append(try parts(.god))
        }
        func col(_ m: [[Double]], _ i: Int) -> [Double] { m.map { $0[i] } }
        let names = ["json", "rows", "dates", "plainPreview", "failText"]
        let partsText = names.indices.map { "\(names[$0]) \(med(col(ps, $0)))/\(med(col(pg, $0)))" }.joined(separator: ", ")
        out("\(label): screen small med \(med(s)) p90 \(p(s, 0.9)), god med \(med(g)) p90 \(p(g, 0.9)), ratio \(String(format: "%.2f", InstantPerfReport.median(g) / max(InstantPerfReport.median(s), 1))); parts small/god: \(partsText); footprint \(String(format: "%.0f", footprintMB())) MB")
    }

    @Test("diag")
    func diag() async throws {
        let loaders = max(1, ProcessInfo.processInfo.activeProcessorCount - 1)
        let godWire = HomeInboxFixture.wire(.god)
        Self.out("cores \(ProcessInfo.processInfo.activeProcessorCount), god whole \(godWire.count) B, footprint \(String(format: "%.0f", footprintMB())) MB")
        Self.shapes(.small)
        Self.shapes(.god)
        _ = try Self.screen(.small); _ = try Self.screen(.god)
        try Self.interleaved("quiet", rounds: 40)

        for pool in [false, true] {
            for prio in [TaskPriority.utility] {
                let before = footprintMB()
                let load = DiagLoad(wire: godWire, count: loaders, priority: prio, pool: pool)
                try await Task.sleep(for: .milliseconds(50))
                try Self.interleaved("load pool=\(pool) start(fp \(String(format: "%.0f", before)))", rounds: 20)
                try await Task.sleep(for: .milliseconds(1500))
                try Self.interleaved("load pool=\(pool) +1.5s", rounds: 20)
                let parsed = await load.stop()
                Self.out("load pool=\(pool) parsed \(parsed), footprint after stop \(String(format: "%.0f", footprintMB())) MB")
                // What the quiet test right after sees: rounds over the next seconds.
                let t0 = ContinuousClock.now
                for slot in 0..<6 {
                    try Self.interleaved("after pool=\(pool) slot\(slot) t=\(String(format: "%.0f", Self.ms(t0.duration(to: .now)))) ms", rounds: 6)
                }
                try await Task.sleep(for: .milliseconds(3000))
                try Self.interleaved("after pool=\(pool) +3s", rounds: 20)
            }
        }
    }
}
