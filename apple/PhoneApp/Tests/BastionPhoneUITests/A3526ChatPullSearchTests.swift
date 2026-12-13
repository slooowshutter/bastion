import SwiftUI
import Testing
@testable import BastionPhoneUI

private func a3526Target(_ chat: String = "current", generation: Int = 1) -> PhoneSlashTarget {
    PhoneSlashTarget(
        route: .init(recordID: "mac", workspaceID: "workspace", chatID: chat),
        watch: ObjectIdentifier(ChatValues.self), connection: ObjectIdentifier(ChatActions.self),
        generation: generation, project: "project", branch: "main", github: false, stage: nil, number: nil)
}

@Test func a3526_requiresAnActualLiftBeyondTheThresholdOnce() {
    let target = a3526Target()
    let edge = CGSize(width: 0, height: 90)
    let beyond = CGSize(width: 0, height: 91)
    var pull = ChatPullSearch()
    pull.move(edge, target: target, atTop: true)
    #expect(pull.distance == 54)
    #expect(ChatPullProgress(distance: pull.distance).label == "Pull to search")
    pull.move(beyond, target: target, atTop: true)
    #expect(ChatPullProgress(distance: pull.distance).label == "Release to search")
    let retreated = pull.release(edge, target: target, atTop: true)
    #expect(!retreated)
    #expect(pull.distance == 0)
    pull = ChatPullSearch()
    pull.move(edge, target: target, atTop: true)
    let opened = pull.release(beyond, target: target, atTop: true)
    let repeated = pull.release(beyond, target: target, atTop: true)
    #expect(opened)
    #expect(!repeated)
}

@Test func a3526_scrollingIntoTheTopSwipingSidewaysAndReturningFromAPanelDoNotArm() {
    let target = a3526Target()
    let down = CGSize(width: 0, height: 250)
    #expect(ChatPullSearch.atTop(-2))
    #expect(!ChatPullSearch.atTop(-2.01))
    for (first, atTop) in [
        (CGSize.zero, false), (CGSize(width: -100, height: 120), true),
        (CGSize(width: 100, height: 8), true), (CGSize(width: 0, height: -12), true)
    ] {
        var pull = ChatPullSearch()
        pull.move(first, target: target, atTop: atTop)
        pull.move(down, target: target, atTop: true)
        #expect(pull.distance == 0)
        let opened = pull.release(down, target: target, atTop: true)
        #expect(!opened)
    }
    for next in [a3526Target("other"), a3526Target(generation: 2), nil] {
        var pull = ChatPullSearch()
        pull.move(down, target: target, atTop: true)
        #expect(pull.distance == 120)
        pull.move(down, target: next, atTop: true)
        let opened = pull.release(down, target: target, atTop: true)
        #expect(!opened)
    }
    var cancelled = ChatPullSearch()
    cancelled.move(down, target: target, atTop: true)
    cancelled.cancel()
    let opened = cancelled.release(down, target: target, atTop: true)
    #expect(!opened)
}

@Test func a3526_reducedMotionKeepsFeedbackStillAndTheTranscriptOwnsItsBounce() {
    let early = ChatPullProgress(distance: 30, fromTitle: true)
    let full = ChatPullProgress(distance: 120, fromTitle: true)
    #expect(early.opacity(reduceMotion: false) == 0.6)
    #expect(full.opacity(reduceMotion: false) == 1)
    #expect(full.pillY(reduceMotion: false) == 84)
    #expect(full.contentY(reduceMotion: false) == 50)
    #expect(ChatPullProgress(distance: 120).contentY(reduceMotion: false) == 0)
    #expect(early.pillY(reduceMotion: true) == full.pillY(reduceMotion: true))
    #expect(full.contentY(reduceMotion: true) == 0)
    #expect(early.opacity(reduceMotion: true) == 1)
    #expect(ChatPullProgress().opacity(reduceMotion: true) == 0)
}
