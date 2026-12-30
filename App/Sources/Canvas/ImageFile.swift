import SwiftUI
import BoardCore
import BoardData
import ImageIO
import UniformTypeIdentifiers
#if os(iOS)
import Photos
#else
import AppKit
#endif

/// A stored picture or file on its way out of the app.
struct ExportFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let name: String
    let data: Data

    init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        name = configuration.file.filename ?? "파일"
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Reading uploaded pictures and handing them back.
enum ImageFile {
    static let maxBytes = 50_000_000
    /// A new picture fits in this on the canvas.
    private static let cardLimit = CGSize(width: 320, height: 420)

    /// The size as shown (photo orientation applied), without decoding the picture.
    /// `nil` when the data isn't a picture this device can draw.
    static func pixelSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (info[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    static func cardSize(_ pixels: CGSize) -> CGSize { ImageGeometry.fitted(pixels: pixels, in: cardLimit) }

    static func type(of data: Data) -> UTType? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) else { return nil }
        return UTType(identifier as String)
    }

    static func isImage(_ item: CanvasItem) -> Bool {
        item.contentType.flatMap { UTType($0) }?.conforms(to: .image) ?? false
    }

    /// Library photos come without a name: "사진 2026-12-25 193012.heic".
    static func photoName(type: UTType?, date: Date = .now) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HHmmss"
        return "사진 \(format.string(from: date)).\(type?.preferredFilenameExtension ?? "jpg")"
    }

    static func exportName(of item: CanvasItem) -> String {
        if let name = item.fileName, !name.isEmpty { return name }
        let ext = item.contentType.flatMap { UTType($0) }?.preferredFilenameExtension
        return (item.kind == .image ? "이미지" : "파일") + (ext.map { "." + $0 } ?? "")
    }

    #if os(iOS)
    enum PhotosError: Error { case denied }

    /// Adds the original file to the photo library. Asks for add-only access the first time.
    static func saveToPhotos(_ file: ExportFile) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw PhotosError.denied }
        let name = file.name, data = file.data
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = name
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }
    #else
    @MainActor
    static func runSavePanel(for file: ExportFile, failed: @escaping (Error) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try file.data.write(to: url, options: .atomic) } catch { failed(error) }
        }
    }
    #endif
}
