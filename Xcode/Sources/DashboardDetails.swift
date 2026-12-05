import SwiftUI

private struct DetailValue: Identifiable {
    let title: String
    let value: Double?
    let unit: String
    let digits: Int
    let isLastReading: Bool

    var id: String { title }

    init(_ title: String, _ value: Double?, _ unit: String, _ digits: Int = 1, isLastReading: Bool = false) {
        self.title = title
        self.value = value
        self.unit = unit
        self.digits = digits
        self.isLastReading = isLastReading
    }
}

@MainActor
struct EnergyDetailView: View {
    @ObservedObject var model: DashboardModel
    let columns: Int
    @State private var showsVoltages = false
    @State private var showsTemperatures = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            DetailSection("HV-Akku", icon: "battery.75percent", columns: columns, values: [
                reading(.charge, "Ladezustand laut BMS", "%"), reading(.displayCharge, "Fahrerdisplay", "%"),
                reading(.health, "Akkugesundheit", "%"),
                reading(.voltage, "Packspannung", "V"), reading(.current, "Akkustrom", "A"),
                reading(.power, "Akkuleistung", "kW"), reading(.batteryMaxTemp, "Wärmster Akkusensor", "°C"),
                reading(.coolant, "Kühlmittel am Einlass", "°C"), reading(.coolantOutlet, "Kühlmittel am Auslass", "°C")
            ])
            modules
            DetailSection("Laden", icon: "ev.charger", columns: columns, values: [
                reading(.dcPower, "Leistung am DC-Anschluss", "kW"),
                reading(.chargeLimit, "Ladegrenze laut BMS", "kW"),
                reading(.dischargeLimit, "Entladegrenze laut BMS", "kW"),
                reading(.dcVoltage, "DC-Ladespannung", "V"), reading(.dcCurrent, "DC-Ladestrom", "A"),
                reading(.chargerTemp, "Temperatur des Bordladegeräts", "°C")
            ])
            DetailSection("12-V-Batterie", icon: "powerplug", columns: columns, values: [
                reading(.auxiliaryVoltage, "Batteriespannung", "V", 2), reading(.auxiliaryCurrent, "Batteriestrom", "A"),
                reading(.auxiliaryTemp, "Batterietemperatur", "°C"), reading(.auxiliaryCharge, "Ladezustand", "%"),
                reading(.supply, "Spannung am OBD-Port", "V", 2)
            ])
        }
    }

    private var modules: some View {
        let report = model.moduleReport
        let volts = report.voltageRange
        let temperatures = report.temperatureRange
        let total = ModuleReport.queries.count
        let incomplete = report.processed < total
        let scanTitle: String
        if report.finishedAt == nil {
            scanTitle = "Module lesen"
        } else if incomplete {
            scanTitle = "Messung fortsetzen"
        } else {
            scanTitle = "Module erneut lesen"
        }
        return VStack(alignment: .leading, spacing: 13) {
            Label("Zellen und Module", systemImage: "square.grid.3x3")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            DetailGrid(columns: columns, values: [
                .init("Zellspannungsdifferenz", volts.map { $0.upperBound - $0.lowerBound }, "mV", 0),
                .init("Niedrigste Zellgruppenspannung", volts.map { $0.lowerBound / 1_000 }, "V", 3),
                .init("Höchste Zellgruppenspannung", volts.map { $0.upperBound / 1_000 }, "V", 3),
                .init("Niedrigste Modultemperatur", temperatures?.lowerBound, "°C"),
                .init("Höchste Modultemperatur", temperatures?.upperBound, "°C")
            ])
            if model.scanningModules {
                ProgressView(value: Double(report.processed), total: Double(total)) {
                    Text("Lese Module · \(report.processed) von \(total) Abfragen")
                        .font(.subheadline)
                }.tint(accent)
                Button("Messung abbrechen", action: model.cancelModuleScan)
                    .buttonStyle(DashboardButton(primary: false))
            } else {
                Button(scanTitle, action: model.startModuleScan)
                    .buttonStyle(DashboardButton(primary: true))
                    .disabled(model.phase != .live && model.phase != .demo)
            }
            if let time = report.finishedAt {
                if incomplete {
                    Text("Messung unterbrochen · \(report.processed) von \(total) Abfragen")
                        .font(.caption).foregroundStyle(muted)
                } else if report.sensorCount == 0 && report.cellCount == 0 {
                    Text("Über Bluetooth wurden keine verwertbaren Modulwerte empfangen.")
                        .font(.subheadline).foregroundStyle(muted)
                } else {
                    Text("Messung beendet · \(time.formatted(.dateTime.hour().minute().second().locale(german)))")
                        .font(.caption).foregroundStyle(muted)
                }
            } else if !model.scanningModules {
                Text("Die Modulmessung läuft auf Abruf. Verbinde dazu den Adapter mit dem Fahrzeug.")
                    .font(.subheadline).foregroundStyle(muted)
            }
            if report.cellCount > 0 {
                Text("\(report.cellCount) Zellgruppen aus \(report.voltages.count) Modulen. Die Differenz bezieht sich auf den zuletzt gelesenen Wert je Zellgruppe.")
                    .font(.caption).foregroundStyle(muted)
                DisclosureGroup("Zellspannungen je Modul", isExpanded: $showsVoltages) {
                    moduleVoltageRows(report, columns: columns)
                }
                .tint(accent)
            } else if report.finishedAt != nil && report.sensorCount > 0 {
                Text("Keine verwertbaren Zellgruppenspannungen empfangen.")
                    .font(.caption).foregroundStyle(muted)
            }
            if report.sensorCount > 0 {
                DisclosureGroup("Modultemperaturen · \(report.sensorCount) Sensoren", isExpanded: $showsTemperatures) {
                    temperatureRows(report, columns: columns)
                }
                .tint(accent)
            } else if report.finishedAt != nil && report.cellCount > 0 {
                Text("Keine verwertbaren Temperatursensoren empfangen.")
                    .font(.caption).foregroundStyle(muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    private func moduleVoltageRows(_ report: ModuleReport, columns: Int) -> some View {
        LazyVGrid(columns: detailColumns(columns), alignment: .leading, spacing: 10) {
            ForEach(report.voltages.keys.sorted(), id: \.self) { did in
                let groups = report.voltages[did] ?? []
                let valid = groups.compactMap { $0 }
                let delta = valid.count == 4 ? (valid.max() ?? 0) - (valid.min() ?? 0) : nil
                VStack(alignment: .leading, spacing: 6) {
                    let module = Int(did) - 0x4B10 + 1
                    Text("Modul \(module)").font(.subheadline.weight(.semibold))
                    Text("\(number(delta, digits: 0)) mV Differenz").font(.caption).foregroundStyle(accent)
                    ForEach(Array(groups.enumerated()), id: \.offset) { index, value in
                        Text("Gruppe \(index + 1) · \(number(value.map { $0 / 1_000 }, digits: 3)) V")
                            .font(.caption.monospacedDigit()).foregroundStyle(muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(panelBorder.opacity(0.35), in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .padding(.top, 8)
    }

    private func temperatureRows(_ report: ModuleReport, columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Die Sensorpaare folgen der Reihenfolge des Batteriesteuergeräts. Die Zuordnung zu den physischen Modulnummern ist offen.")
                .font(.caption).foregroundStyle(muted)
            LazyVGrid(columns: detailColumns(columns), alignment: .leading, spacing: 10) {
                ForEach(Array(ModuleReport.Query.temperatures.identifiers.enumerated()), id: \.element) { index, did in
                    if let values = report.temperatures[did] {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Sensorpaar \(index + 1)").font(.subheadline.weight(.semibold))
                            ForEach(Array(values.enumerated()), id: \.offset) { slot, value in
                                Text("Sensor \(slot + 1) · \(number(value, digits: 1)) °C")
                                    .font(.caption.monospacedDigit()).foregroundStyle(muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                        .background(panelBorder.opacity(0.35), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private func reading(_ metric: Metric, _ label: String, _ unit: String, _ digits: Int = 1) -> DetailValue {
        DetailValue(label, model.readings[metric]?.value, unit, digits,
                    isLastReading: model.phase == .live && model.isLastReading(metric))
    }
}

@MainActor
struct DriveDetailView: View {
    @ObservedObject var model: DashboardModel
    let columns: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 12) {
                DetailSection("Fahrt", icon: "road.lanes", columns: columns, values: [
                    reading(.speed, "Geschwindigkeit", "km/h"), reading(.odometer, "Kilometerstand", "km"),
                    .init("Gemessene Strecke", model.trip.hasCoverage ? model.trip.distance : nil, "km", 2),
                    .init("Zeit in Bewegung", model.trip.hasCoverage ? model.trip.hoursInMotion * 60 : nil, "min"),
                    .init("Durchschnitt in Bewegung", model.trip.averageSpeed, "km/h", 0)
                ])
                Button(model.recordingTrip ? "Fahrtmessung beenden" : "Fahrtmessung starten", action: model.toggleTrip)
                    .buttonStyle(DashboardButton(primary: !model.recordingTrip))
                    .disabled(model.phase != .live && model.phase != .demo && !model.recordingTrip)
                Text(model.recordingTrip
                     ? "Die Strecke wird aus den empfangenen Geschwindigkeitswerten berechnet. Messlücken werden ausgelassen."
                     : "Die Fahrtmessung erfasst Strecke und Zeit ab dem Start der Messung.")
                    .font(.caption).foregroundStyle(muted)
            }
            DetailSection("Antrieb", icon: "gearshape.2", columns: columns, values: [
                reading(.rearRPM, "Drehzahl am Heckmotor", "U/min"),
                reading(.rearWinding1, "Heckmotor · Wicklung 1", "°C", 1),
                reading(.rearWinding2, "Heckmotor · Wicklung 2", "°C", 1),
                reading(.rearInverterVoltage, "Spannung am Heckinverter", "V", 1),
                reading(.frontTorque, "Drehmoment Vorderachse", "Nm"),
                reading(.power, "Akkuleistung", "kW", 1)
            ])
        }
    }

    private func reading(_ metric: Metric, _ label: String, _ unit: String, _ digits: Int = 0) -> DetailValue {
        DetailValue(label, model.readings[metric]?.value, unit, digits,
                    isLastReading: model.phase == .live && model.isLastReading(metric))
    }
}

private struct DetailSection: View {
    let title: String
    let icon: String
    let columns: Int
    let values: [DetailValue]

    init(_ title: String, icon: String, columns: Int, values: [DetailValue]) {
        self.title = title
        self.icon = icon
        self.columns = columns
        self.values = values
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            DetailGrid(columns: columns, values: values)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
}

private struct DetailGrid: View {
    let columns: Int
    let values: [DetailValue]

    var body: some View {
        LazyVGrid(columns: detailColumns(columns), alignment: .leading, spacing: 8) {
            ForEach(values) { metric in
                VStack(alignment: .leading, spacing: 5) {
                    Text(metric.title).font(.caption.weight(.medium)).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(number(metric.value, digits: metric.digits))
                            .font(.title3.weight(.semibold)).monospacedDigit()
                        if metric.value != nil { Text(metric.unit).font(.caption).foregroundStyle(muted) }
                    }
                    if metric.isLastReading { lastReadingLabel }
                }
                .frame(maxWidth: .infinity, minHeight: 55, alignment: .topLeading)
                .padding(9)
                .background(panelBorder.opacity(0.3), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private func detailColumns(_ count: Int) -> [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
}
