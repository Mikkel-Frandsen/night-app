import Foundation

struct SavedPurifier: Codable, Hashable {
    enum Action: String, Codable, CaseIterable {
        case sleep, medium, turbo, turnOff

        var title: String {
            switch self {
            case .sleep: "Sleep"
            case .medium: "Medium"
            case .turbo: "Turbo"
            case .turnOff: "Turn Off"
            }
        }
    }

    let id: String
    var name: String
    var action = Action.sleep
}

/// Controls a Philips AC0650 through Philips' cloud, because it doesn't answer on the local network.
final class PhilipsPurifier: PurifierControl {
    let account: PhilipsAccount

    init(ids: PhilipsIDs) { account = PhilipsAccount(ids: ids) }

    func apply(_ purifier: SavedPurifier) async throws -> String {
        let session = try await account.validSession()
        let signature = try await account.signature(for: session)
        let connection = PurifierConnection(purifierID: purifier.id, session: session, signature: signature)
        defer { connection.close() }
        try await connection.open()

        // Ask for the state, send what's still missing, and repeat until the purifier says it's done.
        for _ in 0..<8 {
            try connection.requestState()
            try await connection.wait(seconds: 2) { connection.state.isOn != nil }
            let state = connection.state
            if state.matches(purifier.action) { return purifier.action == .turnOff ? "Off" : purifier.action.title }
            switch purifier.action {
            case .turnOff: try connection.setPower(false)
            case .sleep, .medium, .turbo:
                if state.isOn != true { try connection.setPower(true) }
                if let mode = PurifierState.mode(purifier.action) { try connection.setMode(mode) }
            }
            connection.forgetState()
            try await Task.sleep(for: .seconds(1))
        }
        throw PhilipsError.failed(step: "waiting for the purifier", reason: "it didn't confirm the change")
    }
}

struct PurifierState: Equatable {
    static let modeKey = "D0310C"
    static let powerKey = "D0310D"

    var isOn: Bool?
    var mode: Int?

    /// The AC0650 has these three speeds and no automatic mode.
    static func mode(_ action: SavedPurifier.Action) -> Int? {
        switch action {
        case .sleep: 17
        case .medium: 1
        case .turbo: 18
        case .turnOff: nil
        }
    }

    func matches(_ action: SavedPurifier.Action) -> Bool {
        action == .turnOff ? isOn == false : isOn == true && mode == Self.mode(action)
    }

    mutating func update(from message: [String: Any]) {
        guard let properties = (message["data"] as? [String: Any])?["properties"] as? [String: Any] else { return }
        if let power = properties[Self.powerKey] as? Int { isOn = power != 0 }
        if let mode = properties[Self.modeKey] as? Int { self.mode = mode }
    }
}

/// One short connection to the message service (MQTT 3.1.1 over a web socket) that Philips' app uses.
final class PurifierConnection {
    private(set) var state = PurifierState()

    private let thing: String
    private let clientID: String
    private let socket: URLSessionWebSocketTask
    private var buffer = Data()
    private var isReady = false
    private var failure: Error?

    init(purifierID: String, session: PhilipsAccount.Session, signature: String) {
        let id = purifierID.hasPrefix("da-") ? String(purifierID.dropFirst(3)) : purifierID
        thing = "da-\(id)"
        clientID = Self.clientID(user: session.userID, purifier: id)
        var request = URLRequest(url: URL(string: "wss://ats.prod.eu-da.iot.versuni.com/mqtt")!)
        for (name, value) in [
            "Sec-WebSocket-Protocol": "mqtt",
            "x-amz-customauthorizer-name": "CustomAuthorizer",
            "x-amz-customauthorizer-signature": signature,
            "token-header": "Bearer \(session.accessToken)",
            "tenant": "da",
            "content-type": "application/json",
        ] { request.setValue(value, forHTTPHeaderField: name) }
        socket = URLSession.shared.webSocketTask(with: request)
    }

    func open() async throws {
        socket.resume()
        Task { await receive() }
        try send(MQTT.connect(clientID: clientID))
        try await wait(seconds: 12) { isReady }
        guard isReady else { throw PhilipsError.failed(step: "connecting", reason: "no answer") }
    }

    func close() {
        socket.cancel(with: .normalClosure, reason: nil)
    }

    func requestState() throws { try command("getPort", port: "Status", [:]) }
    func setMode(_ mode: Int) throws { try command("setPort", port: "Control", [PurifierState.modeKey: mode]) }

    func setPower(_ on: Bool) throws {
        try publish("$aws/things/\(thing)/shadow/update", ["state": ["desired": ["powerOn": on]]])
    }

    func forgetState() { state = PurifierState() }

    /// Returns when the condition is met or the time is up. Throws if the connection breaks.
    func wait(seconds: Double, until isMet: () -> Bool) async throws {
        let end = Date.now + seconds
        while !isMet(), Date.now < end {
            if let failure { throw failure }
            try await Task.sleep(for: .milliseconds(100))
        }
        if let failure { throw failure }
    }

    static func clientID(user: String?, purifier: String) -> String {
        guard let user, let id = UUID(uuidString: user) ?? UUID(uuidString: dashed(user)) else {
            return "client-\(purifier)_night"
        }
        return "\(id.uuidString.lowercased())_\(purifier)_night"
    }

