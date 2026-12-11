import Foundation

@main
private enum ProfileEditorImageInputPolicyTests {
    static func main() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let webp = Data([0x52, 0x49, 0x46, 0x46, 0x04, 0x00, 0x00, 0x00,
                         0x57, 0x45, 0x42, 0x50])
        let heic = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70,
                         0x68, 0x65, 0x69, 0x63])

        precondition(ProfileEditorImageInputPolicy.encoding(for: png) == .preserve(
            contentType: "image/png"
        ))
        precondition(ProfileEditorImageInputPolicy.encoding(for: jpeg) == .preserve(
            contentType: "image/jpeg"
        ))
        precondition(ProfileEditorImageInputPolicy.encoding(for: webp) == .preserve(
            contentType: "image/webp"
        ))
        precondition(ProfileEditorImageInputPolicy.encoding(for: heic) == .convertToJPEG)
        precondition(ProfileEditorImageInputPolicy.encoding(for: Data()) == nil)

        print("Creator profile image format policy checks passed.")
    }
}
