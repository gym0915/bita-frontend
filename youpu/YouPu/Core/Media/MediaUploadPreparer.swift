/**
 * [INPUT]: 依赖 MediaImageNormalizer 和媒体上传契约。
 * [OUTPUT]: 提供按角色准备的本地文件、上传请求与流式 SHA-256。
 * [POS]: 上传前校验媒体大小与像素尺寸。保留已绑定摆盘坐标的前景图。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct PreparedMediaUpload: Equatable, Sendable {
    let normalizedFile: NormalizedMediaFile
    let role: MediaPurpose

    var fileURL: URL { normalizedFile.fileURL }
    var mimeType: MediaMimeType { normalizedFile.mimeType }
    var byteSize: Int { normalizedFile.byteSize }
    var width: Int { normalizedFile.width }
    var height: Int { normalizedFile.height }
    var sha256: String { normalizedFile.sha256 }
    var didMutateLocalFile: Bool { normalizedFile.didMutateFile }

    var request: MediaUploadRequestDTO {
        MediaUploadRequestDTO(
            sha256: sha256, mimeType: mimeType, byteSize: byteSize, width: width, height: height, purpose: role
        )
    }
}

struct MediaUploadPreparer: Sendable {
    private let normalizer: MediaImageNormalizer

    init(temporaryDirectory: URL? = nil) {
        normalizer = MediaImageNormalizer(temporaryDirectory: temporaryDirectory)
    }

    func prepare(fileURL: URL, role: MediaPurpose) throws -> PreparedMediaUpload {
        try Task.checkCancellation()
        let file = switch role {
        case .original:
            try normalizer.normalizeOriginalForStorage(at: fileURL)
        case .display, .edible:
            try normalizer.normalizePersistentAlpha(at: fileURL)
        case .crop, .visionSticker:
            try normalizer.normalizeTransparentPNGForStorage(at: fileURL)
        case .foreground, .platingForeground:
            try normalizer.readCoordinateLockedFile(at: fileURL)
        }
        return PreparedMediaUpload(normalizedFile: file, role: role)
    }

    static func sha256(of fileURL: URL) throws -> String {
        try MediaFileDigest.sha256(of: fileURL)
    }
}

extension MediaPurpose {
    static func displaySource(isPlated: Bool, prefersOriginal: Bool, available: Set<Self>) -> Self? {
        if isPlated && available.contains(.edible) { return .edible }
        if prefersOriginal && available.contains(.original) { return .original }
        if available.contains(.display) { return .display }
        return available.contains(.original) ? .original : nil
    }
}
