import Foundation

enum Metric: String, CaseIterable {
    case charge, displayCharge, health, voltage, current, power, coolant, supply
    case coolantOutlet, batteryMaxTemp, chargeLimit, dischargeLimit
    case dcVoltage, dcCurrent, dcPower, chargerTemp
    case auxiliaryVoltage, auxiliaryCurrent, auxiliaryTemp, auxiliaryCharge
    case speed, odometer, rearRPM, rearWinding1, rearWinding2, rearInverterVoltage, frontTorque
}

enum DiagnosticRoute {
    case battery, charger, auxiliary, rearDrive, frontDrive, instruments

    var transmit: String {
        switch self {
        case .battery: "1DD01635"
        case .charger: "1DD01634"
        case .auxiliary: "1DD01A01"
        case .rearDrive: "1DD01637"
        case .frontDrive: "1DD01692"
        case .instruments: "1DD01801"
        }
    }

    var receive: String {
        switch self {
        case .battery: "1EC6AE80"
        case .charger: "1EC68E80"
        case .auxiliary: "1F402E80"
        case .rearDrive: "1EC6EE80"
        case .frontDrive: "1ED24E80"
        case .instruments: "1F002E80"
        }
    }

    var setup: [String] {
        ["ATSH" + transmit.dropFirst(2), "ATCRA" + receive, "ATFCSH" + transmit]
    }
}

struct DiagnosticReading {
    let metric: Metric
    var route: DiagnosticRoute = .battery
    let did: UInt16
    var offset = 0
    let width: Int
    var optionalTrailingBytes = 0
    let convert: (UInt32) -> Double
    let range: ClosedRange<Double>

    var command: String { DID.command(did) }

    func decode(_ reply: String) -> Double? {
        let valueEnd = offset + width
        for bytes in DID.payloads(reply, did, from: route)
        where bytes.count == valueEnd || bytes.count == valueEnd + optionalTrailingBytes {
            let raw = bytes[offset..<valueEnd].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let value = convert(raw)
            if range.contains(value) { return value }
        }
        return nil
    }
}

enum DID {
    static func command(_ id: UInt16) -> String { String(format: "22%04X", id) }

    static func payloads(_ reply: String, _ id: UInt16, from route: DiagnosticRoute) -> [[UInt8]] {
        let prefix: [UInt8] = [0x62, UInt8(id >> 8), UInt8(truncatingIfNeeded: id)]
        return ELMReply.payloads(reply, from: route.receive).compactMap { payload in
            payload.starts(with: prefix) ? Array(payload.dropFirst(prefix.count)) : nil
        }
    }
}

enum PolestarProfile {
    static let receiveHeader = DiagnosticRoute.battery.receive
    static let setup = [
        "ATD", "ATE0", "ATL0", "ATS1", "ATH1", "ATD0", "ATR1", "ATCAF1", "ATST64", "ATSP7",
        "ATCP1D", "ATCFC1", "ATFCSD300000"
    ] + DiagnosticRoute.battery.setup + ["ATFCSM1"]

    static let health = DiagnosticReading(metric: .health, did: 0x496D, width: 4,
                                       convert: { Double($0) / 100 }, range: 0...120)
    // Polestar 2 BECM scalings documented by polestar-diag.
    static let charge = DiagnosticReading(metric: .charge, did: 0x4A89, width: 2,
                                          convert: { Double($0) / 14.75 }, range: 0...100)
    static let alternateCharge = DiagnosticReading(metric: .charge, did: 0x4028, width: 2, optionalTrailingBytes: 2,
                                                   convert: { Double($0) * 0.65602 }, range: 0...100)
    static let legacyCharge = DiagnosticReading(metric: .charge, did: 0x4801, width: 2,
                                                convert: { Double($0) / 500 }, range: 0...100)
    static let chargeReadings = [charge, alternateCharge, legacyCharge]
    // The DIM replies contain a leading byte, the 16-bit SoC, and a trailing byte.
    static let displayChargeReadings: [DiagnosticReading] = [0xDA51, 0xDA52].map { did in
        .init(metric: .displayCharge, route: .instruments, did: did, offset: 1, width: 3,
              convert: { Double($0 >> 8) / 10 }, range: 0...100)
    }
    static let voltage = DiagnosticReading(metric: .voltage, did: 0x4803, width: 2,
                                        convert: { Double($0) }, range: 0...650)
    static let current = DiagnosticReading(metric: .current, did: 0x4802, width: 2,
                                        convert: { Double(Int16(bitPattern: UInt16($0))) / 10 }, range: -2_000...2_000)
    static let coolant = DiagnosticReading(metric: .coolant, did: 0x4804, width: 2,
                                        convert: { Double(Int16(bitPattern: UInt16($0))) / 10 }, range: -50...130)

