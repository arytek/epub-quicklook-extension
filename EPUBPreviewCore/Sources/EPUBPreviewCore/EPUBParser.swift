import Foundation
import ZIPFoundation

public struct EPUBParser: Sendable {
    public let limits: PreviewLimits

    public init(limits: PreviewLimits = PreviewLimits()) {
        self.limits = limits
    }

    public func preparePreview(at url: URL, temporaryParent: URL? = nil) throws -> PreparedPreview {
        // XML/URL objects created by a detached worker have no UI run-loop pool.
        return try autoreleasepool {
            let start = ProcessInfo.processInfo.systemUptime
            let budget = PreviewBudget(limits: limits)
            try budget.check()
            let didStart = url.startAccessingSecurityScopedResource()
            defer { if didStart { url.stopAccessingSecurityScopedResource() } }
            let parent = temporaryParent ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("EPUBQuickLookPreviews", isDirectory: true)
            let workspace = try PreviewWorkspace(parent: parent)
            do {
                let extracted = workspace.url.appendingPathComponent("book", isDirectory: true)
                let extractionStart = ProcessInfo.processInfo.systemUptime
                try unpack(at: url, to: extracted, budget: budget)
                let extractionEnd = ProcessInfo.processInfo.systemUptime
                let package = try parse(at: extracted, budget: budget)
                let packageEnd = ProcessInfo.processInfo.systemUptime
                let (html, unreadableChapters) = try HTMLRenderer.render(package, budget: budget)
                let renderingEnd = ProcessInfo.processInfo.systemUptime
                try budget.check()
                let index = workspace.url.appendingPathComponent("preview.html")
                try html.write(to: index, atomically: true, encoding: .utf8)
                try budget.check()
                let end = ProcessInfo.processInfo.systemUptime
                let metrics = PreviewMetrics(extractionSeconds: extractionEnd - extractionStart,
                    packageSeconds: packageEnd - extractionEnd, renderingSeconds: renderingEnd - packageEnd,
                    writingSeconds: end - renderingEnd, totalSeconds: end - start, htmlBytes: html.utf8.count)
                return PreparedPreview(workspace: workspace, indexURL: index, chapterCount: package.chapters.count,
                    unreadableChapterCount: unreadableChapters, metrics: metrics)
            } catch {
                workspace.cleanup()
                throw error
            }
        }
    }

    public func parsePackage(at root: URL) throws -> EPUBPackage {
        try parse(at: root, budget: PreviewBudget(limits: limits))
    }

    public func buildSingleHTML(from package: EPUBPackage) throws -> (html: String, baseURL: URL) {
        let html = try HTMLRenderer.render(package, budget: PreviewBudget(limits: limits)).html
        return (html, package.extractionRoot)
    }

    private func unpack(at source: URL, to destination: URL, budget: PreviewBudget) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let sourceValues = try source.resourceValues(forKeys: [.isDirectoryKey])
        if sourceValues.isDirectory == true {
            try copyDirectory(source, to: destination, budget: budget)
            return
        }

