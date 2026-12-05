import CoreGraphics
import CoreText
import Foundation

struct VehicleReport {
    enum Status {
        case collecting, complete, interrupted
    }

    static let diagnosticReadings = [
        PolestarProfile.voltage, PolestarProfile.current, PolestarProfile.coolant, PolestarProfile.health
    ] + PolestarProfile.energyReadings + [PolestarProfile.speed] + PolestarProfile.driveReadings
    static let totalChecks = diagnosticReadings.count + 3 + ModuleReport.queries.count

    let id = UUID()
    let startedAt: Date
    let adapterName: String?
    let simulated: Bool
    let trip: TripMeasurement
    var status: Status = .collecting
    var finishedAt: Date?
    var measurements: [Metric: Double] = [:]
    var modules = ModuleReport()
    var checked = 0

    var measurementCount: Int { Metric.allCases.filter { value(for: $0) != nil }.count }
    var hasValues: Bool { !measurements.isEmpty || modules.cellCount > 0 || modules.sensorCount > 0 || trip.hasCoverage }

    var filename: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        let prefix = simulated ? "Polarwerte-Demobericht" : "Polarwerte-Bericht"
        return "\(prefix)-\(formatter.string(from: startedAt))"
    }

    func value(for metric: Metric) -> Double? {
        switch metric {
        case .power: return power(voltage: .voltage, current: .current)
        case .dcPower: return power(voltage: .dcVoltage, current: .dcCurrent)
        default: return measurements[metric]
        }
    }

    private func power(voltage: Metric, current: Metric) -> Double? {
        guard let voltage = measurements[voltage], let current = measurements[current] else { return nil }
        return voltage * current / 1_000
    }

    mutating func record(_ value: Double?, for metric: Metric) {
        measurements[metric] = value
        checked += 1
    }

    mutating func recordModule(_ reply: String, for query: ModuleReport.Query, did: UInt16) -> Bool {
        checked += 1
        return modules.record(reply, for: query, did: did)
    }

    mutating func finish(_ status: Status, at time: Date) {
        self.status = status
        finishedAt = time
        modules.finishedAt = time
    }

    func pdf() throws -> Data {
        guard status != .collecting, hasValues,
              let data = CFDataCreateMutable(nil, 0), let consumer = CGDataConsumer(data: data) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(consumer: consumer, mediaBox: &page, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let renderer = VehicleReportPDF(report: self, context: context, page: page)
        renderer.drawMeasurements()
        renderer.drawCellVoltages()
        renderer.drawTemperatures()
        context.closePDF()
        return data as Data
    }
}

private struct VehicleReportPDF {
    let report: VehicleReport
    let context: CGContext
    let page: CGRect

    private let margin: CGFloat = 42
    private let ink = CGColor(red: 0.09, green: 0.13, blue: 0.17, alpha: 1)
    private let muted = CGColor(red: 0.31, green: 0.36, blue: 0.40, alpha: 1)
    private let accent = CGColor(red: 0.09, green: 0.36, blue: 0.31, alpha: 1)
    private let stripe = CGColor(red: 0.94, green: 0.96, blue: 0.96, alpha: 1)
    private let locale = Locale(identifier: "de_DE")

    private var right: CGFloat { page.width - margin }

    func drawMeasurements() {
        beginPage("Fahrzeugbericht", number: 1)
        let date = report.startedAt.formatted(.dateTime.day().month().year().hour().minute().second().locale(locale))
        let end = (report.finishedAt ?? report.startedAt)
            .formatted(.dateTime.day().month().year().hour().minute().second().locale(locale))
        text("Messzeitraum  \(date) bis \(end)", x: margin, top: 98, size: 10, color: muted)
        let status = report.status == .interrupted ? "Erfassung unterbrochen" : "Erfassung abgeschlossen"
        let source = report.adapterName.map { "  |  " + String($0.prefix(42)) } ?? ""
        text("\(status)  |  \(report.checked) von \(VehicleReport.totalChecks) Messpunkten geprüft\(source)",
             x: margin, top: 115, size: 10, color: muted)

        var top: CGFloat = 144
        for section in Self.sections {
            text(section.title, x: margin, top: top, size: 13, bold: true, color: accent)
            top += 24
            for (index, field) in section.fields.enumerated() {
                measurementRow(field.label, value: report.value(for: field.metric), unit: field.unit,
                               digits: field.digits, index: index, top: top)
                top += 17
            }
            top += 8
        }
        text("Fahrtmessung", x: margin, top: top, size: 13, bold: true, color: accent)
        top += 24
        let trip = report.trip
        let rows: [(label: String, value: Double?, unit: String, digits: Int)] = [
            ("Gemessene Strecke", trip.hasCoverage ? trip.distance : nil, "km", 2),
            ("Zeit in Bewegung", trip.hasCoverage ? trip.hoursInMotion * 60 : nil, "min", 1),
            ("Durchschnitt in Bewegung", trip.averageSpeed, "km/h", 0)
        ]
        for (index, row) in rows.enumerated() {
            measurementRow(row.label, value: row.value, unit: row.unit, digits: row.digits, index: index, top: top)
            top += 17
        }
        context.endPDFPage()
    }

