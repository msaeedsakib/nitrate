import CoreText
import UniformTypeIdentifiers

enum Fonts {
    /// The file in `/files/` that holds a font family, and the PostScript name of its regular face, or of the one nearest
    /// to it. The folder is that of a version.
    static func file(for family: String, in folder: URL) -> (path: String, face: String)? {
        let files = folder.appending(path: "files")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: files.path)) ?? []
        let faces = names.sorted().flatMap { name -> [(path: String, face: String, distance: Double)] in
            let file = files.appending(path: name)
            guard UTType(filenameExtension: file.pathExtension)?.conforms(to: .font) == true else { return [] }
            let faces = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor] ?? []
            return faces.compactMap { face in
                guard CTFontDescriptorCopyAttribute(face, kCTFontFamilyNameAttribute) as? String == family,
                    let name = CTFontDescriptorCopyAttribute(face, kCTFontNameAttribute) as? String
                else { return nil }
                return ("/files/\(file.lastPathComponent)", name, distance(face))
            }
        }
        // A variable font names its variants after its main face, such as `Skia-Regular_Extended`.
        return faces.min { ($0.distance, $0.face.count) < ($1.distance, $1.face.count) }.map { ($0.path, $0.face) }
    }

    /// How far a face is from an upright one of normal weight and width.
    private static func distance(_ face: CTFontDescriptor) -> Double {
        let traits = CTFontDescriptorCopyAttribute(face, kCTFontTraitsAttribute) as? [CFString: Any] ?? [:]
        return [kCTFontSlantTrait, kCTFontWidthTrait, kCTFontWeightTrait].reduce(0) {
            $0 + abs(traits[$1] as? Double ?? 0)
        }
    }
}