        let archive: Archive
        do { archive = try Archive(url: source, accessMode: .read) }
        catch { throw EPUBParseError.invalidArchive }
        let resolver = ResourceResolver(root: destination)
        var entries: [Entry] = []
        var declaredBytes: UInt64 = 0
        for entry in archive {
            try budget.check()
            guard entries.count < limits.maximumEntries else { throw EPUBParseError.tooLarge }
            guard entry.type != .symlink else { throw EPUBParseError.unsafePath }
            _ = try resolver.archivePath(entry.path)
            let size = entry.uncompressedSize
            guard size <= UInt64(limits.maximumExpandedBytes) - declaredBytes else { throw EPUBParseError.tooLarge }
            declaredBytes += size
            entries.append(entry)
        }
        var expandedBytes = 0
        for entry in entries {
            try budget.check()
            let output = try resolver.archivePath(entry.path)
            if entry.type == .directory {
                try fm.createDirectory(at: output, withIntermediateDirectories: true)
                continue
            }
            guard !fm.fileExists(atPath: output.path) else { throw EPUBParseError.invalidArchive }
            try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: output.path, contents: nil) else { throw EPUBParseError.invalidArchive }
            let handle = try FileHandle(forWritingTo: output)
            defer { try? handle.close() }
            var written: UInt64 = 0
            let checksum = try archive.extract(entry, bufferSize: 64 * 1_024) { chunk in
                try budget.check()
                guard chunk.count <= limits.maximumExpandedBytes - expandedBytes else { throw EPUBParseError.tooLarge }
                expandedBytes += chunk.count
                written += UInt64(chunk.count)
                guard written <= entry.uncompressedSize else { throw EPUBParseError.invalidArchive }
                try handle.write(contentsOf: chunk)
            }
            guard checksum == entry.checksum, written == entry.uncompressedSize else { throw EPUBParseError.invalidArchive }
        }
    }

    private func copyDirectory(_ source: URL, to destination: URL, budget: PreviewBudget) throws {
        let fm = FileManager.default
        let sourceRoot = source.standardizedFileURL.resolvingSymlinksInPath()
        var enumerationError: Error?
        guard let enumerator = fm.enumerator(at: sourceRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey],
            errorHandler: { _, error in enumerationError = error; return false }) else { throw EPUBParseError.invalidArchive }
        let resolver = ResourceResolver(root: destination)
        var count = 0
        var expandedBytes = 0
        for case let file as URL in enumerator {
            try budget.check()
            count += 1
            guard count <= limits.maximumEntries else { throw EPUBParseError.tooLarge }
            let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            guard values.isSymbolicLink != true else { throw EPUBParseError.unsafePath }
            let canonicalFile = try ResourceResolver(root: sourceRoot).contained(file)
            let relative = canonicalFile.pathComponents.dropFirst(sourceRoot.pathComponents.count).joined(separator: "/")
            let output = try resolver.archivePath(relative)
            if values.isDirectory == true {
                try fm.createDirectory(at: output, withIntermediateDirectories: true)
            } else {
                guard values.isRegularFile == true else { throw EPUBParseError.invalidArchive }
                try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard fm.createFile(atPath: output.path, contents: nil) else { throw EPUBParseError.invalidArchive }
                let reader = try FileHandle(forReadingFrom: file)
                let writer = try FileHandle(forWritingTo: output)
                defer { try? reader.close(); try? writer.close() }
                while let chunk = try reader.read(upToCount: 64 * 1_024), !chunk.isEmpty {
                    try budget.check()
                    guard chunk.count <= limits.maximumExpandedBytes - expandedBytes else { throw EPUBParseError.tooLarge }
                    expandedBytes += chunk.count
                    try writer.write(contentsOf: chunk)
                }
            }
        }
        if let error = enumerationError { throw error }
    }

    private func parse(at root: URL, budget: PreviewBudget) throws -> EPUBPackage {
        try budget.check()
        let resolver = ResourceResolver(root: root)
        let container = root.appendingPathComponent("META-INF/container.xml")
        var candidates: [URL] = []
        if FileManager.default.fileExists(atPath: container.path) {
            let document = try metadataDocument(at: resolver.contained(container), budget: budget)
            let nodes = try document.nodes(forXPath: "//*[local-name()='rootfile']")
            for case let node as XMLElement in nodes {
                let media = node.attribute(forName: "media-type")?.stringValue
                guard media == nil || media == "application/oebps-package+xml",
                      let path = node.attribute(forName: "full-path")?.stringValue else { continue }
                let url = try resolver.resolve(path, relativeTo: resolver.root.appendingPathComponent(".epub-root"))
                candidates.append(url)
            }
        }
        // A stable fallback helps older Apple directory packages without container.xml.
        if candidates.isEmpty {
            let enumerator = FileManager.default.enumerator(at: root,
                includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])
            var visited = 0
            while let url = enumerator?.nextObject() as? URL {
                try budget.check()
                visited += 1
                guard visited <= limits.maximumEntries else { throw EPUBParseError.tooLarge }
                if url.pathExtension.lowercased() == "opf" { candidates.append(try resolver.contained(url)) }
            }
            candidates.sort { $0.path < $1.path }
        }
        guard !candidates.isEmpty else { throw EPUBParseError.packageNotFound }
        var lastError: Error = EPUBParseError.packageNotFound
        for candidate in candidates {
            try budget.check()
            do {
                let package = try parseOPF(candidate, resolver: resolver, budget: budget)
                try checkEncryption(package, budget: budget)
                return package
            } catch let error as EPUBParseError where error == .unsafePath || error == .tooLarge || error == .timedOut || error == .encrypted {
                throw error
            } catch is CancellationError { throw CancellationError() }
            catch { lastError = error }
        }
        throw lastError
    }

    private func parseOPF(_ url: URL, resolver: ResourceResolver, budget: PreviewBudget) throws -> EPUBPackage {
        let document = try metadataDocument(at: url, budget: budget)
        guard document.rootElement()?.localName == "package" else { throw EPUBParseError.malformedPackage }
        var manifest: [String: ManifestItem] = [:]
        var orderedItems: [ManifestItem] = []
        let items = try document.nodes(forXPath: "/*[local-name()='package']/*[local-name()='manifest']/*[local-name()='item']")
        for case let item as XMLElement in items {
            guard let id = item.attribute(forName: "id")?.stringValue, !id.isEmpty,
                  let href = item.attribute(forName: "href")?.stringValue, !href.isEmpty,
                  manifest[id] == nil else { throw EPUBParseError.malformedPackage }
            let value = ManifestItem(id: id, href: href, media: item.attribute(forName: "media-type")?.stringValue ?? "",
                properties: Set((item.attribute(forName: "properties")?.stringValue ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init)))
            manifest[id] = value
            orderedItems.append(value)
        }
        let nodes = try document.nodes(forXPath: "/*[local-name()='package']/*[local-name()='spine']/*[local-name()='itemref']")
        var chapters: [EPUBChapter] = []
        for case let node as XMLElement in nodes {
            try budget.check()
            // Skip entries that name no file; the rest of the book is still readable.
            guard let id = node.attribute(forName: "idref")?.stringValue,
                  let item = manifest[id] else { continue }
            let chapterURL = try resolver.resolve(item.href, relativeTo: url)
            let supportedMedia = ["application/xhtml+xml", "text/html", "image/svg+xml"]
            if supportedMedia.contains(item.media) || ["xhtml", "html", "htm", "svg"].contains(chapterURL.pathExtension.lowercased()) {
                chapters.append(EPUBChapter(url: chapterURL, mediaType: item.media))
            }
        }
        guard !chapters.isEmpty, chapters.count <= limits.maximumEntries else { throw EPUBParseError.malformedPackage }
        var package = EPUBPackage(extractionRoot: resolver.root, packageDocumentURL: url, chapters: chapters)
        package.metadata = try BookInformation.metadata(document, items: orderedItems, source: url, resolver: resolver)
        let ncxID = try document.nodes(forXPath: "/*[local-name()='package']/*[local-name()='spine']/@toc").first?.stringValue
        package.navigation = try BookInformation.navigation(items: orderedItems, ncxID: ncxID, source: url, resolver: resolver, budget: budget)
        return package
    }

    private func metadataDocument(at url: URL, budget: PreviewBudget) throws -> XMLDocument {
        let data = try readBounded(url, maximumBytes: min(limits.maximumChapterBytes, 1_024 * 1_024), budget: budget)
        try rejectEntityDeclarations(in: data)
        do { return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) }
        catch { throw EPUBParseError.malformedPackage }
    }

    private func checkEncryption(_ package: EPUBPackage, budget: PreviewBudget) throws {
        let url = package.extractionRoot.appendingPathComponent("META-INF/encryption.xml")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let resolver = ResourceResolver(root: package.extractionRoot)
        let document = try metadataDocument(at: resolver.contained(url), budget: budget)
        let refs = try document.nodes(forXPath: "//*[local-name()='CipherReference']/@URI")
        let chapters = Set(package.chapters.map { $0.url.path })
        for ref in refs {
            if let uri = ref.stringValue {
                let encryptedURL = try resolver.resolve(uri, relativeTo: resolver.root.appendingPathComponent(".epub-root"))
                if chapters.contains(encryptedURL.path) { throw EPUBParseError.encrypted }
            }
        }
    }
}
