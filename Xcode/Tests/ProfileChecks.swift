import Foundation

@main
struct ProfileChecks {
    static func main() {
        let header = PolestarProfile.receiveHeader
        let display = PolestarProfile.displayChargeReadings
        let tests: [(String, Bool)] = [
            ("SoH from a 2023 Polestar example", PolestarProfile.health.decode("\(header) 07 62 49 6D 00 00 24 6D") == 93.25),
            ("381 V from a 2023 Polestar example", PolestarProfile.voltage.decode("1E C6 AE 80 05 62 48 03 01 7D 00 00") == 381),
            ("Signed current", PolestarProfile.current.decode("\(header)05624802FF9C") == -10),
            ("Zero is a valid current", PolestarProfile.current.decode("\(header) 05 62 48 02 00 00") == 0),
            ("Polestar BMS SoC at 80 percent", PolestarProfile.charge.decode("\(header) 05 62 4A 89 04 9C") == 80),
            ("SoC at zero", PolestarProfile.charge.decode("\(header) 05 62 4A 89 00 00") == 0),
            ("Previous 7.8 percent case now decodes to about 78 percent", PolestarProfile.alternateCharge
                .decode("\(header) 07 62 40 28 00 77 04 C0").map { abs($0 - 78.06638) < 0.00001 } == true),
            ("Two-byte alternate SoC uses the same scale", PolestarProfile.alternateCharge
                .decode("\(header) 05 62 40 28 00 77").map { abs($0 - 78.06638) < 0.00001 } == true),
            ("A genuinely low alternate SoC is kept", PolestarProfile.alternateCharge
                .decode("\(header) 05 62 40 28 00 0C").map { abs($0 - 7.87224) < 0.00001 } == true),
            ("Reject an incomplete four-byte alternate SoC", PolestarProfile.alternateCharge
                .decode("\(header) 06 62 40 28 00 77 04") == nil),
            ("Legacy SoC decoder", PolestarProfile.legacyCharge.decode("\(header) 05 62 48 01 9C 40") == 80),
            ("Prefer current Polestar SoC sources", PolestarProfile.chargeReadings.map(\.did) == [0x4A89, 0x4028, 0x4801]),
            ("Read 79 percent from the documented 2022 instrument cluster capture",
             display[0].decode("1F002E80 07 62 DA 51 00 03 16 00") == 79),
            ("DA52 is the secondary display SoC source",
             display.map(\.command) == ["22DA51", "22DA52"] && display[1].decode("1F002E80 07 62 DA 52 00 03 24 00") == 80.4),
            ("Display SoC rejects the wrong route, incomplete data and out-of-range values",
             display[0].decode("\(header) 07 62 DA 51 00 03 16 00") == nil
                && display[0].decode("1F002E80 06 62 DA 51 00 03 16") == nil
                && display[0].decode("1F002E80 07 62 DA 51 00 03 E9 00") == nil),
            ("Negative coolant temperature", PolestarProfile.coolant.decode("\(header) 05 62 48 04 FF D3") == -4.5),
            ("Wrong ECU never yields a value", PolestarProfile.health.decode("1EC6EE80 07 62 49 6D 00 00 24 6D") == nil),
            ("Wrong DID never yields a value", PolestarProfile.voltage.decode("\(header) 05 62 48 02 01 7D") == nil),
            ("A negative UDS reply never yields a value", PolestarProfile.chargeReadings
                .allSatisfy { $0.decode("\(header) 03 7F 22 31") == nil }),
            ("NO DATA stays absent", PolestarProfile.current.decode("224802\rNO DATA\r") == nil),
            ("Frames with missing payload bytes stay absent", PolestarProfile.health.decode("\(header) 07 62 49 6D 00 00") == nil),
            ("Ignore out-of-range values", PolestarProfile.charge.decode("\(header) 05 62 4A 89 FF FF") == nil),
            ("Read adapter-pin voltage", ELMReply.supply("ATRV\r13.7V\r") == 13.7),
            ("Ignore invalid adapter voltage", ELMReply.supply("00.0V") == nil),
            ("Only service 22 for vehicle queries", (PolestarProfile.chargeReadings + display
                + [PolestarProfile.health, PolestarProfile.voltage, PolestarProfile.current, PolestarProfile.coolant])
                    .allSatisfy { $0.command.hasPrefix("22") }),
            ("No vehicle requests in adapter setup", PolestarProfile.setup.allSatisfy { $0.hasPrefix("AT") }),
            ("ISO-TP honors order, source and payload length", ELMReply.payloads("""
                \(header) 10 09 62 49 6D 01 02 03
                1EC6EE80 21 00 00 00 00 00 00 00
                \(header) 21 04 05 06 00 00 00 00
                """, from: header) == [[0x62, 0x49, 0x6D, 1, 2, 3, 4, 5, 6]]),
            ("ISO-TP discards a missing sequence", ELMReply.payloads("""
                \(header) 10 09 62 49 6D 01 02 03
                \(header) 22 04 05 06 00 00 00 00
                """, from: header).isEmpty)
        ]
        var buffer = ELMPromptBuffer()
        let first = buffer.receive(Data("1EC6AE80 05 62".utf8))
        let second = buffer.receive(Data(" 48 03 01 7D\r>".utf8))
        let next = buffer.receive(Data("NO DATA\r>".utf8))
        let moduleReply = """
            \(header) 10 0B 62 4B 10 0E 10 0E
            \(header) 21 1A 0E 06 0E 15 00 00
            """
        let temperatureReply = "\(header) 07 62 49 96 03 5B 02 BC"
        var report = ModuleReport()
        report.record(moduleReply, for: .voltages, did: 0x4B10)
        report.record("NO DATA", for: .voltages, did: 0x4B11)
        report.record(temperatureReply, for: .temperatures, did: 0x4996)
        let energy = PolestarProfile.energyReadings
        let t = Date(timeIntervalSince1970: 0)
        var resumedReport = report
        resumedReport.finishedAt = t
        resumedReport.beginScan()
        var refreshedReport = report
        refreshedReport.processed = ModuleReport.queries.count
        refreshedReport.finishedAt = t
        refreshedReport.beginScan()
        let acceptedMissingReply = refreshedReport.record("NO DATA", for: .voltages, did: 0x4B10)
        var trip = TripMeasurement()
        trip.sample(speed: 72, at: t)
        trip.sample(speed: 72, at: t.addingTimeInterval(10))
        trip.sample(speed: nil, at: t.addingTimeInterval(13))
        trip.sample(speed: 72, at: t.addingTimeInterval(15))
        trip.sample(speed: 72, at: t.addingTimeInterval(80))
        let results = tests + [
            ("Route swaps transmit, receive and ISO-TP flow address together", DiagnosticRoute.charger.setup == ["ATSHD01634", "ATCRA1EC68E80", "ATFCSH1DD01634"]),
            ("Read DC current from charger route", energy.first { $0.metric == .dcCurrent }?.decode("1EC68E80 05 62 EE 16 31 EC") == 127.8),
            ("Reject a charger DID from the battery CAN address", energy.first { $0.metric == .dcCurrent }?.decode("\(header) 05 62 EE 16 31 EC") == nil),
            ("Read battery charge power limit", energy.first { $0.metric == .chargeLimit }?.decode("\(header) 06 62 48 9C 05 F5 E1") == 100),
            ("Read 12 V voltage from CEM route", energy.first { $0.metric == .auxiliaryVoltage }?.decode("1F402E80 05 62 40 CD 01 55") == 13.525),
            ("Separate the CEM 12 V charge DID from the HV charge DID",
             energy.first { $0.metric == .auxiliaryCharge }?.decode("1F402E80 05 62 40 28 03 20") == 80
                && PolestarProfile.alternateCharge.decode("1F402E80 05 62 40 28 00 77") == nil),
            ("Read vehicle speed", PolestarProfile.speed.decode("1EC6EE80 04 62 F4 0D 48") == 72),
            ("Known module commands are read-only and unique", ModuleReport.queries.count == 54 && Set(ModuleReport.queries.map { DID.command($0.1) }).count == ModuleReport.queries.count),
            ("Decode four cells from a multi-frame DID", report.voltages[0x4B10] == [3_600, 3_610, 3_590, 3_605]),
            ("Missing module does not reduce the lowest voltage to zero", report.voltageRange == 3_590...3_610 && report.cellCount == 4 && report.processed == 3),
            ("Resume an interrupted module scan without losing results", resumedReport.finishedAt == nil && resumedReport.processed == report.processed && resumedReport.voltages == report.voltages && resumedReport.temperatures == report.temperatures),
            ("Keep previous module values when a refresh receives no data", !acceptedMissingReply && refreshedReport.finishedAt == nil && refreshedReport.processed == 1 && refreshedReport.voltages == report.voltages),
            ("Reject module payload from another query", ModuleReport.Query.voltages.decode(moduleReply, did: 0x4B11) == nil),
            ("Decode sensor pair without treating sentinel as zero", report.temperatures[0x4996] == [15.9, nil] && report.sensorCount == 1 && report.temperatureRange == nil),
            ("Trip totals omit missing samples and long gaps", abs(trip.distance - 0.2) < 0.0001 && trip.averageSpeed.map { abs($0 - 72) < 0.0001 } == true && trip.hasCoverage),
            ("BLE packets are read through the ELM prompt", first == nil && second == "1EC6AE80 05 62 48 03 01 7D\r"),
            ("One command does not leak into the next", next == "NO DATA\r")
        ]
        for (name, passed) in results { print("\(passed ? "PASS" : "FAIL") \(name)") }
        if results.contains(where: { !$0.1 }) { exit(1) }
    }
}