    func drawCellVoltages() {
        beginPage("Zellspannungen", number: 2)
        text("\(report.modules.cellCount) Zellgruppen erfasst", x: margin, top: 100, size: 11, bold: true)
        let range = report.modules.voltageRange
        text("Minimum \(format(range.map { $0.lowerBound / 1_000 }, unit: "V", digits: 3))   "
             + "Maximum \(format(range.map { $0.upperBound / 1_000 }, unit: "V", digits: 3))   "
             + "Differenz \(format(range.map { $0.upperBound - $0.lowerBound }, unit: "mV", digits: 0))",
             x: margin, top: 119, size: 10, color: muted)
        let columns: [CGFloat] = [202, 278, 354, 430, right - 8]
        tableHeader("Modul", headings: ["Gruppe 1 (V)", "Gruppe 2 (V)", "Gruppe 3 (V)", "Gruppe 4 (V)", "Differenz (mV)"],
                    columns: columns)
        for (index, did) in ModuleReport.Query.voltages.identifiers.enumerated() {
            let values = report.modules.voltages[did] ?? Array(repeating: nil, count: 4)
            let present = values.compactMap { $0 }
            let difference = present.count == 4 ? (present.max() ?? 0) - (present.min() ?? 0) : nil
            let cells = values.map { format($0.map { $0 / 1_000 }, digits: 3) }
            tableRow("Modul \(index + 1)", values: cells + [format(difference, digits: 0)],
                     columns: columns, index: index)
        }
        context.endPDFPage()
    }

    func drawTemperatures() {
        beginPage("Modultemperaturen", number: 3)
        text("\(report.modules.sensorCount) Temperatursensoren erfasst", x: margin, top: 100, size: 11, bold: true)
        let range = report.modules.temperatureRange
        text("Minimum \(format(range?.lowerBound, unit: "°C", digits: 1))   "
             + "Maximum \(format(range?.upperBound, unit: "°C", digits: 1))",
             x: margin, top: 119, size: 10, color: muted)
        let columns: [CGFloat] = [303, 420, right - 8]
        tableHeader("Sensorpaar", headings: ["Diagnosekennung", "Sensor 1 (°C)", "Sensor 2 (°C)"], columns: columns)
        for (index, did) in ModuleReport.Query.temperatures.identifiers.enumerated() {
            let values = report.modules.temperatures[did] ?? Array(repeating: nil, count: 2)
            tableRow("Sensorpaar \(index + 1)", values: [String(format: "%04X", did)] + values.map { format($0, digits: 1) },
                     columns: columns, index: index)
        }
        text("Die Nummerierung folgt der Diagnosekennung.", x: margin, top: 741, size: 10, color: muted)
        context.endPDFPage()
    }

    private func beginPage(_ title: String, number: Int) {
        context.beginPDFPage(nil)
        text(report.simulated ? "POLARWERTE  /  DEMODATEN" : "POLARWERTE  /  POLESTAR 2",
             x: margin, top: 39, size: 10, bold: true, color: accent)
        text(title, x: margin, top: 74, size: 28, bold: true)
        text("-  Kein Messwert erfasst", x: margin, top: 809, size: 9, color: muted)
        text("\(number) / 3", x: right, top: 809, size: 9, color: muted, rightAligned: true)
    }

