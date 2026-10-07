import Foundation

enum HTMLRenderer {
    private struct ChapterDocument {
        let source: URL
        let body: XMLElement
        let sectionID: String
    }

    static func render(_ package: EPUBPackage, budget: PreviewBudget) throws -> String {
        let resolver = ResourceResolver(root: package.extractionRoot)
        var documents: [ChapterDocument] = []
        var anchors: [String: String] = [:]
        var sourceBytes = 0
        for (index, chapter) in package.chapters.enumerated() {
            try budget.check()
            let source = try resolver.contained(chapter.url)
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
            }
            let section = "ch\(index)"
            if anchors[source.path] == nil { anchors[source.path] = section }
            var ordinal = 0
            try visit(body, budget: budget) { element in
                let identifiers = [element.attribute(forName: "id")?.stringValue,
                                   element.attribute(forName: "name")?.stringValue].compactMap { $0 }
                guard !identifiers.isEmpty else { return }
                let id = "\(section)-a\(ordinal)"
                ordinal += 1
                for original in identifiers where anchors[source.path + "#" + original] == nil {
                    anchors[source.path + "#" + original] = id
                }
                element.removeAttribute(forName: "id")
                element.removeAttribute(forName: "name")
                element.addAttribute(XMLNode.attribute(withName: "id", stringValue: id) as! XMLNode)
            }
            documents.append(ChapterDocument(source: source, body: body, sectionID: section))
        }

        var sections: [String] = []
        var outputBytes = 0
        for chapter in documents {
            try budget.check()
            for child in chapter.body.children ?? [] {
                if let element = child as? XMLElement {
                    try sanitize(element, source: chapter.source, resolver: resolver, anchors: anchors, budget: budget)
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
            sections.append(section)
        }
        let html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1"/>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; connect-src 'none'; img-src file: data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'"/>
        <style>\(readerCSS)</style></head><body><main id="content">\(sections.joined(separator: "\n"))</main></body></html>
        """
        guard html.utf8.count <= budget.limits.maximumHTMLBytes else { throw EPUBParseError.tooLarge }
        try budget.check()
        return html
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
                                 anchors: [String: String], budget: PreviewBudget) throws {
        try budget.check()
        let tag = element.localName?.lowercased() ?? ""
        if blockedElements.contains(tag) { element.detach(); return }
        for child in element.children ?? [] {
            if let childElement = child as? XMLElement {
                try sanitize(childElement, source: source, resolver: resolver, anchors: anchors, budget: budget)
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
                    replacement = imageURL(value, source: source, resolver: resolver)
                } else { replacement = nil }
            } else if name == "src" {
                replacement = tag == "img" ? imageURL(value, source: source, resolver: resolver) : nil
            } else if name == "aria-labelledby" || name == "aria-describedby" {
                let ids = value.split(whereSeparator: { $0.isWhitespace }).compactMap { anchors[source.path + "#" + $0] }
                replacement = ids.isEmpty ? nil : ids.joined(separator: " ")
            } else if name == "dir" {
                replacement = ["ltr", "rtl", "auto"].contains(value) ? value : nil
            } else if svgAttributes.contains(name) {
                if value.lowercased().contains("url(") {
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

    private static func imageURL(_ reference: String, source: URL, resolver: ResourceResolver) -> String? {
        let lower = reference.lowercased()
        if lower.hasPrefix("data:") {
            let prefixes = ["data:image/png;base64,", "data:image/jpeg;base64,", "data:image/gif;base64,", "data:image/webp;base64,"]
            guard let prefix = prefixes.first(where: { lower.hasPrefix($0) }),
                  Data(base64Encoded: String(reference.dropFirst(prefix.count))) != nil else { return nil }
            return reference
        }
        guard let url = try? resolver.resolve(reference, relativeTo: source),
              ["png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "bmp", "tif", "tiff"].contains(url.pathExtension.lowercased()),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return url.absoluteString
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
        "svg", "g", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "text", "tspan", "defs", "use", "image",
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
    #content { max-width: 48rem; margin-inline: auto; }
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
