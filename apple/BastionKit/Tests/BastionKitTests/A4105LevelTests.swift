import BastionKit
import Foundation
import Testing

@Test func a4105_publicLevelUsesTheSameScaleForSilentAndLoudPCM() {
    #expect(Dictation.level(of: Data()) == 0)
    #expect(Dictation.level(of: Data([0, 0])) == 0)
    #expect(Dictation.level(of: Data([0, 128])) == 1)
    let middle = Dictation.level(of: Data([0, 16]))
    #expect(middle > 0 && middle < 1)
}
