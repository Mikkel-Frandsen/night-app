import Foundation
import Testing
@testable import NightApp

@MainActor
struct PhilipsTests {
    /// The expected bytes come from paho-mqtt.
    @Test func packetsMatchAnotherMQTTClient() {
        #expect(MQTT.connect(clientID: "abc") == hex("100f00044d5154540402003c0003616263"))
        #expect(MQTT.subscribe(topic: "a/b") == hex("820800010003612f6200"))
        #expect(MQTT.publish(topic: "a/b", Data(count: 200)) == hex("30cd010003612f62") + Data(count: 200))
    }

    @Test func readsPacketsThatArriveInPieces() {
        let message = MQTT.publish(topic: "a/b", Data("{}".utf8))
        var buffer = hex("20020000") + hex("9003000100") + message.prefix(4)
        #expect(MQTT.nextPacket(in: &buffer) == .connected(code: 0))
        #expect(MQTT.nextPacket(in: &buffer) == .subscribed(code: 0))
        #expect(MQTT.nextPacket(in: &buffer) == nil)
        buffer.append(message.dropFirst(4))
        #expect(MQTT.nextPacket(in: &buffer) == .message(Data("{}".utf8)))
        #expect(buffer.isEmpty)
    }

    @Test func readsTheStateFromJoinedMessages() {
        let text = #"{"data":{"properties":{"D0310D":2,"x":"}\"{"}}}{"data":{"properties":{"D0310C":17}}}"#
        var state = PurifierState()
        for object in JSONSplitter.objects(in: Data(text.utf8)) { state.update(from: object) }
        #expect(state == PurifierState(isOn: true, mode: 17))
        #expect(state.matches(.sleep))
        #expect(!state.matches(.turbo))
        #expect(!state.matches(.medium))
        #expect(!state.matches(.turnOff))
    }

    @Test func buildsTheClientIDPhilipsExpects() {
        let user = "00112233445566778899aabbccddeeff"
        #expect(PurifierConnection.clientID(user: user, purifier: "p")
            == "00112233-4455-6677-8899-aabbccddeeff_p_night")
        #expect(PurifierConnection.clientID(user: nil, purifier: "p") == "client-p_night")
    }

    @Test func readsTheIDsFromTheBuild() {
        #expect(PhilipsIDs("a, b,c\n")?.homeID == "c")
        #expect(PhilipsIDs("") == nil)
        #expect(PhilipsIDs(nil) == nil)
    }

    @Test func encodesAPlusInAnEmail() {
        #expect(PhilipsAccount.encode(["email": "a+b@c.dk"]) == "email=a%2Bb%40c.dk")
    }

    private func hex(_ text: String) -> Data {
        Data(stride(from: 0, to: text.count, by: 2).map { offset in
            let start = text.index(text.startIndex, offsetBy: offset)
            return UInt8(text[start..<text.index(start, offsetBy: 2)], radix: 16)!
        })
    }
}
