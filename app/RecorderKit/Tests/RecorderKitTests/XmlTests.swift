import XCTest
@testable import RecorderKit

final class XmlTests: XCTestCase {
    func testNamespacesAreDroppedAndFirstMatchWins() throws {
        let root = try XmlNode.parse(
            "<root xmlns:av=\"urn:x\"><device><friendlyName>first</friendlyName>"
            + "<av:X_TAG>value</av:X_TAG><deviceList><device><friendlyName>second</friendlyName></device></deviceList>"
            + "</device></root>")
        XCTAssertEqual(root.firstDescendantText("friendlyName"), "first")
        XCTAssertEqual(root.firstDescendantText("X_TAG"), "value")
        XCTAssertEqual(root.descendants("friendlyName").count, 2)
        XCTAssertNil(root.firstDescendant("missing"))
    }

    func testChildTextDropsControlCharactersAndFallsBackToTheDefault() throws {
        // A tab is the control character that actually turns up, and it is dropped. A carriage return never
        // reaches us because the parser normalises it to a newline, and a raw C0 byte would make the document
        // invalid before we saw it.
        let item = try XmlNode.parse("<item id=\"x\"><title>a\u{0009}b</title><empty></empty></item>")
        XCTAssertEqual(item.childText("title"), "ab")
        XCTAssertEqual(item.childText("empty", default: "HDD"), "HDD")
        XCTAssertEqual(item.childText("absent", default: "HDD"), "HDD")
        XCTAssertEqual(item.attributes["id"], "x")
    }

    /// A document cut short is refused, wherever it was cut: an answer that ends half way is not read as the whole
    /// of what the device said. Android's parser says it parsed each of these.
    func testADocumentCutShortIsRefused() {
        for cut in ["", "<a>", "<a><b>text</b>", "<a><b></a>", "<nope"] {
            XCTAssertThrowsError(try XmlNode.parse(cut), String(reflecting: cut))
        }
        XCTAssertNoThrow(try XmlNode.parse("<a><b>text</b></a>"))
    }

    func testResultItemsOfAnEmptyResponse() throws {
        XCTAssertEqual(try XsrsParse.items(inResult: "").count, 0)
        XCTAssertEqual(try XsrsParse.items(inResult: "   ").count, 0)
    }

    /// Every symbol is looked up in the table, whose spellings CodesVectorTests pins: the recorder's private-use
    /// ones and the broadcast symbols Unicode has code points of its own for alike. A private-use character the
    /// table does not have, which no font would draw, is dropped, and so is a control character.
    func testAribSymbolsAreSpelledOut() {
        XCTAssertEqual(Arib.clean("\u{1F19E}ニュース\u{E0FE}\u{E0FD}"), "[4K]ニュース[字][手]")
        XCTAssertEqual(Arib.clean("謎の\u{E999}記号\u{0000}"), "謎の記号")
    }
}

final class WakeOnLanTests: XCTestCase {
    func testAMacIsAcceptedInEveryShapeARecorderOrAPersonWritesIt() {
        for written in ["F8:4E:17:00:00:00", "f8:4e:17:00:00:00", "F8-4E-17-00-00-00", "f84e17000000"] {
            XCTAssertEqual(WakeOnLan.normalise(written), "f8:4e:17:00:00:00", written)
        }
        XCTAssertNil(WakeOnLan.normalise("f8:4e:17:00:00"))
        XCTAssertNil(WakeOnLan.normalise(""))
        XCTAssertNil(WakeOnLan.normalise("not a mac at all"))
    }

    func testTheMagicPacketIsSixOnesThenTheAddressSixteenTimes() throws {
        let packet = try XCTUnwrap(WakeOnLan.magicPacket(for: "f8:4e:17:00:00:00"))
        XCTAssertEqual(packet.count, 102)
        XCTAssertEqual(Array(packet.prefix(6)), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        let address: [UInt8] = [0xF8, 0x4E, 0x17, 0x00, 0x00, 0x00]
        for repeatIndex in 0..<16 {
            let start = 6 + repeatIndex * 6
            XCTAssertEqual(Array(packet[start..<(start + 6)]), address, "copy \(repeatIndex)")
        }
        XCTAssertNil(WakeOnLan.magicPacket(for: "nope"))
    }

    private func wifi(_ address: String, _ mask: String = "255.255.255.0") -> LocalNetwork.Interface {
        LocalNetwork.Interface(name: "en0", address: address, netmask: mask, broadcasts: true)
    }

    private func assertNoAddressTwice(_ addresses: [String], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(addresses).count, addresses.count, "no address twice: \(addresses)", file: file, line: line)
    }

