import Testing
@testable import PhotatoCore

@Suite("PhotatoCore Export & Mat Spec")
struct PhotatoCoreTests {
    @Test func `Instagram export spec is locked to 3:4 at 1080x1440 sRGB JPEG`() {
        let spec = ExportSpec.instagramPortrait
        #expect(spec.pixelWidth == 1080)
        #expect(spec.pixelHeight == 1440)
        #expect(spec.aspectRatio == 0.75)
        #expect(spec.jpegQuality == 0.92)
    }

    @Test func `Mat style offers white, paper, and dark surfaces`() {
        #expect(MatStyle.allCases == [.white, .paper, .dark])
    }
}
