import Foundation
import Testing

struct BuildTests {
    /// iOS terminates an app that opens Bluetooth without this text.
    @Test func explainsWhyItUsesBluetooth() {
        let text = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String
        #expect(text?.isEmpty == false)
    }
}
