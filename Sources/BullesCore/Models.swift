import Foundation

/// One transcribed word. Times are milliseconds from the start of the audio.
public struct Word: Codable, Equatable {
    public var text: String
    public var start: Int
    public var end: Int

    public init(text: String, start: Int, end: Int) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// A rectangle in global screen points, origin at the top left of the main display.
public struct Frame: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct ElementInfo: Codable, Equatable {
    public var app: String
    public var bundleID: String?
    public var windowTitle: String?
    public var role: String
    public var name: String?
    public var value: String?
    public var domID: String?
    public var domClasses: [String]
    public var url: String?
    public var frame: Frame?
    /// Ancestors from the outermost to the element itself.
    public var path: [String]

    public init(app: String, bundleID: String? = nil, windowTitle: String? = nil, role: String,
                name: String? = nil, value: String? = nil, domID: String? = nil,
                domClasses: [String] = [], url: String? = nil, frame: Frame? = nil, path: [String] = []) {
        self.app = app
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.role = role
        self.name = name
        self.value = value
        self.domID = domID
        self.domClasses = domClasses
        self.url = url
        self.frame = frame
        self.path = path
    }

    /// CSS-like selector built from the DOM id and classes, when the element is web content.
    public var selector: String? {
        var s = ""
        if let domID, !domID.isEmpty { s += "#" + domID }
        for c in domClasses where !c.isEmpty { s += "." + c }
        return s.isEmpty ? nil : s
    }

    /// The selector cut down to the id, or to the first two classes, for titles.
    public var shortSelector: String? {
        if let domID, !domID.isEmpty { return "#" + domID }
        let classes = domClasses.filter { !$0.isEmpty }
        guard !classes.isEmpty else { return nil }
        return "." + classes.prefix(2).joined(separator: ".") + (classes.count > 2 ? "…" : "")
    }
}

public struct VisualReview: Codable {
    public let intent: String
    public let targetIndex: Int?
    public init(intent: String, targetIndex: Int?) {
        self.intent = intent
        self.targetIndex = targetIndex
    }
}

public struct Annotation: Codable {
    public var speechStartMs: Int?
    public var visualReview: VisualReview?
    public var index: Int
    public var timeMs: Int
    public var element: ElementInfo?
    public var screenshot: String?
    public var text: String

    public init(index: Int, timeMs: Int, element: ElementInfo? = nil, screenshot: String? = nil, text: String = "") {
        self.index = index
        self.timeMs = timeMs
        self.element = element
        self.screenshot = screenshot
        self.text = text
    }
}

public struct Session: Codable {
    public var startedAt: Date
    public var durationMs: Int
    public var language: String?
    public var annotations: [Annotation]
    /// Speech that is not attached to any annotation.
    public var restStartMs: Int?
    public var rest: String
    public var transcriptionError: String?

    public init(startedAt: Date, durationMs: Int, language: String? = nil, annotations: [Annotation] = [],
                rest: String = "", transcriptionError: String? = nil) {
        self.startedAt = startedAt
        self.durationMs = durationMs
        self.language = language
        self.annotations = annotations
        self.rest = rest
        self.transcriptionError = transcriptionError
    }

    private enum CodingKeys: String, CodingKey {
        case startedAt, durationMs, language, annotations, rest, restStartMs, transcriptionError
        /// Name of `rest` in the first sessions that were saved.
        case intro
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        durationMs = try values.decode(Int.self, forKey: .durationMs)
        language = try values.decodeIfPresent(String.self, forKey: .language)
        annotations = try values.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
        restStartMs = try values.decodeIfPresent(Int.self, forKey: .restStartMs)
        rest = try values.decodeIfPresent(String.self, forKey: .rest)
            ?? values.decodeIfPresent(String.self, forKey: .intro) ?? ""
        transcriptionError = try values.decodeIfPresent(String.self, forKey: .transcriptionError)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(startedAt, forKey: .startedAt)
        try values.encode(durationMs, forKey: .durationMs)
        try values.encodeIfPresent(language, forKey: .language)
        try values.encode(annotations, forKey: .annotations)
        try values.encodeIfPresent(restStartMs, forKey: .restStartMs)
        try values.encode(rest, forKey: .rest)
        try values.encodeIfPresent(transcriptionError, forKey: .transcriptionError)
    }

    /// The first words of the session, to recognise it in a list.
    public var preview: String {
        let texts = annotations.map(\.text) + [rest]
        return texts.first { !$0.isEmpty } ?? ""
    }
}
