// Pasteboard and messaging helper for scripts/e2e.sh and scripts/load.sh.
// Compiled once per run with swiftc; nothing here is part of the app.
//
//   save FILE | restore FILE      the whole clipboard, every item and type
//   concealed TEXT                text marked org.nspasteboard.ConcealedType
//   image                         a small generated PNG
//   burst N INTERVAL_MS PREFIX    N distinct strings, one every INTERVAL_MS
//   post MESSAGE                  an e2e command to the test app
//   items STATE_JSON              the snapshot's items as "kind<TAB>pinned<TAB>selected<TAB>text"
import AppKit

let args = CommandLine.arguments
let pasteboard = NSPasteboard.general

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

switch args.count > 1 ? args[1] : "" {
case "save":
    let items = (pasteboard.pasteboardItems ?? []).map { item in
        Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
            item.data(forType: type).map { (type.rawValue, $0) }
        })
    }
    let data = try PropertyListSerialization.data(fromPropertyList: items, format: .binary, options: 0)
    try data.write(to: URL(fileURLWithPath: args[2]))

case "restore":
    let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
    guard let items = try PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Data]]
    else { fail("unreadable clipboard backup") }
    pasteboard.clearContents()
    pasteboard.writeObjects(items.map { types in
        let item = NSPasteboardItem()
        for (type, value) in types { item.setData(value, forType: .init(type)) }
        return item
    })

case "concealed":
    pasteboard.clearContents()
    pasteboard.declareTypes([.string, .init("org.nspasteboard.ConcealedType")], owner: nil)
    pasteboard.setString(args[2], forType: .string)
    pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))

case "image":
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    // A random pixel, so a rerun never dedupes against an earlier image.
    rep.setColor(NSColor(deviceRed: .random(in: 0...1), green: 0.5, blue: 0.5, alpha: 1), atX: 0, y: 0)
    pasteboard.clearContents()
    pasteboard.declareTypes([.png], owner: nil)
    pasteboard.setData(rep.representation(using: .png, properties: [:])!, forType: .png)

case "burst":
    guard args.count == 5, let count = Int(args[2]), let interval = Double(args[3]) else { fail("burst N MS PREFIX") }
    for index in 0..<count {
        pasteboard.clearContents()
        pasteboard.setString("\(args[4])-\(index)", forType: .string)
        Thread.sleep(forTimeInterval: interval / 1000)
    }

case "post":
    DistributedNotificationCenter.default().postNotificationName(
        .init("com.debsnil.stash.e2e.command"), object: args[2], userInfo: nil, deliverImmediately: true)

case "items":
    let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
    let state = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    for item in state?["items"] as? [[String: Any]] ?? [] {
        let text = (item["text"] as? String ?? "").replacingOccurrences(of: "\n", with: " ")
        print("\(item["kind"] ?? "")\t\(item["pinned"] ?? "")\t\(item["selected"] ?? "")\t\(text)")
    }

default:
    fail("usage: e2e-helper save|restore|concealed|image|burst|post|items …")
}
