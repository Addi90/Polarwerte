import CoreBluetooth
import Foundation

struct Adapter: Identifiable, Equatable {
    let id: UUID
    let name: String
}

@MainActor
final class BLEAdapter: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    enum Event {
        case scanning, scanFinished, connecting(Adapter), ready, closed(String)
    }

    enum Failure: Error {
        case disconnected, busy
    }

    private struct UART {
        let service: CBUUID
        let receive: [CBUUID]
        let send: [CBUUID]

        init(_ service: String, _ receive: [String], _ send: [String]) {
            self.service = CBUUID(string: service)
            self.receive = receive.map(CBUUID.init(string:))
            self.send = send.map(CBUUID.init(string:))
        }
    }

    private static let profiles = [
        UART("FFF0", ["FFF1"], ["FFF2", "FFF1"]),
        UART("FFE0", ["FFE1"], ["FFE2", "FFE1"]),
        UART("18F0", ["2AF0", "2AF1"], ["2AF1", "2AF0"]),
        UART("6E400001-B5A3-F393-E0A9-E50E24DCCA9E", ["6E400003-B5A3-F393-E0A9-E50E24DCCA9E"],
             ["6E400002-B5A3-F393-E0A9-E50E24DCCA9E"])
    ]

    var onEvent: ((Event) -> Void)?
    var onDiscovery: ((Adapter) -> Void)?
    private var central: CBCentralManager?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var cancellingConnections: Set<UUID> = []
    private var queuedAdapter: Adapter?
    private var awaitingPower = false
    private var scanning = false
    private var channels: [CBService] = []
    private var receive: CBCharacteristic?
    private var send: CBCharacteristic?
    private var deadline: Task<Void, Never>?
    private var commandDeadline: Task<Void, Never>?
    private var pending: CheckedContinuation<String, Error>?
    private var buffer = ELMPromptBuffer()

    func startScan() {
        stop()
        discovered.removeAll()
        guard let central else {
            awaitingPower = true
            onEvent?(.scanning)
            central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            setDeadline(seconds: 15) { $0.fail("Bluetooth antwortet nicht.") }
            return
        }
        if central.state == .poweredOn {
            scan(using: central)
        } else {
            report(central.state)
        }
    }

    func connect(to adapter: Adapter) {
        guard let central, let device = discovered[adapter.id] else {
            fail("Adapter nicht mehr erreichbar. Starte die Suche erneut.")
            return
        }
        guard central.state == .poweredOn else {
            report(central.state)
            return
        }
        let isCancelling = cancellingConnections.contains(adapter.id)
        guard isCancelling || device.state == .disconnected else {
            fail("Der Adapter trennt sich noch. Versuche es gleich erneut.")
            return
        }
        finishScan(notify: false)
        onEvent?(.connecting(adapter))
        setDeadline(seconds: 15) { $0.fail("Der Adapter hat beim Verbinden nicht geantwortet.") }
        if isCancelling {
            queuedAdapter = adapter
            return
        }
        queuedAdapter = nil
        peripheral = device
        device.delegate = self
        central.connect(device)
    }

    func stop() {
        awaitingPower = false
        queuedAdapter = nil
        finishScan(notify: false)
        if let peripheral {
            peripheral.delegate = nil
            if peripheral.state != .disconnected {
                cancellingConnections.insert(peripheral.identifier)
                central?.cancelPeripheralConnection(peripheral)
            }
        }
        peripheral = nil
        channels.removeAll()
        receive = nil
        send = nil
        complete(.failure(Failure.disconnected))
    }

    func request(_ command: String) async throws -> String {
        try Task.checkCancellation()
        guard let peripheral, let send, receive?.isNotifying == true else { throw Failure.disconnected }
        guard pending == nil else { throw Failure.busy }
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            buffer = ELMPromptBuffer()
            let type: CBCharacteristicWriteType = send.properties.contains(.write) ? .withResponse : .withoutResponse
            let data = Data((command + "\r").utf8)
            guard data.count <= peripheral.maximumWriteValueLength(for: type) else {
                fail("Der Adapter kann die OBD-Kommandos nicht übertragen.")
                return
            }
            peripheral.writeValue(data, for: send, type: type)
            commandDeadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                self?.fail("Keine Antwort vom Adapter. Verbinde ihn erneut.")
            }
        }
    }

    private func scan(using central: CBCentralManager) {
        awaitingPower = false
        scanning = true
        onEvent?(.scanning)
        central.scanForPeripherals(withServices: nil)
        setDeadline(seconds: 12) { $0.finishScan(notify: true) }
    }

    private func finishScan(notify: Bool) {
        deadline?.cancel()
        deadline = nil
        if scanning { central?.stopScan() }
        scanning = false
        if notify { onEvent?(.scanFinished) }
    }

    private func setDeadline(seconds: Int, action: @escaping (BLEAdapter) -> Void) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            if let self { action(self) }
        }
    }

    private func fail(_ message: String) {
        stop()
        onEvent?(.closed(message))
    }

    private func report(_ state: CBManagerState) {
        switch state {
        case .unauthorized: fail("Erlaube Polarwerte den Bluetooth-Zugriff in den Systemeinstellungen.")
        case .unsupported: fail("Bluetooth Low Energy ist auf diesem Gerät nicht verfügbar.")
        case .poweredOff: fail("Bluetooth ist ausgeschaltet.")
        default: fail("Bluetooth ist gerade nicht verfügbar. Versuche es erneut.")
        }
    }

    private func complete(_ result: Result<String, Error>) {
        commandDeadline?.cancel()
        commandDeadline = nil
        let continuation = pending
        pending = nil
        buffer = ELMPromptBuffer()
        continuation?.resume(with: result)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if awaitingPower { scan(using: central) }
            if let queuedAdapter, !cancellingConnections.contains(queuedAdapter.id) {
                connect(to: queuedAdapter)
            }
        case .unknown:
            break
        case .resetting:
            cancellingConnections.removeAll()
        default:
            cancellingConnections.removeAll()
            if awaitingPower || scanning || peripheral != nil || queuedAdapter != nil {
                report(central.state)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning, advertisementData[CBAdvertisementDataIsConnectable] as? Bool != false else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? device.name
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let knownService = advertised.contains { uuid in Self.profiles.contains { $0.service == uuid } }
        let knownName = ["obd", "elm", "vgate", "vlink", "veepeak", "icar", "carista", "wican", "viecar"]
            .contains { name?.localizedCaseInsensitiveContains($0) == true }
        guard knownService || knownName else { return }
        discovered[device.identifier] = device
        onDiscovery?(Adapter(id: device.identifier, name: name ?? "OBD2-Adapter"))
    }

    func centralManager(_ central: CBCentralManager, didConnect device: CBPeripheral) {
        guard device === peripheral else { return }
        device.discoverServices(Self.profiles.map(\.service))
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect device: CBPeripheral, error: Error?) {
        if finishCancellation(for: device) { return }
        if device === peripheral { fail("Bluetooth-Verbindung fehlgeschlagen. Prüfe, ob eine andere App den Adapter nutzt.") }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral device: CBPeripheral, error: Error?) {
        if finishCancellation(for: device) { return }
        if device === peripheral { fail("Bluetooth-Verbindung zum Adapter unterbrochen.") }
    }

    private func finishCancellation(for device: CBPeripheral) -> Bool {
        guard cancellingConnections.remove(device.identifier) != nil else { return false }
        if let adapter = queuedAdapter, adapter.id == device.identifier {
            queuedAdapter = nil
            connect(to: adapter)
        }
        return true
    }

    func peripheral(_ device: CBPeripheral, didDiscoverServices error: Error?) {
        guard device === peripheral else { return }
        guard error == nil, let services = device.services else {
            fail("Der Adapter stellt keinen lesbaren Bluetooth-Dienst bereit.")
            return
        }
        channels = Self.profiles.compactMap { profile in services.first { $0.uuid == profile.service } }
        discoverNextChannel(on: device)
    }

    private func discoverNextChannel(on device: CBPeripheral) {
        guard let service = channels.first else {
            fail("Dieser Adapter stellt keinen unterstützten BLE-OBD2-Dienst bereit.")
            return
        }
        channels.removeFirst()
        device.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ device: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard device === peripheral else { return }
        let characteristics = service.characteristics ?? []
        guard error == nil, let profile = Self.profiles.first(where: { $0.service == service.uuid }),
              let rx = profile.receive.lazy.compactMap({ id in
                  characteristics.first { $0.uuid == id && !$0.properties.intersection([.notify, .indicate]).isEmpty }
              }).first,
              let tx = profile.send.lazy.compactMap({ id in
                  characteristics.first { $0.uuid == id && !$0.properties.intersection([.write, .writeWithoutResponse]).isEmpty }
              }).first else {
            discoverNextChannel(on: device)
            return
        }
        receive = rx
        send = tx
        device.setNotifyValue(true, for: rx)
    }

    func peripheral(_ device: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard device === peripheral, characteristic === receive else { return }
        guard error == nil, characteristic.isNotifying else {
            fail("Der Adapter hat die Bluetooth-Datenfreigabe abgelehnt.")
            return
        }
        deadline?.cancel()
        deadline = nil
        onEvent?(.ready)
    }

    func peripheral(_ device: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard device === peripheral, characteristic === receive, pending != nil else { return }
        guard error == nil, let data = characteristic.value else {
            fail("Die Antwort des Adapters konnte nicht gelesen werden.")
            return
        }
        if let reply = buffer.receive(data) {
            complete(.success(reply))
        } else if buffer.count > 4_096 {
            fail("Der Adapter hat eine ungültige Antwort geliefert.")
        }
    }

    func peripheral(_ device: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if device === peripheral, characteristic === send, error != nil {
            fail("Das OBD-Kommando konnte nicht an den Adapter gesendet werden.")
        }
    }
}
