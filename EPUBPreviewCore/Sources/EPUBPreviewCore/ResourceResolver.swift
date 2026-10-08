import Foundation

struct ResourceResolver {
    let root: URL

    init(root: URL) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }

    func contained(_ url: URL) throws -> URL {
        guard url.isFileURL,
              url.absoluteString.removingPercentEncoding?.contains("\0") != true else { throw EPUBParseError.unsafePath }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let rootComponents = root.pathComponents
        guard resolved.pathComponents.starts(with: rootComponents),
              !resolved.path.contains("\0") else { throw EPUBParseError.unsafePath }
        return resolved
    }

    func resolve(_ reference: String, relativeTo document: URL) throws -> URL {
        guard !reference.contains("\\"), !reference.contains("\0"),
              reference.removingPercentEncoding?.contains("\0") != true, !reference.hasPrefix("//"),
              URLComponents(string: reference)?.scheme == nil else { throw EPUBParseError.unsafePath }
        // Root-relative references occur in older, non-conforming books.
        let base = reference.hasPrefix("/") ? root.appendingPathComponent(".epub-root") : document
        let relative = reference.hasPrefix("/") ? String(reference.dropFirst()) : reference
        guard let url = URL(string: relative, relativeTo: base)?.absoluteURL else {
            throw EPUBParseError.unsafePath
        }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        let fragment = parts?.percentEncodedFragment
        let query = parts?.percentEncodedQuery
        parts?.fragment = nil
        parts?.query = nil
        guard let fileURL = parts?.url else { throw EPUBParseError.unsafePath }
        let safe = try contained(fileURL)
        var result = URLComponents(url: safe, resolvingAgainstBaseURL: true)
        result?.percentEncodedFragment = fragment
        result?.percentEncodedQuery = query
        guard let resultURL = result?.url else { throw EPUBParseError.unsafePath }
        return resultURL
    }

    func archivePath(_ path: String) throws -> URL {
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"), !path.isEmpty else {
            throw EPUBParseError.unsafePath
        }
        return try contained(root.appendingPathComponent(path))
    }
}

func readBounded(_ url: URL, maximumBytes: Int, budget: PreviewBudget) throws -> Data {
    try budget.check()
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true else { throw EPUBParseError.malformedChapter }
    guard let size = values.fileSize, size <= maximumBytes else { throw EPUBParseError.tooLarge }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var data = Data()
    while let chunk = try handle.read(upToCount: 64 * 1_024), !chunk.isEmpty {
        try budget.check()
        guard chunk.count <= maximumBytes - data.count else { throw EPUBParseError.tooLarge }
        data.append(chunk)
    }
    return data
}

func rejectEntityDeclarations(in data: Data) throws {
    // XML keywords are ASCII. Match their byte representations in ASCII-compatible
    // encodings and both UTF-16/32 byte orders, with or without a BOM. Decoding a
    // UTF-8 chapter as every possible encoding wastes time and temporary memory.
    let token = Array("<!ENTITY".utf8)
    let encodings = [(width: 1, offset: 0), (2, 0), (2, 1), (4, 0), (4, 3)]
    try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
        for marker in bytes.indices where bytes[marker] == token[0] {
            for (width, offset) in encodings {
                let start = marker - offset
                guard start >= 0, start.isMultiple(of: width),
                      token.count * width <= bytes.count - start else { continue }
                var matches = true
                for character in token.indices {
                    for position in 0..<width {
                        var byte = bytes[start + character * width + position]
                        if position == offset {
                            if (0x61...0x7a).contains(byte) { byte -= 0x20 }
                            if byte != token[character] { matches = false; break }
                        } else if byte != 0 { matches = false; break }
                    }
                    if !matches { break }
                }
                if matches { throw EPUBParseError.malformedPackage }
            }
        }
    }
}
