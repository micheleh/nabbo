import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads clips through CopyQ's own command line. Only reads; CopyQ must be running.
public struct CopyQImport: Sendable {
    public struct Item: Sendable {
        public let clip: Clip
        public let content: ClipContent
    }

    public struct Output: Sendable {
        public var items: [Item] = []
        /// Items with nothing Nabbo can keep, such as encrypted ones.
        public var unsupported = 0
    }

    public enum Failure: LocalizedError {
        case notInstalled, notRunning(String), badOutput
        public var errorDescription: String? {
            switch self {
            case .notInstalled: "CopyQ isn't installed in Applications."
            case .notRunning(let detail): "Couldn't read from CopyQ. Open CopyQ and try again.\(detail.isEmpty ? "" : " (\(detail))")"
            case .badOutput: "CopyQ sent data Nabbo couldn't read."
            }
        }
    }

    let tool: URL

    public init(app: URL = URL(filePath: "/Applications/CopyQ.app")) throws {
        tool = app.appending(path: "Contents/MacOS/CopyQ")
        guard FileManager.default.isExecutableFile(atPath: tool.path(percentEncoded: false)) else { throw Failure.notInstalled }
    }

    private struct Tab: Decodable { let name: String; let count: Int }

    /// Reads every tab, top to bottom, keeping order, tags and pins.
    public func read(progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> Output {
        var output = Output()
        let unsupported = try readItems(progress: progress) { output.items.append($0) }
        output.unsupported = unsupported
        return output
    }

    /// Process images a batch at a time. Returns the number of unsupported items.
    public func readItems(progress: @Sendable (Int, Int) -> Void, consume: (Item) throws -> Void) throws -> Int {
        let tabs = try JSONDecoder().decode([Tab].self, from: run("""
            var out=[]; var names=tab();
            for (var i=0;i<names.length;++i){ tab(names[i]); out.push({name:str(toBase64(names[i])),count:size()}); }
            print(JSON.stringify(out));
            """))
        let total = tabs.reduce(0) { $0 + $1.count }
        var unsupported = 0
        var done = 0
        for tab in tabs {
            for start in stride(from: 0, to: tab.count, by: 25) {
                let end = min(start + 25, tab.count)
                let rows = try JSONDecoder().decode([Row].self, from: run(Self.script(tab: tab.name, start: start, end: end)))
                for row in rows {
                    if let item = row.item { try consume(item) } else { unsupported += 1 }
                }
                done += end - start
                progress(done, total)
            }
        }
        return unsupported
    }

    // No backslashes here: CopyQ expands escapes such as \n before it parses a script.
    // Values travel as base64, so any text survives.
    private static func script(tab: String, start: Int, end: Int) -> String {
        """
        tab(str(fromBase64("\(tab)"))); var out=[]; var nl=String.fromCharCode(10);
        for (var r=\(start);r<\(end)&&r<size();++r){
          var formats=str(read("?",r)).split(nl); var o={};
          for (var i=0;i<formats.length;++i){ var f=formats[i];
            if (f=="application/x-copyq-item-pinned") o[f]="";
            else if (f.indexOf("text/plain")==0||f=="text/html"||f=="text/rtf"||f=="text/richtext"||f=="text/uri-list"
              ||f.indexOf("image/")==0||f=="application/x-copyq-tags") o[f]=str(toBase64(read(f,r)));
          }
          out.push(o);
        }
        print(JSON.stringify(out));
        """
    }

    struct Row: Decodable {
        let formats: [String: String]
        init(formats: [String: String]) { self.formats = formats }
        init(from decoder: Decoder) throws { formats = try decoder.singleValueContainer().decode([String: String].self) }

        private func data(_ format: String) -> Data? {
            formats[format].flatMap { Data(base64Encoded: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        }

        var item: Item? {
            let textFormat = formats["text/plain"] != nil ? "text/plain" : formats.keys.first { $0.hasPrefix("text/plain") }
            var content = ClipContent(text: textFormat.flatMap(data).map { String(decoding: $0, as: UTF8.self) },
                                      html: data("text/html"), rtf: data("text/rtf") ?? data("text/richtext"))
            if let list = data("text/uri-list") {
                let urls = String(decoding: list, as: UTF8.self).split(whereSeparator: \.isNewline)
                    .compactMap { URL(string: String($0)) }
                if !urls.isEmpty, urls.allSatisfy(\.isFileURL) { content.files = urls.map { $0.path(percentEncoded: false) } }
            }
            let images = ["image/png"] + formats.keys.filter { $0.hasPrefix("image/") && $0 != "image/png" }.sorted()
            content.png = images.lazy.compactMap { data($0) }.compactMap { pngData(from: $0) }.first
            guard !content.isEmpty else { return nil }
            let tags = data("application/x-copyq-tags").map { String(decoding: $0, as: UTF8.self) } ?? ""
            return Item(clip: Clip(content: content, tags: tags.components(separatedBy: ","),
                                   pinned: formats["application/x-copyq-item-pinned"] != nil), content: content)
        }
    }

    private func run(_ script: String) throws -> Data {
        let process = Process(), out = Pipe()
        let errors = FileManager.default.temporaryDirectory.appending(path: "nabbo-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: errors.path(percentEncoded: false), contents: nil)
        defer { try? FileManager.default.removeItem(at: errors) }
        process.executableURL = tool
        process.arguments = ["eval", script]
        process.standardOutput = out
        process.standardError = try FileHandle(forWritingTo: errors)
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = (try? String(contentsOf: errors, encoding: .utf8))?.split(whereSeparator: \.isNewline).first
            throw Failure.notRunning(String((detail ?? "").prefix(120)))
        }
        guard !data.isEmpty else { throw Failure.badOutput }
        return data
    }
}

/// Returns PNG data as is, and converts any other image.
public func pngData(from data: Data) -> Data? {
    if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return data }
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let out = NSMutableData()
    guard let target = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(target, image, nil)
    return CGImageDestinationFinalize(target) ? out as Data : nil
}
