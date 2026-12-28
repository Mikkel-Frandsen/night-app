import CoreBluetooth

/// The parts of the Hue Bluetooth protocol that Night uses. Philips doesn't document it. These come
/// from https://github.com/flip-dots/HueBLE and
/// https://gist.github.com/shinyquagsire23/f7907fdf6b470200702e75a30135caf3
enum Hue {
    /// Advertised by every Hue bulb. Also holds the name.
    static let configService = CBUUID(string: "FE0F")
    static let name = CBUUID(string: "97FE6561-0003-4F62-86E9-B71EE2DA3D22")

    static let lightService = CBUUID(string: "932C32BD-0000-47A2-835A-A8D455B859DD")
    /// One byte: 1 is on, 0 is off.
    static let power = CBUUID(string: "932C32BD-0002-47A2-835A-A8D455B859DD")
    /// One byte: 1...254.
    static let brightness = CBUUID(string: "932C32BD-0003-47A2-835A-A8D455B859DD")

    /// Several settings in one write, each as type, length and value.
    static let combined = CBUUID(string: "932C32BD-0007-47A2-835A-A8D455B859DD")

    /// Turns the light on at a brightness in one go, so a light that was off doesn't flash at its old one.
    static func onPacket(_ brightness: UInt8) -> [UInt8] {
        [1, 1, 1, 2, 1, brightness]
    }

    static func brightnessByte(_ level: Double) -> UInt8 {
        UInt8(min(max((level * 254).rounded(), 1), 254))
    }
}

enum HueError: LocalizedError, Equatable {
    case bluetoothOff
    case notAllowed
    case unsupported
    case forgotten
    case unreachable
    case pairing(String)
    case failed(step: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .bluetoothOff:
            "Bluetooth is off. Turn it on in Settings, then try again."
        case .notAllowed:
            "Night isn't allowed to use Bluetooth. Allow it in Settings > Apps > Night."
        case .unsupported:
            "This device doesn't support Bluetooth."
        case .forgotten:
            "This iPhone no longer knows the light. Remove it in Settings and add it again."
        case .unreachable:
            "Can't reach the light. Check that its switch is on and that it's nearby."
        case .pairing(let reason):
            "The light refused to pair. Make it discoverable in the Hue app, then add it again. (\(reason))"
        case .failed(let step, let reason):
            "The light stopped responding while \(step). (\(reason))"
        }
    }
}

struct FoundLight: Identifiable, Hashable {
    let id: UUID
    let name: String
}

/// Finds Hue bulbs and controls them directly over Bluetooth, without a Hue Bridge.
@Observable
final class HueBluetooth: NSObject, LightControl {
    private(set) var found: [FoundLight] = []

    /// Created on first use, because creating it makes iOS ask for Bluetooth permission.
    @ObservationIgnored private lazy var central = CBCentralManager(delegate: self, queue: nil)
    @ObservationIgnored private var connections: [UUID: HueConnection] = [:]

    /// Lists nearby bulbs in `found` until the task is cancelled.
    func search() async throws {
        try await waitUntilReady()
        found = []
        // A bulb that is already connected to this iPhone, such as by the Hue app, may not advertise.
        for peripheral in central.retrieveConnectedPeripherals(withServices: [Hue.configService, Hue.lightService]) {
            add(peripheral, name: peripheral.name)
        }
        central.scanForPeripherals(withServices: [Hue.configService])
        defer { central.stopScan() }
        while true { try await Task.sleep(for: .seconds(60)) }
    }

    /// Connects to a bulb for the first time. Reading its state makes iOS show the pairing request.
    func pair(_ light: FoundLight) async throws -> SavedLight {
        try await withConnection(to: light.id) { connection in
            _ = try await connection.read(Hue.power, while: "pairing", timeout: .seconds(45))
            let name = try? await connection.read(Hue.name, while: "reading its name")
            return SavedLight(id: light.id, name: name.flatMap { String(data: $0, encoding: .utf8) } ?? light.name)
        }
    }

    func apply(_ light: SavedLight) async throws -> LightResult {
        try await withConnection(to: light.id) { connection in
            switch light.action {
            case .turnOff:
                try await connection.write([0], to: Hue.power, while: "turning off")
                return .turnedOff
            case .dim:
                let level = Hue.brightnessByte(light.brightness)
                do {
                    try await connection.write(Hue.onPacket(level), to: Hue.combined, while: "dimming")
                } catch HueError.failed {
                    // Some lights lack the combined control.
                    try await connection.write([1], to: Hue.power, while: "turning on")
                    try await connection.write([level], to: Hue.brightness, while: "dimming")
                }
                return .dimmed(light.brightness)
            }
        }
    }

    /// Turns the light on at the brightness it last had.
    func turnOn(_ light: SavedLight) async throws {
        try await withConnection(to: light.id) { connection in
            try await connection.write([1], to: Hue.power, while: "turning on")
        }
    }

