import Foundation

/// Owns `~/Library/Application Support/Stash/images/`. One PNG per image item.
/// The database stores only the filename; this type owns the bytes.
@MainActor
public final class ImageStore {
    public let directory: URL
    private let fileManager = FileManager.default

    public init(directory: URL) throws {
        self.directory = directory
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.restrictToOwner(directory, isDirectory: true)
    }

    public func write(png: Data) throws -> String {
        let filename = "\(UUID().uuidString).png"
        let target = url(forFilename: filename)
        try png.write(to: target, options: .atomic)
        try fileManager.restrictToOwner(target, isDirectory: false)
        return filename
    }

    public func url(forFilename filename: String) -> URL {
        directory.appending(path: filename, directoryHint: .notDirectory)
    }

    public func data(forFilename filename: String) -> Data? {
        try? Data(contentsOf: url(forFilename: filename))
    }

    public func byteCount(forFilename filename: String) -> Int {
        let values = try? url(forFilename: filename).resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize ?? 0
    }

    public func delete(filename: String) throws {
        let target = url(forFilename: filename)
        guard fileManager.fileExists(atPath: target.path) else { return }
        try fileManager.removeItem(at: target)
    }

    public func existingFilenames() throws -> Set<String> {
        let contents = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return Set(contents.filter { $0.pathExtension == "png" }.map(\.lastPathComponent))
    }
}