    private func measurementRow(_ label: String, value: Double?, unit: String, digits: Int, index: Int, top: CGFloat) {
        shadeRow(index, top: top, height: 17)
        text(label, x: margin + 8, top: top, size: 10)
        text(format(value, unit: unit, digits: digits), x: right - 8, top: top, size: 10, rightAligned: true)
    }

    private func tableHeader(_ label: String, headings: [String], columns: [CGFloat]) {
        text(label, x: margin + 8, top: 153, size: 9, bold: true, color: accent)
        for (heading, column) in zip(headings, columns) {
            text(heading, x: column, top: 153, size: 9, bold: true, color: accent, rightAligned: true)
        }
    }

    private func tableRow(_ label: String, values: [String], columns: [CGFloat], index: Int) {
        let top = 176 + CGFloat(index) * 20
        shadeRow(index, top: top, height: 20)
        text(label, x: margin + 8, top: top, size: 10)
        for (value, column) in zip(values, columns) {
            text(value, x: column, top: top, size: 10, rightAligned: true)
        }
    }

    private func shadeRow(_ index: Int, top: CGFloat, height: CGFloat) {
        guard index.isMultiple(of: 2) else { return }
        context.setFillColor(stripe)
        context.fill(CGRect(x: margin, y: page.height - top - 4, width: right - margin, height: height))
    }

    private func text(_ string: String, x: CGFloat, top: CGFloat, size: CGFloat,
                      bold: Bool = false, color: CGColor? = nil, rightAligned: Bool = false) {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color ?? ink]
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: rightAligned ? x - width : x, y: page.height - top)
        CTLineDraw(line, context)
    }

    private func format(_ value: Double?, unit: String = "", digits: Int) -> String {
        guard let value else { return "-" }
        let formatted = value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        return unit.isEmpty ? formatted : "\(formatted) \(unit)"
    }

    private struct Field {
        let metric: Metric
        let label: String
        let unit: String
        let digits: Int

        init(_ metric: Metric, _ label: String, _ unit: String, _ digits: Int = 1) {
            self.metric = metric
            self.label = label
            self.unit = unit
            self.digits = digits
        }
    }

    private static let sections: [(title: String, fields: [Field])] = [
        ("Hochvoltakku", [
            .init(.charge, "Ladezustand laut BMS", "%"), .init(.displayCharge, "Ladezustand laut Fahrerdisplay", "%"),
            .init(.health, "Akkugesundheit", "%"),
            .init(.voltage, "Packspannung", "V", 0), .init(.current, "Akkustrom", "A"),
            .init(.power, "Akkuleistung", "kW"), .init(.batteryMaxTemp, "Wärmster Akkusensor", "°C"),
            .init(.coolant, "Kühlmittel am Einlass", "°C"), .init(.coolantOutlet, "Kühlmittel am Auslass", "°C")
        ]),
        ("Laden", [
            .init(.chargeLimit, "Ladegrenze laut BMS", "kW"), .init(.dischargeLimit, "Entladegrenze laut BMS", "kW"),
            .init(.dcVoltage, "DC-Ladespannung", "V"), .init(.dcCurrent, "DC-Ladestrom", "A"),
            .init(.dcPower, "DC-Ladeleistung", "kW"), .init(.chargerTemp, "Temperatur des Bordladegeräts", "°C")
        ]),
        ("12-V-Batterie & Bordnetz", [
            .init(.auxiliaryVoltage, "Spannung der 12-V-Batterie", "V", 2),
            .init(.auxiliaryCurrent, "Strom der 12-V-Batterie", "A"),
            .init(.auxiliaryTemp, "Temperatur der 12-V-Batterie", "°C"),
            .init(.auxiliaryCharge, "Ladezustand der 12-V-Batterie", "%"),
            .init(.supply, "Spannung am OBD-Port", "V", 2)
        ]),
        ("Antrieb & Fahrdaten", [
            .init(.speed, "Geschwindigkeit", "km/h", 0), .init(.odometer, "Kilometerstand", "km", 0),
            .init(.rearRPM, "Drehzahl am Heckmotor", "U/min", 0),
            .init(.rearWinding1, "Heckmotor - Wicklung 1", "°C"), .init(.rearWinding2, "Heckmotor - Wicklung 2", "°C"),
            .init(.rearInverterVoltage, "Spannung am Heckinverter", "V"),
            .init(.frontTorque, "Drehmoment Vorderachse", "Nm", 0)
        ])
    ]
}
