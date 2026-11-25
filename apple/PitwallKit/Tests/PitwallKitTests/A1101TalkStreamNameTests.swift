import Foundation
import Testing

@testable import PitwallKit

// Card A1101: a talk ID is a UUID in lower case of any version, as the
// host's `StreamName::parse` reads it (CONTRACTS-11.md 3.1). The other IDs
// of a stream name stay version 4.

@Test func a1101_aTalkStreamNameIsALowerCaseUUIDOfAnyVersion() {
    for id in [PitwallID.make(), "0b6c3a52-9d4e-7f1a-8c2b-7e5d6f8a9b01"] {
        let name = "talk:\(id)"
        #expect(StreamName(name) == .talk(id))
        #expect(StreamName(name)?.name == name)
    }
    #expect(StreamName("talk:0B6C3A52-9D4E-4F1A-8C2B-7E5D6F8A9B01") == nil)
    #expect(StreamName("talk:not-a-uuid") == nil)
    #expect(StreamName("talk") == nil)
    #expect(StreamName("term:0b6c3a52-9d4e-7f1a-8c2b-7e5d6f8a9b01") == nil, "a terminal ID stays version 4")
    #expect(StreamName("session:0b6c3a52-9d4e-7f1a-8c2b-7e5d6f8a9b01") == nil, "a chat ID stays version 4")
}
