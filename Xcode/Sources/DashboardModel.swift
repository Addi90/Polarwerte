import Foundation
import SwiftUI

struct Sample {
    let value: Double
    let time: Date
}

@MainActor
final class DashboardModel: ObservableObject {
    enum Phase {
        case idle, scanning, connecting, adapter, live, demo
    }

    enum Page: CaseIterable {
        case overview, energy, drive, report
    }

    private struct AdapterSetupFailure: Error {
        let command: String
    }

    @Published var page: Page = .overview
    @Published private(set) var moduleReport = ModuleReport()
    @Published private(set) var scanningModules = false
    @Published private(set) var recordingTrip = false
    @Published private(set) var trip = TripMeasurement()
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var adapters: [Adapter] = []
    @Published private(set) var adapterName: String?
    @Published private(set) var message: String?
    @Published private(set) var readings: [Metric: Sample] = [:]
    @Published private(set) var powerHistory: [Sample] = []
    @Published private(set) var lastVehicleReply: Date?
    @Published private(set) var vehicleReport: VehicleReport?

    private let bluetooth = BLEAdapter()
    private var worker: Task<Void, Never>?
    private var activeRoute: DiagnosticRoute?
    private var selectedAdapter: Adapter?
    private var pausedAdapter: Adapter?
    private var measurementAdapterID: UUID?
    private var connectionStartedAt: Date?
    private var scanID = UUID()

