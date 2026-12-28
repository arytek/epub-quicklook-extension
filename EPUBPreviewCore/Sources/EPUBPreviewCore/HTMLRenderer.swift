import Foundation

enum HTMLRenderer {
    private struct ChapterDocument {
        let source: URL
        let body: XMLElement
        let sectionID: String
        let title: String
    }

    static func render(_ package: EPUBPackage, budget: PreviewBudget) throws -> (html: String, unreadableChapters: Int) {
        let resolver = ResourceResolver(root: package.extractionRoot)
        let images = ImageResources(resolver: resolver, budget: budget)
        var documents: [ChapterDocument] = []
        var anchors: [String: String] = [:]
        var sourceBytes = 0
        var unreadableChapters = 0
        for (index, chapter) in package.chapters.enumerated() {
            try autoreleasepool {
                try budget.check()
                let source = try resolver.contained(chapter.url)
                let section = "ch\(index)"
                if anchors[source.path] == nil { anchors[source.path] = section }
                do {
                    let loaded = try loadChapter(source, index: index, sectionID: section, sourceBytes: &sourceBytes, budget: budget)
                    documents.append(loaded.document)
                    // Added only after the whole chapter was read, so links never
                    // point into a chapter that was replaced by a note.
                    anchors.merge(loaded.anchors) { existing, _ in existing }
                } catch where isChapterDamage(error) {
                    // One bad chapter should not hide the rest of the book.
                    unreadableChapters += 1
                    let body = XMLElement(name: "body")
                    body.addChild(XMLElement(name: "p", stringValue: unreadableChapterNote))
                    documents.append(ChapterDocument(source: source, body: body, sectionID: section, title: "Chapter \(index + 1)"))
                }
            }
        }
        guard unreadableChapters < documents.count else { throw EPUBParseError.malformedChapter }

        var sections: [String] = []
        var outputBytes = 0
        for chapter in documents {
            let section = try autoreleasepool {
                try budget.check()
                for child in chapter.body.children ?? [] {
                    if let element = child as? XMLElement {
                        try sanitize(element, source: chapter.source, resolver: resolver, anchors: anchors, budget: budget, images: images)
                    } else if child.kind != .text { child.detach() }
                }
                let content = (chapter.body.children ?? []).map { $0.xmlString(options: [.nodeExpandEmptyElement]) }.joined()
                let direction = ["ltr", "rtl", "auto"].contains(chapter.body.attribute(forName: "dir")?.stringValue ?? "")
                    ? " dir=\"\(chapter.body.attribute(forName: "dir")!.stringValue!)\"" : ""
                let language = chapter.body.attribute(forName: "lang")?.stringValue
                    ?? chapter.body.attribute(forName: "xml:lang")?.stringValue
                let lang = language.map { " lang=\"\(escape($0))\"" } ?? ""
                let section = "<section class=\"chapter\" id=\"\(chapter.sectionID)\"\(direction)\(lang)>\(content)</section>"
                let size = section.utf8.count
                guard size <= budget.limits.maximumHTMLBytes - outputBytes else { throw EPUBParseError.tooLarge }
                outputBytes += size
                return section
            }
            sections.append(section)
        }
        let information = try bookHeader(package, images: images, budget: budget)
        var entryCount = 0
        var outline = try contents(package.navigation, anchors: anchors, budget: budget, depth: 0, count: &entryCount)
        if outline.isEmpty {
            outline = documents.map { "<li><a href=\"#\($0.sectionID)\" dir=\"auto\">\(escape($0.title))</a></li>" }.joined()
        }
        let navigation = "<details id=\"book-contents\"><summary>Contents</summary><nav aria-label=\"Table of contents\"><ol>\(outline)</ol></nav></details>"
        let html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1"/>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; connect-src 'none'; img-src file: data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'"/>
        <style>\(readerCSS)</style></head><body>\(information)\(navigation)<main id="content" tabindex="-1">\(sections.joined(separator: "\n"))</main><footer><a href="#book-contents">Back to contents</a></footer></body></html>
        """
        guard html.utf8.count <= budget.limits.maximumHTMLBytes else { throw EPUBParseError.tooLarge }
        try budget.check()
        return (html, unreadableChapters)
    }

    private static let unreadableChapterNote = "This chapter is missing or damaged and can’t be shown."

    /// Unsafe paths, encryption, size and time limits, and cancellation still stop
    /// the preview. Only unreadable content inside a single chapter is recoverable.
    private static func isChapterDamage(_ error: Error) -> Bool {
        switch error as? EPUBParseError {
        case .malformedChapter, .malformedPackage: return true
        case nil: return !(error is CancellationError)
        default: return false
        }
    }

    private static func loadChapter(_ source: URL, index: Int, sectionID: String, sourceBytes: inout Int,
                                    budget: PreviewBudget) throws -> (document: ChapterDocument, anchors: [String: String]) {
        let data = try readBounded(source, maximumBytes: budget.limits.maximumChapterBytes, budget: budget)
        guard data.count <= budget.limits.maximumHTMLBytes - sourceBytes else { throw EPUBParseError.tooLarge }
        sourceBytes += data.count
        try rejectEntityDeclarations(in: data)
        let document = try chapterDocument(data)
        let body: XMLElement
        if document.rootElement()?.localName?.lowercased() == "svg", let svg = document.rootElement() {
            body = XMLElement(name: "body")
            body.addChild(svg.copy() as! XMLElement)
        } else {
            guard let found = try document.nodes(forXPath: "//*[local-name()='body']").first as? XMLElement else {
                throw EPUBParseError.malformedChapter
            }
            body = found
            // HTML-root language/direction normally apply to the body.
            // Preserve that inheritance when replacing it with a section.
            if let root = document.rootElement() {
                if body.attribute(forName: "dir") == nil, let direction = root.attribute(forName: "dir")?.stringValue {
                    body.addAttribute(XMLNode.attribute(withName: "dir", stringValue: direction) as! XMLNode)
                }
                if body.attribute(forName: "lang") == nil, body.attribute(forName: "xml:lang") == nil,
                   let language = root.attribute(forName: "lang")?.stringValue ?? root.attribute(forName: "xml:lang")?.stringValue {
                    body.addAttribute(XMLNode.attribute(withName: "lang", stringValue: language) as! XMLNode)
                }
            }
        }
        var anchors: [String: String] = [:]
        var ordinal = 0
        var heading: String?
        try visit(body, budget: budget) { element in
            if heading == nil, ["h1", "h2"].contains(element.localName?.lowercased() ?? "") {
                heading = BookInformation.label(element.stringValue).map { String($0.prefix(160)) }
            }
            let identifiers = [element.attribute(forName: "id")?.stringValue,
                               element.attribute(forName: "name")?.stringValue].compactMap { $0 }
            guard !identifiers.isEmpty else { return }
            let id = "\(sectionID)-a\(ordinal)"
            ordinal += 1
            for original in identifiers where anchors[source.path + "#" + original] == nil {
                anchors[source.path + "#" + original] = id
            }
            element.removeAttribute(forName: "id")
            element.removeAttribute(forName: "name")
            element.addAttribute(XMLNode.attribute(withName: "id", stringValue: id) as! XMLNode)
        }
        return (ChapterDocument(source: source, body: body, sectionID: sectionID, title: heading ?? "Chapter \(index + 1)"), anchors)
    }

    private static func bookHeader(_ package: EPUBPackage, images: ImageResources, budget: PreviewBudget) throws -> String {
        try budget.check()
        let metadata = package.metadata
        let title = escape(metadata.title ?? "Untitled book")
        var cover = ""
        if let url = metadata.coverURL, let reference = try images.reference(url.absoluteString, source: package.packageDocumentURL, embedRaster: false, absoluteCover: url) {
            cover = "<img class=\"book-cover\" src=\"\(escape(reference))\" alt=\"Cover\"/>"
        }
        let authors = metadata.creators.isEmpty ? "" : "<p class=\"book-authors\" dir=\"auto\">\(escape(metadata.creators.joined(separator: "; ")))</p>"
        let languages = metadata.languages.isEmpty ? "" : "<p class=\"book-languages\">Language: <bdi>\(escape(metadata.languages.joined(separator: ", ")))</bdi></p>"
        return "<header class=\"book-header\">\(cover)<div><h1 dir=\"auto\">\(title)</h1>\(authors)\(languages)</div></header>"
    }

    private static func contents(_ entries: [EPUBNavigationEntry], anchors: [String: String], budget: PreviewBudget,
                                 depth: Int, count: inout Int) throws -> String {
        try budget.check()
        guard depth < 32 else { return "" }
        var result = ""
        for entry in entries {
            try budget.check()
            guard count < 1_000 else { break }
            count += 1
            let nested = try contents(entry.children, anchors: anchors, budget: budget, depth: depth + 1, count: &count)
            let target = entry.targetURL.flatMap { url -> String? in
                let fragment = url.fragment?.removingPercentEncoding ?? url.fragment
                return anchors[url.path + ((fragment?.isEmpty == false) ? "#" + fragment! : "")]
            }
            guard target != nil || !nested.isEmpty else { continue }
            let title = escape(entry.title)
            let label = target.map { "<a href=\"#\($0)\" dir=\"auto\">\(title)</a>" } ?? "<span dir=\"auto\">\(title)</span>"
            result += "<li>\(label)\(nested.isEmpty ? "" : "<ol>" + nested + "</ol>")</li>"
        }
        return result
    }

    private static func chapterDocument(_ data: Data) throws -> XMLDocument {
        let options: XMLNode.Options = [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace]
        if let document = try? XMLDocument(data: data, options: options),
           let root = document.rootElement(),
           root.localName?.lowercased() == "svg" || (try? document.nodes(forXPath: "//*[local-name()='body']").isEmpty) == false {
            return document
        }
        guard let document = try? XMLDocument(data: data, options: [options, .documentTidyHTML]),
              !(try document.nodes(forXPath: "//*[local-name()='body']")).isEmpty else {
            throw EPUBParseError.malformedChapter
        }
        return document
    }

    private static func visit(_ element: XMLElement, budget: PreviewBudget, depth: Int = 0, action: (XMLElement) -> Void) throws {
        try budget.check()
        guard depth < 256 else { throw EPUBParseError.malformedChapter }
        action(element)
        for case let child as XMLElement in element.children ?? [] {
            try visit(child, budget: budget, depth: depth + 1, action: action)
        }
    }

    private static func sanitize(_ element: XMLElement, source: URL, resolver: ResourceResolver,
                                 anchors: [String: String], budget: PreviewBudget, images: ImageResources,
                                 embedRaster: Bool = false) throws {
        try budget.check()
        let tag = element.localName?.lowercased() ?? ""
        if blockedElements.contains(tag) { element.detach(); return }
        for child in element.children ?? [] {
            if let childElement = child as? XMLElement {
                try sanitize(childElement, source: source, resolver: resolver, anchors: anchors, budget: budget,
                             images: images, embedRaster: embedRaster)
            } else if child.kind != .text { child.detach() }
        }
        guard allowedElements.contains(tag) else {
            if let parent = element.parent as? XMLElement {
                var index = element.index
                for child in element.children ?? [] {
                    child.detach()
                    parent.insertChild(child, at: index)
                    index += 1
                }
                element.detach()
            }
            return
        }
        for attribute in element.attributes ?? [] {
            let name = attribute.localName?.lowercased() ?? ""
            let value = attribute.stringValue ?? ""
            var replacement: String? = value
            if name == "href" {
                if tag == "a" || tag == "use" {
                    replacement = anchorURL(value, source: source, resolver: resolver, anchors: anchors)
                } else if tag == "image" {
                    replacement = try images.reference(value, source: source, embedRaster: embedRaster)
                } else { replacement = nil }
            } else if name == "src" {
                replacement = tag == "img" ? try images.reference(value, source: source, embedRaster: embedRaster) : nil
            } else if name == "aria-labelledby" || name == "aria-describedby" {
                let ids = value.split(whereSeparator: { $0.isWhitespace }).compactMap { anchors[source.path + "#" + $0] }
                replacement = ids.isEmpty ? nil : ids.joined(separator: " ")
            } else if name == "dir" {
                replacement = ["ltr", "rtl", "auto"].contains(value) ? value : nil
            } else if svgAttributes.contains(name) {
                if value.lowercased().contains("url") || value.contains("\\") {
                    if value.hasPrefix("url(#"), value.hasSuffix(")"),
                       let target = anchors[source.path + "#" + value.dropFirst(5).dropLast()] {
                        replacement = "url(#\(target))"
                    } else { replacement = nil }
                }
            } else if !allowedAttributes.contains(name) {
                replacement = nil
            }
            if let replacement = replacement { attribute.stringValue = replacement }
            else if let attributeName = attribute.name { element.removeAttribute(forName: attributeName) }
        }
    }

    private static func anchorURL(_ reference: String, source: URL, resolver: ResourceResolver,
                                  anchors: [String: String]) -> String? {
        guard let url = try? resolver.resolve(reference, relativeTo: source) else { return nil }
        let fragment = url.fragment?.removingPercentEncoding ?? url.fragment
        let key = url.path + ((fragment?.isEmpty == false) ? "#" + fragment! : "")
        return anchors[key].map { "#" + $0 }
    }

    /// SVG images are separate documents, so sanitize them too. Embed their
    /// local images to preserve rendering in WebKit's secure image mode without
    /// changing any source files or creating unowned generated assets.
    private final class ImageResources {
        let resolver: ResourceResolver
        let budget: PreviewBudget
        var svgCache: [String: String] = [:]
        var processing: Set<String> = []
        var embeddedBytes = 0

        init(resolver: ResourceResolver, budget: PreviewBudget) {
            self.resolver = resolver
            self.budget = budget
        }

        func reference(_ reference: String, source: URL, embedRaster: Bool, absoluteCover: URL? = nil) throws -> String? {
            try budget.check()
            let lower = reference.lowercased()
            if lower.hasPrefix("data:") {
                let prefixes = ["data:image/png;base64,", "data:image/jpeg;base64,", "data:image/gif;base64,", "data:image/webp;base64,"]
                guard let prefix = prefixes.first(where: { lower.hasPrefix($0) }),
                      Data(base64Encoded: String(reference.dropFirst(prefix.count))) != nil else { return nil }
                if embedRaster { try charge(reference.utf8.count) }
                return reference
            }
            guard let url = try? (absoluteCover.map { try resolver.contained($0) } ?? resolver.resolve(reference, relativeTo: source)),
                  let mime = Self.mimeTypes[url.pathExtension.lowercased()],
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            if mime == "image/svg+xml" {
                if let cached = svgCache[url.path] {
                    try charge(cached.utf8.count)
                    return try withFragment(cached, from: url)
                }
                guard !processing.contains(url.path) else { return nil }
                guard processing.count < 16 else { throw EPUBParseError.tooLarge }
                processing.insert(url.path)
                defer { processing.remove(url.path) }
                let data = try readBounded(url, maximumBytes: budget.limits.maximumChapterBytes, budget: budget)
                // Damaged image assets can be omitted while the chapter remains readable.
                guard (try? rejectEntityDeclarations(in: data)) != nil,
                      let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
                      let svg = document.rootElement(), svg.localName?.lowercased() == "svg" else { return nil }
                var anchors: [String: String] = [:]
                try visit(svg, budget: budget) { element in
                    if let id = element.attribute(forName: "id")?.stringValue { anchors[url.path + "#" + id] = id }
                }
                try sanitize(svg, source: url, resolver: resolver, anchors: anchors, budget: budget,
                             images: self, embedRaster: true)
                let encoded = try inlineData(Data(svg.xmlString(options: [.nodeExpandEmptyElement]).utf8), mime: mime)
                svgCache[url.path] = encoded
                return try withFragment(encoded, from: url)
            }
            if embedRaster {
                let data = try readBounded(url, maximumBytes: budget.limits.maximumChapterBytes, budget: budget)
                return try inlineData(data, mime: mime)
            }
            return url.absoluteString
        }

        private func inlineData(_ data: Data, mime: String) throws -> String {
            let prefix = "data:\(mime);base64,"
            let size = ((data.count + 2) / 3) * 4 + prefix.utf8.count
            try charge(size)
            return prefix + data.base64EncodedString()
        }

        private func charge(_ bytes: Int) throws {
            guard bytes <= budget.limits.maximumHTMLBytes - embeddedBytes else { throw EPUBParseError.tooLarge }
            embeddedBytes += bytes
        }

        private func withFragment(_ dataURL: String, from url: URL) throws -> String {
            guard let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment else {
                return dataURL
            }
            try charge(fragment.utf8.count + 1)
            return dataURL + "#" + fragment
        }

        private static let mimeTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
            "gif": "image/gif", "webp": "image/webp", "avif": "image/avif", "svg": "image/svg+xml",
            "bmp": "image/bmp", "tif": "image/tiff", "tiff": "image/tiff"]
    }

    private static func escape(_ string: String) -> String {
        string.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static let blockedElements: Set<String> = [
        "script", "style", "link", "meta", "base", "iframe", "frame", "frameset", "object", "embed", "applet",
        "form", "input", "button", "textarea", "select", "video", "audio", "source", "track", "foreignobject",
        "animate", "animatetransform", "animatemotion", "set"
    ]
    private static let allowedElements: Set<String> = [
        "p", "div", "span", "section", "article", "aside", "header", "footer", "nav", "main", "h1", "h2", "h3", "h4", "h5", "h6",
        "a", "img", "picture", "br", "hr", "blockquote", "pre", "code", "em", "strong", "b", "i", "u", "s", "small", "sub", "sup",
        "mark", "abbr", "cite", "q", "del", "ins", "kbd", "samp", "var", "bdi", "bdo", "wbr", "ruby", "rt", "rp",
        "ul", "ol", "li", "dl", "dt", "dd", "table", "thead", "tbody", "tfoot", "tr", "td", "th", "caption", "colgroup", "col",
        "figure", "figcaption", "details", "summary", "time", "address", "center",
        "svg", "g", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "text", "tspan", "defs", "use", "image", "view",
        "title", "desc", "lineargradient", "radialgradient", "stop", "clippath", "mask", "pattern",
        "math", "mrow", "mi", "mn", "mo", "mtext", "mspace", "ms", "msup", "msub", "msubsup", "mfrac", "msqrt", "mroot",
        "mtable", "mtr", "mtd", "mover", "munder", "munderover", "semantics", "annotation"
    ]
    private static let allowedAttributes: Set<String> = [
        "id", "lang", "dir", "title", "alt", "colspan", "rowspan", "scope", "start", "reversed", "type", "open",
        "role", "aria-label", "aria-hidden", "datetime", "encoding"
    ]
    private static let svgAttributes: Set<String> = [
        "viewbox", "width", "height", "x", "y", "x1", "x2", "y1", "y2", "cx", "cy", "r", "rx", "ry", "d", "points",
        "fill", "fill-rule", "fill-opacity", "stroke", "stroke-width", "stroke-opacity", "stroke-linecap", "stroke-linejoin",
        "opacity", "transform", "preserveaspectratio", "offset", "stop-color", "stop-opacity", "gradientunits", "gradienttransform",
        "clip-path", "mask", "patternunits", "patterntransform", "font-size", "text-anchor"
    ]

    private static let readerCSS = """
    :root { color-scheme: light dark; }
    body { margin: 0; padding: 24px; font: 17px/1.65 -apple-system, BlinkMacSystemFont, sans-serif; overflow-wrap: break-word; }
    #content, .book-header, #book-contents, footer { max-width: 48rem; margin-inline: auto; }
    .book-header { display: flex; gap: 1.25rem; align-items: flex-start; margin-block-end: 1.5rem; }
    .book-header > div { min-width: 0; flex: 1; }
    .book-header h1 { font-size: 1.65rem; margin-block: 0 0.5rem; }
    .book-header p { margin-block: 0.35rem; }
    .book-cover { width: 6rem; max-height: 9rem; object-fit: contain; flex-shrink: 0; }
    .book-languages { font-size: 0.85rem; }
    #book-contents { border-block: 1px solid #888; padding-block: 0.75rem; margin-block-end: 2rem; }
    summary { cursor: pointer; font-weight: 600; }
    nav ol { padding-inline-start: 1.5rem; }
    nav li { margin-block: 0.4rem; }
    a:focus, summary:focus { outline: 2px solid LinkText; outline-offset: 3px; }
    footer { margin-block: 2rem; }
    @media (max-width: 400px) { .book-header { gap: 0.75rem; } .book-cover { width: 4rem; } }
    .chapter { margin-block: 2.5rem; }
    .chapter:first-child { margin-block-start: 0; }
    img, svg { max-width: 100%; height: auto; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; }
    blockquote { border-inline-start: 3px solid #888; padding-inline-start: 1rem; margin-inline: 0; }
    code, pre { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
    pre, table { max-width: 100%; overflow-x: auto; }
    pre { white-space: pre-wrap; }
    table { display: block; border-collapse: collapse; }
    td, th { padding: 0.35em 0.6em; border: 1px solid #888; }
    a { color: LinkText; text-underline-offset: 0.15em; }
    figure { margin-inline: 0; }
    """
}
