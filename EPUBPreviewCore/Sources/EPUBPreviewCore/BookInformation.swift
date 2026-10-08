import Foundation

public struct EPUBMetadata: Sendable {
    public let title: String?
    public let creators: [String]
    public let languages: [String]
    public let coverURL: URL?

    public init(title: String? = nil, creators: [String] = [], languages: [String] = [], coverURL: URL? = nil) {
        self.title = title
        self.creators = creators
        self.languages = languages
        self.coverURL = coverURL
    }
}

public struct EPUBNavigationEntry: Sendable {
    public let title: String
    public let targetURL: URL?
    public let children: [EPUBNavigationEntry]

    public init(title: String, targetURL: URL?, children: [EPUBNavigationEntry] = []) {
        self.title = title
        self.targetURL = targetURL
        self.children = children
    }
}

struct ManifestItem {
    let id: String
    let href: String
    let media: String
    let properties: Set<String>
}

/// Optional book information is bounded independently of the required reading order.
/// Only plain labels and contained URLs reach the renderer; publisher markup is never copied.
enum BookInformation {
    static func label(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return normalized.isEmpty ? nil : String(normalized.prefix(1_024))
    }

    static func metadata(_ document: XMLDocument, items: [ManifestItem], source: URL,
                         resolver: ResourceResolver) throws -> EPUBMetadata {
        let path = "/*[local-name()='package']/*[local-name()='metadata']"
        func values(_ name: String) throws -> [String] {
            try document.nodes(forXPath: path + "/*[local-name()='\(name)']").prefix(100).compactMap { label($0.stringValue) }
        }
        let legacyID = try document.nodes(forXPath: path + "/*[local-name()='meta'][@name='cover']/@content").first?.stringValue
        let candidates = items.filter { $0.properties.contains("cover-image") } + items.filter { $0.id == legacyID }
        let cover = candidates.compactMap { item -> URL? in
            guard item.media.hasPrefix("image/"), let url = try? resolver.resolve(item.href, relativeTo: source),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            return url
        }.first
        return try EPUBMetadata(title: values("title").first, creators: values("creator"), languages: values("language"), coverURL: cover)
    }

    static func navigation(items: [ManifestItem], ncxID: String?, source: URL,
                           resolver: ResourceResolver, budget: PreviewBudget) throws -> [EPUBNavigationEntry] {
        // Prefer EPUB 3 nav; fall back to the spine's NCX, then a legacy NCX item.
        let candidates = items.filter { $0.properties.contains("nav") } +
            items.filter { $0.id == ncxID && $0.media == "application/x-dtbncx+xml" } +
            items.filter { $0.media == "application/x-dtbncx+xml" && $0.id != ncxID }
        for item in candidates {
            try budget.check()
            guard let url = try? resolver.resolve(item.href, relativeTo: source) else { continue }
            do {
                let data = try readBounded(url, maximumBytes: min(budget.limits.maximumChapterBytes, 1_024 * 1_024), budget: budget)
                try rejectEntityDeclarations(in: data)
                let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
                let isNCX = item.media == "application/x-dtbncx+xml"
                let root: XMLElement?
                if isNCX {
                    root = try document.nodes(forXPath: "/*[local-name()='ncx']/*[local-name()='navMap']").first as? XMLElement
                } else {
                    root = try document.nodes(forXPath: "//*[local-name()='nav']").compactMap { $0 as? XMLElement }.first {
                        ($0.attribute(forLocalName: "type", uri: "http://www.idpf.org/2007/ops")?.stringValue ?? "")
                            .split(whereSeparator: { $0.isWhitespace }).contains("toc")
                    }.flatMap { children($0, "ol").first }
                }
                guard let root else { continue }
                var count = 0
                let entries = try outline(root, ncx: isNCX, source: url, resolver: resolver, budget: budget, depth: 0, count: &count)
                if !entries.isEmpty { return entries }
            } catch is CancellationError { throw CancellationError() }
            catch EPUBParseError.timedOut { throw EPUBParseError.timedOut }
            catch { continue } // Optional damaged or unsupported navigation must not hide the book.
        }
        return []
    }

    private static func children(_ element: XMLElement, _ name: String) -> [XMLElement] {
        (element.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
    }

    private static func plainText(_ node: XMLNode, depth: Int = 0) -> String {
        guard depth < 32 else { return "" }
        if node.kind == .text { return node.stringValue ?? "" }
        if let element = node as? XMLElement, ["script", "style", "ol"].contains(element.localName?.lowercased() ?? "") { return "" }
        return (node.children ?? []).map { plainText($0, depth: depth + 1) }.joined()
    }

    private static func outline(_ root: XMLElement, ncx: Bool, source: URL, resolver: ResourceResolver,
                                budget: PreviewBudget, depth: Int, count: inout Int) throws -> [EPUBNavigationEntry] {
        try budget.check()
        guard depth < 32 else { return [] }
        var result: [EPUBNavigationEntry] = []
        for item in children(root, ncx ? "navPoint" : "li") {
            try budget.check()
            guard count < 1_000 else { break }
            count += 1
            let labelNode = ncx ? children(item, "navLabel").first :
                (item.children ?? []).compactMap { $0 as? XMLElement }.first { ["a", "span"].contains($0.localName ?? "") }
            let reference = ncx ? children(item, "content").first?.attribute(forName: "src")?.stringValue :
                labelNode?.attribute(forName: "href")?.stringValue
            let target = reference.flatMap { try? resolver.resolve($0, relativeTo: source) }
            let childRoot = ncx ? item : children(item, "ol").first
            let nested = try childRoot.map { try outline($0, ncx: ncx, source: source, resolver: resolver,
                                                        budget: budget, depth: depth + 1, count: &count) } ?? []
            if let title = labelNode.flatMap({ label(plainText($0)) }), target != nil || !nested.isEmpty {
                result.append(EPUBNavigationEntry(title: title, targetURL: target, children: nested))
            } else { result += nested }
        }
        return result
    }
}
