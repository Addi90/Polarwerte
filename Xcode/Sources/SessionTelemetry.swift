import Foundation

struct ModuleReport {
    enum Query: CaseIterable {
        case voltages, temperatures

        var identifiers: [UInt16] {
            switch self {
            case .voltages: Array(0x4B10...0x4B2A)
            case .temperatures: Array(0x4996...0x499A) + Array(0x4A30...0x4A45)
            }
        }

        func decode(_ reply: String, did: UInt16) -> [Double?]? {
            let width = self == .voltages ? 8 : 4
            guard let bytes = DID.payloads(reply, did, from: .battery).first(where: { $0.count == width }) else {
                return nil
            }
            let values: [Double?] = stride(from: 0, to: width, by: 2).map { offset in
                let raw = Int(bytes[offset]) * 256 + Int(bytes[offset + 1])
                switch self {
                case .voltages:
                    return (1_500...5_000).contains(raw) ? Double(raw) : nil
                case .temperatures:
                    let value = Double(raw - 700) / 10
                    return raw != 700 && (-50...100).contains(value) ? value : nil
                }
            }
            return values.contains(where: { $0 != nil }) ? values : nil
        }
    }

    static let queries: [(Query, UInt16)] = Query.allCases.flatMap { kind in
        kind.identifiers.map { (kind, $0) }
    }

    var voltages: [UInt16: [Double?]] = [:]
    var temperatures: [UInt16: [Double?]] = [:]
    var processed = 0
    var finishedAt: Date?

    var voltageRange: ClosedRange<Double>? { range(in: voltages) }
    var temperatureRange: ClosedRange<Double>? { range(in: temperatures) }
    var cellCount: Int { voltages.values.flatMap { $0.compactMap { $0 } }.count }
    var sensorCount: Int { temperatures.values.flatMap { $0.compactMap { $0 } }.count }

    mutating func beginScan() {
        if processed == Self.queries.count { processed = 0 }
        finishedAt = nil
    }

    @discardableResult
    mutating func record(_ reply: String, for query: Query, did: UInt16) -> Bool {
        processed += 1
        guard let values = query.decode(reply, did: did) else { return false }
        switch query {
        case .voltages: voltages[did] = values
        case .temperatures: temperatures[did] = values
        }
        return true
    }

    private func range(in rows: [UInt16: [Double?]]) -> ClosedRange<Double>? {
        let numbers = rows.values.flatMap { $0.compactMap { $0 } }
        guard numbers.count >= 2, let low = numbers.min(), let high = numbers.max() else { return nil }
        return low...high
    }
}

struct TripMeasurement {
    private var previous: (speed: Double, time: Date)?
    private(set) var hoursInMotion = 0.0
    private(set) var distance = 0.0
    private(set) var hasCoverage = false

    var averageSpeed: Double? { hoursInMotion > 0 ? distance / hoursInMotion : nil }

    mutating func sample(speed: Double?, at time: Date) {
        defer { previous = speed.map { ($0, time) } }
        guard let speed, let previous else { return }
        let elapsed = time.timeIntervalSince(previous.time)
        guard elapsed > 0, elapsed <= 12 else { return }
        hasCoverage = true
        if speed > 0 || previous.speed > 0 {
            let hours = elapsed / 3_600
            distance += (speed + previous.speed) / 2 * hours
            hoursInMotion += (speed > 0 && previous.speed > 0) ? hours : hours / 2
        }
    }
}