    func testARecorderOnTheWifiIsWokenBySubnetBroadcastThenAllOnesThenItself() {
        let addresses = WakeOnLan.addresses(forRecorderAt: "192.0.2.63", on: [wifi("192.0.2.7")])
        XCTAssertEqual(addresses, ["192.0.2.255", "255.255.255.255", "192.0.2.63"])
    }

    /// A subnet that is not a /24 -- a narrower one here, so that every address stays in a range reserved for
    /// documentation -- is broadcast to by the interface's own mask, and a recorder outside it is on none.
    func testARecorderOnASubnetThatIsNotASlash24IsBroadcastToByTheRealMask() {
        let narrow = wifi("192.0.2.7", "255.255.255.128")
        let addresses = WakeOnLan.addresses(forRecorderAt: "192.0.2.63", on: [narrow])
        XCTAssertEqual(addresses, ["192.0.2.127", "255.255.255.255", "192.0.2.63"], "not the /24 guess")
        XCTAssertEqual(WakeOnLan.addresses(forRecorderAt: "192.0.2.200", on: [narrow]), ["192.0.2.255", "192.0.2.200"],
                       "the same /24 by its numbers, and another subnet by the mask")
    }

    func testARecorderOnAnotherWifiGetsNothingAddressedToThisDevicesNetwork() {
        let addresses = WakeOnLan.addresses(forRecorderAt: "192.0.2.63", on: [wifi("198.51.100.7")])
        XCTAssertEqual(addresses, ["192.0.2.255", "192.0.2.63"])
        XCTAssertFalse(addresses.contains("198.51.100.255"))
        XCTAssertFalse(addresses.contains("255.255.255.255"))
    }

    func testARecorderFromTheOtherSideOfAVpnOrOnCellularAloneIsReachedBySubnetGuessAndAddress() {
        // `lanInterfaces()` leaves tunnels and cellular out, so a VPN or cellular alone is no interface at all
        XCTAssertEqual(WakeOnLan.addresses(forRecorderAt: "192.0.2.63", on: []), ["192.0.2.255", "192.0.2.63"])
    }

    func testOnlyTheNetworkThatHoldsTheRecorderIsBroadcastTo() {
        let addresses = WakeOnLan.addresses(forRecorderAt: "192.0.2.63",
                                            on: [wifi("198.51.100.7"), wifi("192.0.2.7")])
        XCTAssertEqual(addresses, ["192.0.2.255", "255.255.255.255", "192.0.2.63"])
    }

    func testARecorderKnownByNameIsBroadcastToEveryNetwork() {
        let addresses = WakeOnLan.addresses(forRecorderAt: "recorder.local",
                                            on: [wifi("198.51.100.7"), wifi("192.0.2.7")])
        XCTAssertEqual(addresses, ["198.51.100.255", "192.0.2.255", "255.255.255.255", "recorder.local"])
        assertNoAddressTwice(addresses)
    }

    func testTwoInterfacesOnOneSubnetBroadcastOnce() {
        let addresses = WakeOnLan.addresses(forRecorderAt: "192.0.2.63", on: [wifi("192.0.2.7"), wifi("192.0.2.8")])
        XCTAssertEqual(addresses, ["192.0.2.255", "255.255.255.255", "192.0.2.63"])
    }

    func testPlacingAHostOnTheInterfaces() {
        let here = wifi("192.0.2.7"), there = wifi("198.51.100.7")
        XCTAssertEqual(LocalNetwork.interfaces([here, there], onTheSubnetOf: "192.0.2.63"), [here])
        XCTAssertEqual(LocalNetwork.interfaces([there], onTheSubnetOf: "192.0.2.63"), [])
        XCTAssertEqual(LocalNetwork.interfaces([], onTheSubnetOf: "192.0.2.63"), [])
        XCTAssertNil(LocalNetwork.interfaces([here], onTheSubnetOf: "recorder.local"), "a name cannot be placed")
        XCTAssertNil(LocalNetwork.interfaces([here], onTheSubnetOf: "2001:db8::1"), "nor an IPv6 address")
        XCTAssertEqual(LocalNetwork.broadcast(forHost: "10.1.2.3"), "10.1.2.255")
        XCTAssertNil(LocalNetwork.broadcast(forHost: "not an address"))
    }

    func testTheSubnetBroadcastComesBeforeTheAllOnesOne() {
        let addresses = LocalNetwork.broadcastAddresses()
        XCTAssertEqual(addresses.last, "255.255.255.255")
        XCTAssertEqual(Set(addresses).count, addresses.count, "no address twice")
    }
}