    private func withConnection<T>(to id: UUID, _ work: (HueConnection) async throws -> T) async throws -> T {
        try await waitUntilReady()
        while connections[id] != nil { try await Task.sleep(for: .milliseconds(100)) }
        guard let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first else {
            throw HueError.forgotten
        }
        let connection = HueConnection(peripheral, central: central)
        connections[id] = connection
        do {
            try await connection.open()
            let result = try await work(connection)
            await connection.close()
            connections[id] = nil
            return result
        } catch {
            await connection.close()
            connections[id] = nil
            throw error
        }
    }

    private func waitUntilReady() async throws {
        var checks = 0
        while true {
            switch central.state {
            case .poweredOn: return
            case .poweredOff: throw HueError.bluetoothOff
            case .unauthorized: throw HueError.notAllowed
            case .unsupported: throw HueError.unsupported
            default: break
            }
            // Wait as long as it takes for an answer to the permission request.
            if CBCentralManager.authorization != .notDetermined { checks += 1 }
            if checks > 50 { throw HueError.failed(step: "starting Bluetooth", reason: "no answer from iOS") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func add(_ peripheral: CBPeripheral, name: String?) {
        guard !found.contains(where: { $0.id == peripheral.identifier }) else { return }
        found.append(FoundLight(id: peripheral.identifier, name: name ?? "Hue light"))
    }
}

extension HueBluetooth: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {}

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        add(peripheral, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connections[peripheral.identifier]?.finish(.success(nil))
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connections[peripheral.identifier]?.disconnected(error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connections[peripheral.identifier]?.disconnected(error)
    }
}

/// One connection to one bulb. Turns CoreBluetooth's callbacks into one awaited step at a time.
final class HueConnection: NSObject, CBPeripheralDelegate {
    private let peripheral: CBPeripheral
    private let central: CBCentralManager
    private var waiting: CheckedContinuation<Data?, Error>?
    private var step = ""
    private var servicesLeft = 0

    init(_ peripheral: CBPeripheral, central: CBCentralManager) {
        self.peripheral = peripheral
        self.central = central
        super.init()
        peripheral.delegate = self
    }

    func open() async throws {
        // CoreBluetooth never gives up on connecting, so the timeout is what finds a missing bulb.
        try await perform("connecting", timeout: .seconds(12), timeoutError: .unreachable) {
            central.connect(peripheral)
        }
        try await perform("looking up its controls") {
            peripheral.discoverServices([Hue.lightService, Hue.configService])
        }
    }

    func close() async {
        guard peripheral.state == .connected else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        _ = try? await perform("disconnecting", timeout: .seconds(2)) {
            central.cancelPeripheralConnection(peripheral)
        }
    }

    func read(_ id: CBUUID, while step: String, timeout: Duration = .seconds(8)) async throws -> Data {
        let characteristic = try find(id, step)
        return try await perform(step, timeout: timeout) { peripheral.readValue(for: characteristic) } ?? Data()
    }

    func write(_ bytes: [UInt8], to id: CBUUID, while step: String) async throws {
        let characteristic = try find(id, step)
        try await perform(step) { peripheral.writeValue(Data(bytes), for: characteristic, type: .withResponse) }
    }

    func finish(_ result: Result<Data?, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    func disconnected(_ error: Error?) {
        finish(.failure(translate(error) ?? HueError.failed(step: step, reason: "it disconnected")))
    }

    private func find(_ id: CBUUID, _ step: String) throws -> CBCharacteristic {
        for service in peripheral.services ?? [] {
            if let match = service.characteristics?.first(where: { $0.uuid == id }) { return match }
        }
        throw HueError.failed(step: step, reason: "control \(id.uuidString.prefix(13)) is missing")
    }

    @discardableResult
    private func perform(_ step: String, timeout: Duration = .seconds(8), timeoutError: HueError? = nil,
                         start: () -> Void) async throws -> Data? {
        self.step = step
        let timer = Task {
            try await Task.sleep(for: timeout)
            finish(.failure(timeoutError ?? HueError.failed(step: step, reason: "no answer")))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            start()
        }
    }

    /// Keeps the error code in the message, so a failed test on a real bulb says what went wrong.
    private func translate(_ error: Error?) -> HueError? {
        guard let error = error as NSError? else { return nil }
        let reason = "\(error.localizedDescription) \(error.domain) \(error.code)"
        let pairingCodes: [Int]
        switch error.domain {
        case CBATTErrorDomain:
            pairingCodes = [CBATTError.insufficientAuthentication, .insufficientEncryption, .insufficientAuthorization]
                .map(\.rawValue)
        case CBErrorDomain:
            pairingCodes = [CBError.peerRemovedPairingInformation, .encryptionTimedOut].map(\.rawValue)
        default:
            pairingCodes = []
        }
        return pairingCodes.contains(error.code) ? .pairing(reason) : .failed(step: step, reason: reason)
    }

    private func finish(_ error: Error?, value: Data? = nil) {
        finish(translate(error).map { .failure($0) } ?? .success(value))
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        guard error == nil, !services.isEmpty else {
            finish(.failure(translate(error) ?? HueError.failed(step: step, reason: "no Hue services")))
            return
        }
        servicesLeft = services.count
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        servicesLeft -= 1
        if error != nil || servicesLeft == 0 { finish(error) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        finish(error, value: characteristic.value)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        finish(error)
    }
}
