import CryptoKit
import Foundation
import AppKit
import NabboCore
import NabboUI

// `swift run nabbo-check import`: a trial CopyQ import into a temporary, encrypted
// folder. Prints counts only, never clip contents.
// `swift run nabbo-check snapshot <folder>`: pictures of the UI with made-up clips.
let start = Date()
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "snapshot" {
    let temporary = FileManager.default.temporaryDirectory.appending(path: "nabbo-check-\(UUID().uuidString)")
    _ = NSApplication.shared
    try await Snapshot.write(to: URL(filePath: CommandLine.arguments[2]),
                             store: Store(folder: temporary, key: SymmetricKey(size: .bits256)))
    try? FileManager.default.removeItem(at: temporary)
    exit(0)
}
guard CommandLine.arguments.dropFirst().first == "import" else {
    print("Usage: nabbo-check import | snapshot <folder>")
    exit(2)
}
let output = try CopyQImport().read()
let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-check-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: folder) }
let store = try Store(folder: folder, key: SymmetricKey(size: .bits256))
var history = History()
let result = history.merge(output.items.map(\.clip), expandLimit: true)
let kept = Set(history.clips.map(\.id))
for item in output.items where kept.contains(item.clip.id) && item.content.needsPayload {
    try store.savePayload(item.content, id: item.clip.id)
}
try store.save(history.clips)
let loaded = try store.load()
let clips = output.items.map(\.clip)
print("read \(clips.count), unsupported \(output.unsupported), pinned \(clips.filter(\.pinned).count), tagged \(clips.filter { !$0.tags.isEmpty }.count), distinct tags \(Set(clips.flatMap(\.tags)).count), several tags \(clips.filter { $0.tags.count > 1 }.count)")
print("images \(output.items.filter { $0.content.png != nil }.count), html \(output.items.filter { $0.content.html != nil }.count)")
print("added \(result.added), merged \(result.merged), over limit \(result.overLimit)")
print("saved and reloaded intact: \(loaded == history.clips)")
var seen = Set<String>()
let unique = clips.filter { seen.insert($0.fingerprint).inserted }
let pins = Set(clips.filter(\.pinned).map(\.fingerprint))
let expected = unique.filter { pins.contains($0.fingerprint) } + unique.filter { !pins.contains($0.fingerprint) }
print("order kept: \(loaded.map(\.fingerprint) == expected.map(\.fingerprint))")
print("again: added \(history.merge(clips).added)")
print(String(format: "%.1f s", Date().timeIntervalSince(start)))
