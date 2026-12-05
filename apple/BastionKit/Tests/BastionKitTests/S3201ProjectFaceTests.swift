import Foundation
import Testing

@testable import BastionKit

// Card S3201 (CONTRACTS-32.md section 6): what a project shows, from the project the host sends.

private func project(_ name: String, pick: String = "", image: Data = Data()) -> BNProject {
    var project = BNProject()
    project.projectID = "p-\(name)"
    project.name = name
    if !pick.isEmpty || !image.isEmpty {
        project.icon.pick = pick
        project.icon.image = image
    }
    return project
}

@Test func s3201_a_project_with_an_image_shows_it() {
    let png = Data([0x89, 0x50, 0x4E, 0x47])
    #expect(ProjectFace.of(project("Blend", pick: "", image: png)) == .image(png))
    #expect(ProjectFace.of(project("Blend", pick: "upload", image: png)) == .image(png))
    #expect(ProjectFace.of(project("Blend", pick: "public/favicon.svg", image: png)) == .image(png))
}

@Test func s3201_no_image_or_the_letter_picked_shows_the_letter_tile() {
    #expect(ProjectFace.of(project("blend")) == ProjectFace.letter(of: "blend"))
    #expect(ProjectFace.of(project("blend", pick: "letter", image: Data([1]))) == ProjectFace.letter(of: "blend"))
    #expect(ProjectFace.of(nil) == nil)
}

@Test func s3201_the_letter_is_the_first_letter_or_digit_in_upper_case() {
    func letter(_ name: String) -> String? {
        if case .letter(let text, _) = ProjectFace.letter(of: name) { return text }
        return nil
    }
    #expect(letter("blend") == "B")
    #expect(letter("  _fitfight") == "F")
    #expect(letter("3d-lab") == "3")
    #expect(letter("élan") == "É")
    #expect(letter("---") == "#")
    #expect(letter("") == "#")
}

@Test func s3201_the_color_comes_from_the_name_without_its_case() {
    func color(_ name: String) -> UInt32? {
        if case .letter(_, let color) = ProjectFace.letter(of: name) { return color }
        return nil
    }
    // FNV-1a of 64 bits over the UTF-8 of the name in lower case, modulo the nine colors: the same on every device.
    #expect(color("bastion") == ProjectFace.colors[Int(fnv("bastion") % 9)])
    #expect(color("Bastion") == color("bastion"))
    #expect(color("BlendAI") == ProjectFace.colors[Int(fnv("blendai") % 9)])
    #expect(ProjectFace.colors.count == 9)
    let spread = Set(["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet"].compactMap(color))
    #expect(spread.count >= 5)
}

private func fnv(_ text: String) -> UInt64 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return hash
}
