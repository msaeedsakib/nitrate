import CoreText
import UniformTypeIdentifiers

enum Fonts {
    /// The Mac's own font. It has no file that can be copied, and needs none.
    static let system = "system-ui"

    /// The file in `/files/` that holds a font family, and the PostScript name of its regular face, or of the one nearest
    /// to it. The folder is that of a version.
    static func file(for family: String, in folder: URL) -> (path: String, face: String)? {
        let files = folder.appending(path: "files")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: files.path)) ?? []
        let faces = names.sorted().flatMap { name -> [CTFontDescriptor] in
            let file = files.appending(path: name)
            guard UTType(filenameExtension: file.pathExtension)?.conforms(to: .font) == true else { return [] }
            return CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor] ?? []
        }
        return regular(faces, of: family).map { ("/files/\($0.file.lastPathComponent)", $0.face) }
    }

    /// The file on this Mac that holds the regular face of a font family, or the one nearest to it.
    static func installed(_ family: String) -> URL? {
        let name = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let faces = CTFontDescriptorCreateMatchingFontDescriptors(name, nil) as? [CTFontDescriptor] ?? []
        return regular(faces, of: family)?.file
    }

    private static func regular(_ faces: [CTFontDescriptor], of family: String) -> (file: URL, face: String)? {
        let faces = faces.compactMap { face -> (file: URL, face: String, distance: Double)? in
            guard CTFontDescriptorCopyAttribute(face, kCTFontFamilyNameAttribute) as? String == family,
                let file = CTFontDescriptorCopyAttribute(face, kCTFontURLAttribute) as? URL,
                let name = CTFontDescriptorCopyAttribute(face, kCTFontNameAttribute) as? String
            else { return nil }
            return (file, name, distance(face))
        }
        // A variable font names its variants after its main face, such as `Skia-Regular_Extended`.
        return faces.min { ($0.distance, $0.face.count) < ($1.distance, $1.face.count) }.map { ($0.file, $0.face) }
    }

    /// How far a face is from an upright one of normal weight and width.
    private static func distance(_ face: CTFontDescriptor) -> Double {
        let traits = CTFontDescriptorCopyAttribute(face, kCTFontTraitsAttribute) as? [CFString: Any] ?? [:]
        return [kCTFontSlantTrait, kCTFontWidthTrait, kCTFontWeightTrait].reduce(0) {
            $0 + abs(traits[$1] as? Double ?? 0)
        }
    }
}
