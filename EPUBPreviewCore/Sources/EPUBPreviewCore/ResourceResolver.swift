import Foundation

struct ResourceResolver {
    let root: URL

    init(root: URL) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }

    func contained(_ url: URL) throws -> URL {
        guard url.isFileURL else { throw EPUBParseError.unsafePath }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let rootComponents = root.pathComponents
        guard resolved.pathComponents.starts(with: rootComponents),
              !resolved.path.contains("\0") else { throw EPUBParseError.unsafePath }
        return resolved
    }

    func resolve(_ reference: String, relativeTo document: URL) throws -> URL {
        guard !reference.contains("\\"), !reference.hasPrefix("//"),
              URLComponents(string: reference)?.scheme == nil else { throw EPUBParseError.unsafePath }
        // Root-relative references occur in older, non-conforming books.
        let base = reference.hasPrefix("/") ? root.appendingPathComponent(".epub-root") : document
        let relative = reference.hasPrefix("/") ? String(reference.dropFirst()) : reference
        guard let url = URL(string: relative, relativeTo: base)?.absoluteURL else {
            throw EPUBParseError.unsafePath
        }
        let fragment = url.fragment
        let query = url.query
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        parts?.fragment = nil
        parts?.query = nil
        guard let fileURL = parts?.url else { throw EPUBParseError.unsafePath }
        let safe = try contained(fileURL)
        var result = URLComponents(url: safe, resolvingAgainstBaseURL: true)
        result?.fragment = fragment
        result?.query = query
        guard let resultURL = result?.url else { throw EPUBParseError.unsafePath }
        return resultURL
    }

    func archivePath(_ path: String) throws -> URL {
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.isEmpty else {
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
    // Check the encodings XMLDocument accepts, including BOM-marked UTF-16/32.
    let encodings: [String.Encoding] = [.utf8, .utf16, .utf32, .isoLatin1]
    for encoding in encodings {
        if let text = String(data: data, encoding: encoding),
           text.range(of: "<!ENTITY", options: .caseInsensitive) != nil {
            throw EPUBParseError.malformedPackage
        }
    }
}
