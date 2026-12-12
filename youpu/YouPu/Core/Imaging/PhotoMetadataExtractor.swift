/**
 * [INPUT]: 依赖 ImageIO 原图属性和 Foundation 日期解析。
 * [OUTPUT]: 从 EXIF、GPS 或 TIFF 读取照片拍摄时刻。
 * [POS]: 拍照与相册入口在转码前读取原图时间。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import ImageIO

enum PhotoMetadataExtractor {
    nonisolated static func extractTakenAt(from data: Data, timeZone: TimeZone = .autoupdatingCurrent) -> Date? {
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any] else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        if let original = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String,
           let takenAt = parseExif(original, offset: exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String,
                                   gps: gps, timeZone: timeZone) {
            return takenAt
        }
        if let digitized = exif[kCGImagePropertyExifDateTimeDigitized as String] as? String,
           let takenAt = parseExif(digitized, offset: exif[kCGImagePropertyExifOffsetTimeDigitized as String] as? String,
                                   gps: gps, timeZone: timeZone) {
            return takenAt
        }
        if let modified = tiff?[kCGImagePropertyTIFFDateTime as String] as? String {
            return parseExif(modified, offset: exif[kCGImagePropertyExifOffsetTime as String] as? String,
                             gps: gps, timeZone: timeZone)
        }
        return gps.flatMap(gpsDate)
    }

    nonisolated private static func parseExif(_ value: String, offset: String?, gps: [String: Any]?,
                                              timeZone: TimeZone) -> Date? {
        if let offset, let date = parse(value + offset, format: "yyyy:MM:dd HH:mm:ssXXXXX", timeZone: timeZone) {
            return date
        }
        return gps.flatMap(gpsDate) ?? parse(value, format: "yyyy:MM:dd HH:mm:ss", timeZone: timeZone)
    }

    nonisolated private static func gpsDate(_ gps: [String: Any]) -> Date? {
        guard let day = gps[kCGImagePropertyGPSDateStamp as String] as? String,
              let time = gps[kCGImagePropertyGPSTimeStamp as String] as? String,
              let utc = TimeZone(secondsFromGMT: 0) else { return nil }
        let seconds = time.split(separator: ".", maxSplits: 1).first.map(String.init) ?? time
        return parse("\(day) \(seconds)", format: "yyyy:MM:dd HH:mm:ss", timeZone: utc)
    }

    nonisolated private static func parse(_ value: String, format: String, timeZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter.date(from: value)
    }
}
