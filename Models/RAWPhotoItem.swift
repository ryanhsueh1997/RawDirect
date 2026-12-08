import Foundation

enum PhotoFileKind: String, Hashable, Sendable {
    case raw
    case jpeg
}

struct RAWPhotoItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let fileName: String
    let fileExtension: String
    let fileSize: Int64
    let creationDate: Date?
    let fileKind: PhotoFileKind

    init(
        url: URL,
        fileName: String,
        fileExtension: String,
        fileSize: Int64,
        creationDate: Date?,
        fileKind: PhotoFileKind? = nil
    ) {
        self.url = url
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.fileSize = fileSize
        self.creationDate = creationDate
        if let fileKind {
            self.fileKind = fileKind
        } else {
            let ext = fileExtension.lowercased()
            self.fileKind = ExternalStorageManager.supportedRAWExtensions.contains(ext) ? .raw : .jpeg
        }
    }

    var isRAW: Bool {
        fileKind == .raw
    }

    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}
