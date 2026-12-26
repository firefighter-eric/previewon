import Foundation
import ImageIO

/// Only keep properties displayed by the inspector. GPS coordinates and the
/// original metadata dictionaries are not embedded in the normalized image.
struct ImageMetadata: Sendable {
    let width: Int
    let height: Int
    let orientation: Int
    let dpi: Double?
    let depth: Int?
    let alpha: Bool
    let profile: String?
    let mode: String?
    let camera: String?
    let captured: String?
    let hasLocation: Bool

    init(_ source: CGImageSource, index: Int) throws {
        guard let values = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let width = values[kCGImagePropertyPixelWidth] as? Int,
            let height = values[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, width <= DocumentSource.maxDimension, height <= DocumentSource.maxDimension,
            width * height <= DocumentSource.maxPixels
        else { throw DocumentError.tooLarge }
        self.width = width
        self.height = height
        orientation = values[kCGImagePropertyOrientation] as? Int ?? 1
        dpi = (values[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
        depth = values[kCGImagePropertyDepth] as? Int
        alpha = values[kCGImagePropertyHasAlpha] as? Bool ?? false
        let exif = values[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = values[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        func caption(_ any: Any?) -> String? {
            guard let text = any as? String, !text.isEmpty else { return nil }
            return String(text.prefix(128))
        }
        profile = caption(values[kCGImagePropertyProfileName])
        mode = caption(values[kCGImagePropertyColorModel])
        camera = caption(tiff?[kCGImagePropertyTIFFModel])
        captured = caption(exif?[kCGImagePropertyExifDateTimeOriginal])
        hasLocation = values[kCGImagePropertyGPSDictionary] != nil
    }
}
