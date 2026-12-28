import Foundation

public struct PreviewLimits: Sendable {
    public var maximumEntries: Int
    public var maximumExpandedBytes: Int
    public var maximumChapterBytes: Int
    public var maximumHTMLBytes: Int
    public var preparationTimeout: TimeInterval

    public init(maximumEntries: Int = 10_000, maximumExpandedBytes: Int = 256 * 1_024 * 1_024,
                maximumChapterBytes: Int = 16 * 1_024 * 1_024, maximumHTMLBytes: Int = 32 * 1_024 * 1_024,
                preparationTimeout: TimeInterval = 20) {
        self.maximumEntries = maximumEntries
        self.maximumExpandedBytes = maximumExpandedBytes
        self.maximumChapterBytes = maximumChapterBytes
        self.maximumHTMLBytes = maximumHTMLBytes
        self.preparationTimeout = preparationTimeout
    }
}

public enum EPUBParseError: Error, LocalizedError, Sendable, Equatable {
    case packageNotFound, malformedPackage, malformedChapter, unsafePath, invalidArchive, encrypted, tooLarge, timedOut

    public var errorDescription: String? {
        switch self {
        case .packageNotFound: return "The book does not contain a readable EPUB package."
        case .malformedPackage: return "The book's package or reading order is invalid."
        case .malformedChapter: return "This book could not be read. Its chapters may be missing or damaged."
        case .unsafePath: return "The book refers to a file outside its EPUB package."
        case .invalidArchive: return "The EPUB archive is damaged or contains unsupported file entries."
        case .encrypted: return "This book contains encrypted chapters. Open it in its authorized reading app."
        case .tooLarge: return "This book is too large for a Quick Look preview. Open it in a reading app."
        case .timedOut: return "Preparing this book took too long. Open it in a reading app."
        }
    }
}

public struct EPUBChapter: Sendable {
    public let url: URL
    public let mediaType: String
}

public struct EPUBPackage: Sendable {
    public let extractionRoot: URL
    public let packageDocumentURL: URL
    public let chapters: [EPUBChapter]
    public var metadata = EPUBMetadata()
    public var navigation: [EPUBNavigationEntry] = []
    public var spineURLs: [URL] { chapters.map(\.url) }
    public var rootFolder: URL { packageDocumentURL.deletingLastPathComponent() }
}

/// The caller keeps these files alive until WebKit has stopped using the preview.
public struct PreparedPreview: Sendable {
    private let workspace: PreviewWorkspace
    public var workspaceURL: URL { workspace.url }
    public let indexURL: URL
    public let chapterCount: Int
    /// Chapters shown as a short note because their file is missing or damaged.
    public let unreadableChapterCount: Int
    public let metrics: PreviewMetrics

    init(workspace: PreviewWorkspace, indexURL: URL, chapterCount: Int, unreadableChapterCount: Int, metrics: PreviewMetrics) {
        self.workspace = workspace
        self.indexURL = indexURL
        self.chapterCount = chapterCount
        self.unreadableChapterCount = unreadableChapterCount
        self.metrics = metrics
    }

    public func cleanup() {
        workspace.cleanup()
    }
}

/// Monotonic preparation timings; excludes WebKit loading and contains no book content or paths.
public struct PreviewMetrics: Sendable, Codable {
    public let extractionSeconds: TimeInterval
    public let packageSeconds: TimeInterval
    public let renderingSeconds: TimeInterval
    public let writingSeconds: TimeInterval
    public let totalSeconds: TimeInterval
    public let htmlBytes: Int
}

struct PreviewBudget {
    let limits: PreviewLimits
    private let deadline: TimeInterval

    init(limits: PreviewLimits) {
        self.limits = limits
        deadline = ProcessInfo.processInfo.systemUptime + limits.preparationTimeout
    }

    func check() throws {
        if Task<Never, Never>.isCancelled { throw CancellationError() }
        guard ProcessInfo.processInfo.systemUptime < deadline else { throw EPUBParseError.timedOut }
        guard limits.maximumEntries > 0, limits.maximumExpandedBytes > 0,
              limits.maximumChapterBytes > 0, limits.maximumHTMLBytes > 0 else { throw EPUBParseError.tooLarge }
    }
}