    // CAN selectors and scaling from the OBDb Polestar 2 signal definitions.
    static let energyReadings: [DiagnosticReading] = [
        .init(metric: .coolantOutlet, did: 0x4990, width: 2, convert: signedTenths16, range: -50...130),
        .init(metric: .batteryMaxTemp, did: 0x4945, offset: 1, width: 2,
              convert: { Double($0) / 100 - 50 }, range: -45...100),
        .init(metric: .chargeLimit, did: 0x489C, width: 3, convert: powerLimit, range: 0...600),
        .init(metric: .dischargeLimit, did: 0x489E, width: 3, convert: powerLimit, range: 0...600),
        .init(metric: .dcVoltage, route: .charger, did: 0xEE17, width: 2, convert: { Double($0) / 10 }, range: 0...1_000),
        .init(metric: .dcCurrent, route: .charger, did: 0xEE16, width: 2, convert: { Double($0) / 100 }, range: 0...650),
        .init(metric: .chargerTemp, route: .charger, did: 0xEE19, width: 1,
              convert: { Double(Int8(bitPattern: UInt8($0))) }, range: -50...125),
        .init(metric: .auxiliaryVoltage, route: .auxiliary, did: 0x40CD, width: 2,
              convert: { Double($0) / 40 + 5 }, range: 6...18),
        .init(metric: .auxiliaryCurrent, route: .auxiliary, did: 0x4090, width: 2,
              convert: { Double($0) / 16 - 512 }, range: -500...500),
        .init(metric: .auxiliaryTemp, route: .auxiliary, did: 0x40D3, width: 1,
              convert: { Double($0) - 50 }, range: -50...100),
        .init(metric: .auxiliaryCharge, route: .auxiliary, did: 0x4028, width: 2,
              convert: { Double($0) / 10 }, range: 0...100)
    ]

    static let speed = DiagnosticReading(metric: .speed, route: .rearDrive, did: 0xF40D, width: 1,
                                      convert: { Double($0) }, range: 0...255)
    static let driveReadings: [DiagnosticReading] = [
        .init(metric: .rearRPM, route: .rearDrive, did: 0x4A0E, width: 4, convert: signedTenths32, range: -30_000...30_000),
        .init(metric: .rearWinding1, route: .rearDrive, did: 0x4A00, width: 4, convert: signedTenths32, range: -50...200),
        .init(metric: .rearWinding2, route: .rearDrive, did: 0x4A01, width: 4, convert: signedTenths32, range: -50...200),
        .init(metric: .rearInverterVoltage, route: .rearDrive, did: 0x985C, width: 2,
              convert: { Double($0) / 4 }, range: 0...700),
        .init(metric: .frontTorque, route: .frontDrive, did: 0x49D4, width: 4,
              convert: { Double(Int32(bitPattern: $0)) - 1_024 }, range: -5_000...5_000),
        .init(metric: .odometer, route: .instruments, did: 0x61BB, width: 3,
              convert: { Double($0) }, range: 0...3_000_000)
    ]

    private static func signedTenths16(_ raw: UInt32) -> Double { Double(Int16(bitPattern: UInt16(raw))) / 10 }
    private static func signedTenths32(_ raw: UInt32) -> Double { Double(Int32(bitPattern: raw)) / 10 }
    private static func powerLimit(_ raw: UInt32) -> Double { Double(raw) * 4 / 15_625 }

}

struct ELMPromptBuffer {
    private var bytes = Data()

    mutating func receive(_ chunk: Data) -> String? {
        bytes.append(chunk)
        guard let prompt = bytes.firstIndex(of: 0x3E) else { return nil }
        let reply = String(decoding: bytes[..<prompt], as: UTF8.self)
        bytes.removeAll(keepingCapacity: true)
        return reply
    }

    var count: Int { bytes.count }
}

enum ELMReply {
    static func lines(_ reply: String) -> [String] {
        reply.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
    }

    static func supply(_ reply: String) -> Double? {
        for line in lines(reply) where line.hasSuffix("V") {
            let number = line.dropLast().trimmingCharacters(in: .whitespaces)
            if let value = Double(number), (5...20).contains(value) { return value }
        }
        return nil
    }

    static func payloads(_ reply: String, from header: String) -> [[UInt8]] {
        var payloads: [[UInt8]] = []
        var assembly: [UInt8] = []
        var expectedLength = 0
        var sequence = 1

        for line in lines(reply) {
            let compact = line.filter { !$0.isWhitespace }
            guard compact.hasPrefix(header), let frame = bytes(compact.dropFirst(header.count)),
                  let first = frame.first else { continue }
            switch first >> 4 {
            case 0:
                assembly.removeAll()
                expectedLength = 0
                let length = Int(first & 0x0F)
                guard (1...7).contains(length), frame.count > length else { continue }
                payloads.append(Array(frame.dropFirst().prefix(length)))
            case 1:
                expectedLength = 0
                guard frame.count == 8 else { continue }
                let length = (Int(first & 0x0F) << 8) | Int(frame[1])
                guard length > 7 else { continue }
                expectedLength = length
                assembly = Array(frame.dropFirst(2))
                sequence = 1
            case 2:
                guard expectedLength > 0 else { continue }
                guard frame.count > 1, Int(first & 0x0F) == sequence else {
                    expectedLength = 0
                    continue
                }
                assembly.append(contentsOf: frame.dropFirst().prefix(expectedLength - assembly.count))
                sequence = (sequence + 1) & 0x0F
                if assembly.count == expectedLength {
                    payloads.append(assembly)
                    expectedLength = 0
                }
            default:
                continue
            }
        }
        return payloads
    }

    private static func bytes(_ hex: Substring) -> [UInt8]? {
        var bytes: [UInt8] = []
        var high: UInt8?
        for character in hex {
            guard let digit = character.hexDigitValue else { return nil }
            if let top = high {
                bytes.append((top << 4) | UInt8(digit))
                high = nil
            } else {
                high = UInt8(digit)
            }
        }
        return high == nil ? bytes : nil
    }
}