    init() {
        bluetooth.onEvent = { [weak self] event in self?.handle(event) }
        bluetooth.onDiscovery = { [weak self] adapter in
            guard let self else { return }
            adapters.removeAll { $0.id == adapter.id }
            adapters.append(adapter)
            adapters.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func findAdapters() {
        stop()
        adapters.removeAll()
        bluetooth.startScan()
    }

    func closePicker() {
        if phase == .scanning { stop() }
    }

    func connect(to adapter: Adapter) { bluetooth.connect(to: adapter) }

    func pauseForBackground() {
        if let selectedAdapter {
            stop()
            pausedAdapter = selectedAdapter
            message = "Messung pausiert, weil Polarwerte im Hintergrund war."
        } else if phase == .scanning || phase == .demo {
            stop()
        }
    }

    func resumeFromBackground() {
        guard let adapter = pausedAdapter else { return }
        pausedAdapter = nil
        connect(to: adapter)
        if phase == .connecting {
            message = "Messung war pausiert. Der Adapter wird erneut verbunden …"
        }
    }

    func stop() {
        worker?.cancel()
        worker = nil
        selectedAdapter = nil
        pausedAdapter = nil
        bluetooth.stop()
        activeRoute = nil
        connectionStartedAt = nil
        cancelModuleScan()
        cancelReport()
        recordingTrip = false
        if phase == .demo { resetMeasurements() }
        phase = .idle
        adapterName = nil
        message = nil
    }

    func isLastReading(_ metric: Metric, at now: Date = Date()) -> Bool {
        guard phase != .demo, let sample = readings[metric] else { return false }
        guard let connectionStartedAt, sample.time >= connectionStartedAt else { return true }
        if metric != .supply && phase != .live { return true }
        let lifetime: TimeInterval
        switch metric {
        case .health: lifetime = 135
        case .charge, .voltage, .current, .power, .coolant, .supply, .speed: lifetime = 14
        default: lifetime = 22
        }
        return now.timeIntervalSince(sample.time) >= lifetime
    }

    func startDemo() {
        stop()
        measurementAdapterID = nil
        resetMeasurements()
        phase = .demo
        let now = Date()
        powerHistory = (0..<45).map { index in
            Sample(value: demoPower(Double(index)), time: now.addingTimeInterval(Double(index - 45)))
        }
        simulateModules(at: now)
        updateDemo(tick: 45, now: now)
        worker = Task { [weak self] in
            var tick = 46.0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.updateDemo(tick: tick, now: Date())
                tick += 1
            }
        }
    }

    private func resetMeasurements() {
        readings.removeAll()
        powerHistory.removeAll()
        lastVehicleReply = nil
        moduleReport = ModuleReport()
        trip = TripMeasurement()
    }

    private func handle(_ event: BLEAdapter.Event) {
        switch event {
        case .scanning:
            phase = .scanning
        case .scanFinished:
            phase = .idle
            message = adapters.isEmpty ? "Kein Adapter gefunden. Prüfe, ob er eingesteckt und für Bluetooth sichtbar ist." : nil
        case .connecting(let adapter):
            selectedAdapter = adapter
            if measurementAdapterID != adapter.id {
                resetMeasurements()
                measurementAdapterID = adapter.id
            }
            adapterName = adapter.name
            message = nil
            phase = .connecting
        case .ready:
            connectionStartedAt = Date()
            phase = .adapter
            message = "OBD2-Adapter wird eingerichtet …"
            worker = Task { [weak self] in await self?.pollVehicle() }
        case .closed(let reason):
            stop()
            message = reason
        }
    }

    func startModuleScan() {
        if phase == .demo {
            simulateModules(at: Date())
            return
        }
        guard phase == .live, !scanningModules, vehicleReport?.status != .collecting else { return }
        scanID = UUID()
        moduleReport.beginScan()
        scanningModules = true
    }

    func cancelModuleScan() {
        guard scanningModules else { return }
        scanID = UUID()
        scanningModules = false
        moduleReport.finishedAt = Date()
    }

    func toggleTrip() {
        if recordingTrip {
            recordingTrip = false
        } else if phase == .demo || phase == .live {
            trip = TripMeasurement()
            recordingTrip = true
        }
    }

    var canStartReport: Bool {
        (phase == .live || phase == .demo) && !scanningModules && vehicleReport?.status != .collecting
    }

    func startReport() {
        guard canStartReport else { return }
        let now = Date()
        var report = VehicleReport(startedAt: now, adapterName: adapterName, simulated: phase == .demo, trip: trip)
        if phase == .demo {
            report.measurements = readings.mapValues(\.value)
            report.modules = moduleReport
            report.checked = VehicleReport.totalChecks
            report.finish(.complete, at: now)
        }
        vehicleReport = report
    }

    func cancelReport() {
        guard vehicleReport?.status == .collecting else { return }
        vehicleReport?.finish(.interrupted, at: Date())
    }

    private func pollVehicle() async {
        do {
            try await configure(PolestarProfile.setup)
            activeRoute = .battery
            message = "Warte auf den Polestar. Schalte das Fahrzeug ein."
            var preferredCharge = PolestarProfile.charge
            var preferredDisplayCharge = PolestarProfile.displayChargeReadings[0]
            var nextHealth = Date.distantPast
            var nextDisplayCharge = Date.distantPast
            var lastDetailPage: Page = .overview
            var nextDetail = Date.distantPast
            while !Task.isCancelled {
                if let report = vehicleReport, report.status == .collecting {
                    try await captureReport(report.id, preferredCharge: &preferredCharge,
                                            preferredDisplayCharge: &preferredDisplayCharge)
                    continue
                }
                var values: [Metric: Double] = [:]
                for reading in [PolestarProfile.voltage, PolestarProfile.current, PolestarProfile.coolant] {
                    values[reading.metric] = try await read(reading)
                }
                if let voltage = values[.voltage], let current = values[.current] {
                    let now = Date()
                    let power = voltage * current / 1_000
                    readings[.power] = Sample(value: power, time: now)
                    updatePower(power, at: now)
                }
                values[.charge] = try await readPreferred(&preferredCharge, from: PolestarProfile.chargeReadings)
                if Date() >= nextHealth {
                    let health = try await read(PolestarProfile.health)
                    values[.health] = health
                    nextHealth = Date().addingTimeInterval(health == nil ? 20 : 60)
                }
                let selected = page
                if selected != lastDetailPage {
                    nextDetail = .distantPast
                    lastDetailPage = selected
                }
                if recordingTrip || selected == .drive {
                    values[.speed] = try await read(PolestarProfile.speed)
                    if recordingTrip { trip.sample(speed: values[.speed], at: Date()) }
                }
                if !scanningModules && Date() >= nextDetail && (selected == .energy || selected == .drive) {
                    let extra = selected == .energy ? PolestarProfile.energyReadings : PolestarProfile.driveReadings
                    for reading in extra {
                        guard page == selected, !scanningModules, vehicleReport?.status != .collecting else { break }
                        values[reading.metric] = try await read(reading)
                    }
                    nextDetail = Date().addingTimeInterval(8)
                }
                if phase == .live && !scanningModules && vehicleReport?.status != .collecting
                    && (page == .overview || page == .energy) && Date() >= nextDisplayCharge {
                    let displayCharge = try await readPreferred(&preferredDisplayCharge,
                                                                from: PolestarProfile.displayChargeReadings)
                    values[.displayCharge] = displayCharge
                    nextDisplayCharge = Date().addingTimeInterval(displayCharge == nil ? 30 : 8)
                }
                let hasVehicleData = !values.isEmpty
                if let voltage = values[.dcVoltage], let current = values[.dcCurrent] {
                    readings[.dcPower] = Sample(value: voltage * current / 1_000, time: Date())
                }
                _ = try await readSupply()
                let now = Date()
                if let lastVehicleReply, let connectionStartedAt,
                   lastVehicleReply >= connectionStartedAt, now.timeIntervalSince(lastVehicleReply) < 14 {
                    phase = .live
                    message = nil
                } else {
                    phase = .adapter
                    message = "Keine Antwort vom Fahrzeug. Prüfe, ob der Polestar eingeschaltet ist und der Adapter das CAN-Profil unterstützt."
                }
                try await readModuleBatch()
                if vehicleReport?.status == .collecting { continue }
                let delay = scanningModules ? 1 : (hasVehicleData ? 3 : 6)
                try await Task.sleep(for: .seconds(delay))
            }
        } catch is CancellationError {
            return
        } catch let failure as AdapterSetupFailure {
            if !Task.isCancelled {
                handle(.closed("Der Adapter unterstützt das Polestar-CAN-Profil nicht (\(failure.command))."))
            }
        } catch {
            if !Task.isCancelled { handle(.closed("Die Messung wurde unterbrochen. Verbinde den Adapter erneut.")) }
        }
    }

    private func configure(_ commands: [String]) async throws {
        for command in commands {
            let reply = try await bluetooth.request(command)
            try Task.checkCancellation()
            guard ELMReply.lines(reply).contains("OK") else { throw AdapterSetupFailure(command: command) }
        }
    }

    private func route(to target: DiagnosticRoute) async throws {
        guard activeRoute != target else { return }
        try await configure(target.setup)
        activeRoute = target
    }

    private func read(_ reading: DiagnosticReading) async throws -> Double? {
        try await route(to: reading.route)
        let reply = try await bluetooth.request(reading.command)
        try Task.checkCancellation()
        guard let value = reading.decode(reply) else { return nil }
        let now = Date()
        readings[reading.metric] = Sample(value: value, time: now)
        recordVehicleReply(at: now)
        return value
    }

    private func readPreferred(_ preferred: inout DiagnosticReading,
                               from candidates: [DiagnosticReading]) async throws -> Double? {
        if let value = try await read(preferred) { return value }
        for reading in candidates where reading.did != preferred.did {
            guard let value = try await read(reading) else { continue }
            preferred = reading
            return value
        }
        return nil
    }

    private func readSupply() async throws -> Double? {
        let reply = try await bluetooth.request("ATRV")
        try Task.checkCancellation()
        guard let voltage = ELMReply.supply(reply) else { return nil }
        readings[.supply] = Sample(value: voltage, time: Date())
        return voltage
    }

    private func captureReport(_ id: UUID, preferredCharge: inout DiagnosticReading,
                               preferredDisplayCharge: inout DiagnosticReading) async throws {
        let charge = try await readPreferred(&preferredCharge, from: PolestarProfile.chargeReadings)
        guard isCapturingReport(id) else { return }
        vehicleReport?.record(charge, for: .charge)
        for reading in VehicleReport.diagnosticReadings {
            let value = try await read(reading)
            guard isCapturingReport(id) else { return }
            vehicleReport?.record(value, for: reading.metric)
        }
        let displayCharge = try await readPreferred(&preferredDisplayCharge, from: PolestarProfile.displayChargeReadings)
        guard isCapturingReport(id) else { return }
        vehicleReport?.record(displayCharge, for: .displayCharge)
        let supply = try await readSupply()
        guard isCapturingReport(id) else { return }
        vehicleReport?.record(supply, for: .supply)

        try await route(to: .battery)
        for (index, entry) in ModuleReport.queries.enumerated() {
            guard isCapturingReport(id) else { return }
            let (query, did) = entry
            let reply = try await bluetooth.request(DID.command(did))
            try Task.checkCancellation()
            guard isCapturingReport(id) else { return }
            if vehicleReport?.recordModule(reply, for: query, did: did) == true {
                recordVehicleReply(at: Date())
            }
            if index + 1 < ModuleReport.queries.count {
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        if isCapturingReport(id) {
            vehicleReport?.finish(.complete, at: Date())
        }
    }

    private func isCapturingReport(_ id: UUID) -> Bool {
        vehicleReport?.id == id && vehicleReport?.status == .collecting
    }

    private func readModuleBatch() async throws {
        guard scanningModules else { return }
        let id = scanID
        try await route(to: .battery)
        let end = min(moduleReport.processed + 6, ModuleReport.queries.count)
        while scanningModules, scanID == id, moduleReport.processed < end {
            let (query, did) = ModuleReport.queries[moduleReport.processed]
            let reply = try await bluetooth.request(DID.command(did))
            try Task.checkCancellation()
            guard scanningModules, scanID == id else { return }
            if moduleReport.record(reply, for: query, did: did) {
                recordVehicleReply(at: Date())
            }
            if moduleReport.processed < end {
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        if scanningModules, scanID == id, moduleReport.processed == ModuleReport.queries.count {
            scanningModules = false
            moduleReport.finishedAt = Date()
        }
    }

    private func simulateModules(at time: Date) {
        var report = ModuleReport()
        for (index, did) in ModuleReport.Query.voltages.identifiers.enumerated() {
            let base = 3_721 + Double(index % 5)
            report.voltages[did] = [base, base + 2, base - Double(index % 3), base + 1]
        }
        for (index, did) in ModuleReport.Query.temperatures.identifiers.enumerated() {
            let temperature = 24.0 + Double(index % 13) / 10
            report.temperatures[did] = [temperature, temperature + 0.2]
        }
        report.processed = ModuleReport.queries.count
        report.finishedAt = time
        moduleReport = report
    }

    private func recordVehicleReply(at time: Date) {
        lastVehicleReply = time
        if phase != .live {
            phase = .live
            message = nil
        }
    }

    private func updatePower(_ value: Double, at now: Date) {
        var history = powerHistory.filter { now.timeIntervalSince($0.time) <= 60 }
        history.append(Sample(value: value, time: now))
        powerHistory = history
    }

    private func updateDemo(tick: Double, now: Date) {
        let power = demoPower(tick)
        let voltage = 386 + sin(tick / 13) * 2
        let charge = 72.4 - (tick - 45).truncatingRemainder(dividingBy: 400) / 2_000
        let values: [Metric: Double] = [
            .charge: charge, .displayCharge: (charge + 1.6).rounded(),
            .health: 94.2, .voltage: voltage, .current: 1_000 * power / voltage,
            .power: power, .coolant: 24.6 + sin(tick / 17) / 4, .supply: 13.72,
            .coolantOutlet: 25.8, .batteryMaxTemp: 25.4, .chargeLimit: 94, .dischargeLimit: 238,
            .dcVoltage: 0, .dcCurrent: 0, .dcPower: 0, .chargerTemp: 28,
            .auxiliaryVoltage: 13.8, .auxiliaryCurrent: 0.8, .auxiliaryTemp: 22, .auxiliaryCharge: 86,
            .speed: 70 + 12 * sin(tick / 8), .odometer: 42_816, .rearRPM: 3_100 + 420 * sin(tick / 8),
            .rearWinding1: 48.4, .rearWinding2: 49, .rearInverterVoltage: voltage, .frontTorque: 94
        ]
        readings = values.mapValues { Sample(value: $0, time: now) }
        if recordingTrip { trip.sample(speed: values[.speed], at: now) }
        updatePower(power, at: now)
    }

    private func demoPower(_ tick: Double) -> Double {
        11 + 5.2 * sin(tick / 5.5) + 2.8 * cos(tick / 2.6) + 0.8 * sin(tick * 1.4)
    }
}