    private static func dashed(_ hex: String) -> String {
        guard hex.count == 32 else { return hex }
        var parts: [Substring] = []
        var rest = Substring(hex)
        for length in [8, 4, 4, 4, 12] {
            parts.append(rest.prefix(length))
            rest = rest.dropFirst(length)
        }
        return parts.joined(separator: "-")
    }

    private func command(_ name: String, port: String, _ properties: [String: Any]) throws {
        try publish("da_ctrl/\(thing)/to_ncp", [
            "cid": String(format: "%08x", UInt32.random(in: .min ... .max)),
            "time": Date.now.formatted(.iso8601),
            "type": "command",
            "cn": name,
            "ct": "mobile",
            "data": ["portName": port, "properties": properties],
        ])
    }

    private func publish(_ topic: String, _ message: [String: Any]) throws {
        try send(MQTT.publish(topic: topic, JSONSerialization.data(withJSONObject: message)))
    }

    private func send(_ packet: Data) throws {
        if let failure { throw failure }
        socket.send(.data(packet)) { [weak self] error in
            guard let error else { return }
            let reason = error.localizedDescription
            Task { @MainActor [weak self] in self?.fail("sending", reason) }
        }
    }

    private func receive() async {
        do {
            while true {
                guard case .data(let data) = try await socket.receive() else { continue }
                buffer.append(data)
                while let packet = MQTT.nextPacket(in: &buffer) { try handle(packet) }
            }
        } catch {
            let status = (socket.response as? HTTPURLResponse)?.statusCode
            fail("connected", error.localizedDescription + (status.map { ", HTTP \($0)" } ?? ""))
        }
    }

    private func handle(_ packet: MQTT.Packet) throws {
        switch packet {
        case .connected(let code):
            guard code == 0 else { return fail("connecting", "refused with code \(code)") }
            try send(MQTT.subscribe(topic: "da_ctrl/\(thing)/from_ncp"))
        case .subscribed(let code):
            guard code < 0x80 else { return fail("connecting", "the purifier isn't available to this account") }
            isReady = true
        case .message(let payload):
            for object in JSONSplitter.objects(in: payload) { state.update(from: object) }
        case .other:
            break
        }
    }

    private func fail(_ step: String, _ reason: String) {
        failure = failure ?? PhilipsError.failed(step: step, reason: reason)
    }
}

/// The few MQTT 3.1.1 packets that Night needs, all at quality of service 0.
enum MQTT {
    enum Packet: Equatable {
        case connected(code: UInt8)
        case subscribed(code: UInt8)
        case message(Data)
        case other
    }

    static func connect(clientID: String) -> Data {
        // Protocol level 4, clean session, 60 seconds keep-alive.
        packet(0x10, string("MQTT") + Data([4, 2, 0, 60]) + string(clientID))
    }

    static func subscribe(topic: String) -> Data {
        packet(0x82, Data([0, 1]) + string(topic) + Data([0]))
    }

    static func publish(topic: String, _ payload: Data) -> Data {
        packet(0x30, string(topic) + payload)
    }

    /// Takes the first whole packet out of the buffer, or returns nil if it hasn't all arrived.
    static func nextPacket(in buffer: inout Data) -> Packet? {
        let bytes = [UInt8](buffer)
        var length = 0, shift = 0, start = 1
        while true {
            guard start < bytes.count, shift < 28 else { return nil }
            let byte = bytes[start]
            length |= Int(byte & 0x7F) << shift
            shift += 7
            start += 1
            if byte & 0x80 == 0 { break }
        }
        guard bytes.count >= start + length else { return nil }
        let body = Array(bytes[start..<start + length])
        buffer = Data(bytes[(start + length)...])

        switch bytes[0] >> 4 {
        case 2 where body.count >= 2: return .connected(code: body[1])
        case 9 where body.count >= 3: return .subscribed(code: body[2])
        case 3 where body.count >= 2:
            let hasID = bytes[0] & 0x06 != 0
            let skip = 2 + Int(body[0]) << 8 + Int(body[1]) + (hasID ? 2 : 0)
            return body.count >= skip ? .message(Data(body[skip...])) : .other
        default: return .other
        }
    }

    private static func string(_ text: String) -> Data {
        let bytes = Data(text.utf8)
        return Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)]) + bytes
    }

    private static func packet(_ type: UInt8, _ body: Data) -> Data {
        var header = Data([type])
        var left = body.count
        repeat {
            let byte = UInt8(left & 0x7F)
            left >>= 7
            header.append(left > 0 ? byte | 0x80 : byte)
        } while left > 0
        return header + body
    }
}

/// Philips sometimes sends several JSON objects in one message, with nothing between them.
enum JSONSplitter {
    static func objects(in data: Data) -> [[String: Any]] {
        var result: [[String: Any]] = []
        var depth = 0, start = 0, inString = false, escaped = false
        let bytes = [UInt8](data)
        for (index, byte) in bytes.enumerated() {
            if inString {
                if escaped { escaped = false } else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "{"):
                if depth == 0 { start = index }
                depth += 1
            case UInt8(ascii: "}"):
                depth -= 1
                if depth == 0, let object = try? JSONSerialization.jsonObject(with: Data(bytes[start...index])) {
                    result.append(object as? [String: Any] ?? [:])
                }
            default: break
            }
        }
        return result
    }
}
