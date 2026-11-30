// Fills a Stash history folder for scripts/load.sh: StashSeed SUPPORT_DIR COUNT
//
// Writes COUNT pinned text items straight into the store with one save. Pinned,
// because the app evicts unpinned rows past the history limit (at most 2000) at
// launch, and the point is to load the panel with a history far past that.
import Foundation
import StashCore
import SwiftData

let args = CommandLine.arguments
guard args.count == 3, let count = Int(args[2]) else {
    FileHandle.standardError.write(Data("usage: StashSeed SUPPORT_DIR COUNT\n".utf8))
    exit(2)
}
let support = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])

let context = ModelContext(try Store.container(at: StashPaths.storeURL(in: support)))
let now = Date()
for index in 0..<count {
    let content = CapturedContent.text("seeded item \(index) lorem ipsum dolor sit amet")
    let date = now.addingTimeInterval(-Double(index))
    context.insert(ClipboardItem(
        contentHash: content.contentHash, kind: .text, text: content.previewText,
        rtfData: nil, imageFilename: nil, imageByteCount: 0, sourceBundleID: nil,
        createdAt: date, lastCopiedAt: date, isPinned: true
    ))
}
try context.save()
print("seeded \(count) items")
