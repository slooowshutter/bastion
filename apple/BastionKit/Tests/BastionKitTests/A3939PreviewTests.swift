import CoreGraphics
import Foundation
import Testing

@testable import BastionKit

@MainActor private func a3939Page(_ html: String) throws -> WorkspaceArtifact {
    var file = BNFileContent()
    file.path = ".context/artifacts/schedule.html"
    file.text = true
    file.data = Data(html.utf8)
    file.bytes = UInt64(file.data.count)
    file.revision = KeyProofs.fingerprint(file.data)
    return try WorkspaceArtifact(file, expectedPath: file.path)
}

@MainActor private func a3939Sample(_ image: CGImage) throws -> [UInt8] {
    let space = CGColorSpaceCreateDeviceRGB()
    let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let average = try #require(context.makeImage()?.dataProvider?.data)
    let bytes = average as Data
    try #require(bytes.count >= 4)
    return Array(bytes.prefix(4))
}

@MainActor @Test func a3939_rendersCheckedPageInBothThemesWithoutScriptOrFrameExecution() async throws {
    let page = try a3939Page("""
        <!doctype html><html><head><style>
          body { background:#00ff00; }
          :root[style*="color-scheme:dark"] body { background:#0000ff; }
          iframe { position:fixed; inset:0; width:100%; height:100%; border:0 }
        </style></head>
        <body><script>document.body.style.backgroundColor = 'red'</script>
          <iframe src="data:text/html,%3Cbody%20style%3D%27background%3Ared%27%3E"></iframe>
        </body></html>
        """)
    let dark = RGB(red: 0, green: 0, blue: 0)
    let light = RGB(red: 255, green: 255, blue: 255)
    for (window, scheme) in [(dark, "dark"), (light, "light"), (dark, "dark")] {
        #expect(WorkspaceArtifactPreview.scheme(for: window) == scheme)
        let picture = try await WorkspaceArtifactPreview.image(of: page, window: window)
        #expect(picture.width * Limits.artifactPreviewHeight == picture.height * Limits.artifactPreviewWidth)
        let pixel = try a3939Sample(picture)
        #expect(pixel[0] < 30 && pixel[3] > 230, "Rendered \(scheme) RGBA \(pixel)")
        #expect(scheme == "dark" ? pixel[2] > 230 && pixel[1] < 30 : pixel[1] > 230 && pixel[2] < 30)
    }
}

@MainActor @Test func a3939_cancelAndPageRefreshCannotReplaceTheNextPreview() async throws {
    let light = RGB(red: 255, green: 255, blue: 255)
    let page = try a3939Page("""
        <meta http-equiv="refresh" content="0;url=data:text/html,%3Cbody%20style%3D%27background%3Ared%27%3E">
        <body style="background:lime">
        """)
    let cancelled = Task { try await WorkspaceArtifactPreview.image(of: page, window: light) }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let picture = try await WorkspaceArtifactPreview.image(of: page, window: light)
    let pixel = try a3939Sample(picture)
    #expect(pixel[0] < 30 && pixel[1] > 230)
}
