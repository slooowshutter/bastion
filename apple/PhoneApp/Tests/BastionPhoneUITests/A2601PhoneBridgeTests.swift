import BastionKit
import Foundation
import Testing
@testable import BastionPhoneUI

// Part 26 (CONTRACTS-26.md): Unit tests for PhoneBridgeManager, BridgeJSON,
// providers dispatch, permission gating, image passthrough, and ToolsStore.

private final class FakeProvider: PhoneSourceProvider, Sendable {
    let source: PhoneSource
    let initialState: PhonePermissionState
    let requestedState: PhonePermissionState
    let handler: @Sendable (String, [String: BridgeJSON]) async -> PhoneQueryOutput

    init(
        source: PhoneSource,
        initialState: PhonePermissionState = .notAsked,
        requestedState: PhonePermissionState = .allowed,
        handler: @escaping @Sendable (String, [String: BridgeJSON]) async -> PhoneQueryOutput = { action, _ in
            .success(.object(["handled": .string(action)]))
        }
    ) {
        self.source = source
        self.initialState = initialState
        self.requestedState = requestedState
        self.handler = handler
    }

    func permissionState() async -> PhonePermissionState { initialState }
    func requestPermission() async -> PhonePermissionState { requestedState }
    func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        await handler(action, params)
    }
}

@MainActor
@Suite("A2601 Phone Bridge")
struct A2601PhoneBridgeTests {
    @Test func a2601_bridge_json_roundtrip_and_limits() {
        let parsed = BridgeJSON.parseObject(#"{"query":"flight","limit":10,"only_fav":true,"lat":48.85}"#)
        #expect(parsed?["query"]?.stringValue == "flight")
        #expect(parsed?["limit"]?.intValue == 10)
        #expect(parsed?["only_fav"]?.boolValue == true)
        #expect(parsed?["lat"]?.doubleValue == 48.85)
        #expect(BridgeJSON.parseObject("not json") == nil)
        #expect(BridgeJSON.parseObject("") == [:])

        let huge = String(repeating: "x", count: Limits.phoneResultMaxBytes + 100)
        let out = PhoneQueryOutput.success(.object(["big": .string(huge)]))
        #expect(out.ok)
        #expect(out.dataJSON.utf8.count <= Limits.phoneResultMaxBytes)
        #expect(out.dataJSON.contains("truncated"))
    }

    @Test func a2601_manager_gating_connectAll_and_image_execution() async {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])
        let providers: [any PhoneSourceProvider] = [
            FakeProvider(source: .reminders, initialState: .notAsked, requestedState: .allowed) { action, params in
                .success(.object(["action": .string(action), "count": .int(params["limit"]?.intValue ?? 0)]))
            },
            FakeProvider(source: .photos, initialState: .allowed, requestedState: .allowed) { _, _ in
                .success(.object(["id": .string("p1"), "ocr_text": .string("RECEIPT")]), imageJPEG: jpeg)
            },
            FakeProvider(source: .health, initialState: .unavailable, requestedState: .unavailable),
            FakeProvider(source: .home, initialState: .notAsked, requestedState: .denied),
        ]

        let manager = PhoneBridgeManager(providers: providers, defaults: nil, deviceName: { "Marc's iPhone" })
        #expect(manager.phoneName == "Marc's iPhone")
        #expect(!manager.config.enabled)

        // While master toggle is off, requests are refused.
        var req = BNPhoneQueryRequest()
        req.requestID = "r1"
        req.source = "reminders"
        req.action = "list"
        req.paramsJson = #"{"limit":5}"#
        let offRes = await manager.execute(req)
        #expect(!offRes.ok)
        #expect(offRes.error.contains("turned off"))

        // Connect All grants allowed/available sources, skips unavailable and denied.
        await manager.connectAll()
        #expect(manager.config.enabled)
        #expect(manager.config.enabledSources == [.reminders, .photos])
        #expect(manager.permissions[.health] == .unavailable)
        #expect(manager.permissions[.home] == .denied)

        // Enabled source executes and returns JSON.
        let remRes = await manager.execute(req)
        #expect(remRes.ok)
        #expect(remRes.dataJson.contains(#""count":5"#))

        // Photo query passes JPEG bytes through.
        var photoReq = BNPhoneQueryRequest()
        photoReq.requestID = "r2"
        photoReq.source = "photos"
        photoReq.action = "get_photo"
        let photoRes = await manager.execute(photoReq)
        #expect(photoRes.ok)
        #expect(photoRes.imageJpeg == jpeg)
        #expect(photoRes.dataJson.contains("RECEIPT"))

        // Disabled source is refused even while master toggle is on.
        var homeReq = BNPhoneQueryRequest()
        homeReq.requestID = "r3"
        homeReq.source = "home"
        homeReq.action = "list"
        let homeRes = await manager.execute(homeReq)
        #expect(!homeRes.ok)
        #expect(homeRes.error.contains("Home"))

        // Activity log tracks recent calls.
        #expect(manager.recentActivity.count == 4)
        #expect(manager.recentActivity.first?.source == "home")
    }

    @Test func a2601_stream_name_and_tools_store_phones() {
        #expect(StreamName("phone") == .phone)
        #expect(StreamName.phone.name == "phone")

        let store = ToolsStore()
        var phone = BNPhoneBridge()
        phone.deviceID = "dev-1"
        phone.name = "Marc iPhone"
        phone.connected = true
        phone.capabilities = ["reminders", "photos"]

        var upsert = BNHostEvent()
        upsert.phoneUpserted = phone
        #expect(store.apply(event: upsert) == .phones)
        #expect(store.phones.count == 1)
        #expect(store.phones[0].capabilities == ["reminders", "photos"])

        var remove = BNHostEvent()
        remove.phoneRemoved.id = "dev-1"
        #expect(store.apply(event: remove) == .phones)
        #expect(store.phones.isEmpty)
    }
}
