import CoreGraphics
import Foundation

/// The external edge that reads the **Selection** from the frontmost app.
/// Implementations must refuse excluded apps, password fields and secure input before reading anything.
public protocol SelectionCapturing: Sendable {
    /// `excluded` has the bundle IDs of apps that must not be read.
    func captureSelection(excluding excluded: Set<String>) async -> CaptureResult
}

public enum CaptureResult: Sendable, Equatable {
    case captured(CapturedSelection)
    case nothingSelected
    /// A password field or secure input was active, so nothing was read.
    case secureInput
    /// The learner does not want this app to be read, so nothing was.
    case excludedApp(SourceApp)
    case accessibilityNotGranted
}

public struct CapturedSelection: Sendable, Equatable {
    public var selection: String
    /// Text around the selection, read in one piece. Nil when the app exposes only the selected text.
    public var passage: Passage?
    /// Where the selection is on screen, in AppKit screen coordinates (origin at the bottom left).
    public var selectionBounds: CGRect?
    public var sourceApp: SourceApp

    public init(selection: String, passage: Passage? = nil, selectionBounds: CGRect? = nil, sourceApp: SourceApp) {
        self.selection = replacingImages(selection)
        self.passage = passage
        self.selectionBounds = selectionBounds
        self.sourceApp = sourceApp
    }
}

/// Apps report U+FFFC in place of an icon or image. A space has the same length, so offsets stay valid.
private func replacingImages(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{FFFC}", with: " ")
}

/// Text around the **Selection**, as the app reported it, line breaks included and images as spaces.
public struct Passage: Sendable, Equatable {
    public var text: String
    /// Where the selection starts in `text`, in UTF-16 units. When the selected text occurs
    /// more than once, the occurrence nearest to this offset is the one that was selected.
    public var selectionOffset: Int
    /// False when the app reports only the piece of text holding the selection, so that a word
    /// occurring twice in that piece cannot be told apart.
    public var offsetIsExact: Bool
    /// What a line break means in `text`.
    public var lineBreaks: LineBreaks

    public enum LineBreaks: Sendable, Equatable {
        /// Also where a full line ran out of room, as on a PDF page.
        case wrapLines
        /// Between paragraphs, list items and cells, as on a web page.
        case separateBlocks
    }

    public init(text: String, selectionOffset: Int, offsetIsExact: Bool = true, lineBreaks: LineBreaks = .wrapLines) {
        self.text = replacingImages(text)
        self.selectionOffset = selectionOffset
        self.offsetIsExact = offsetIsExact
        self.lineBreaks = lineBreaks
    }

    /// How much text is kept on each side of the selection, in UTF-16 units.
    public static let radius = 1_500

    /// Text of a web page with `before` in front of the selection. Nil when it lacks the selection
    /// or holds nothing else. Browsers can count line breaks in `before` differently, so the nearest occurrence is used.
    public init?(webText text: String, before: String, selection: String) {
        let untrimmed = replacingImages(selection)
        let selection = untrimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selection.isEmpty else { return nil }
        let leading = untrimmed.prefix { $0.isWhitespace }.utf16.count
        let whole = replacingImages(text) as NSString, expected = before.utf16.count + leading
        var place: NSRange?, from = 0
        while from < whole.length {
            let found = whole.range(of: selection, options: .literal, range: NSRange(location: from, length: whole.length - from))
            if found.location == NSNotFound { break }
            if let nearest = place, abs(nearest.location - expected) <= abs(found.location - expected) { break }
            place = found
            from = NSMaxRange(found)
        }
        guard let place else { return nil }
        // Some pages stack copies of a word on top of each other to draw it: "cachecachecache".
        let first = max(0, place.location - Self.radius), last = min(whole.length, NSMaxRange(place) + Self.radius)
        var start = whole.substring(with: NSRange(location: first, length: place.location - first))
        var end = whole.substring(with: NSRange(location: NSMaxRange(place), length: last - NSMaxRange(place)))
        if selection.count > 2 {
            while start.hasSuffix(selection) { start.removeLast(selection.count) }
            while end.hasPrefix(selection) { end.removeFirst(selection.count) }
        }
        if (start + end).allSatisfy(\.isWhitespace) { return nil }
        self.init(text: start + selection + end, selectionOffset: start.utf16.count, lineBreaks: .separateBlocks)
    }

    /// Whether the sentence holding the selection is whole and has a neighbour on each side, so that
    /// reading more of the page would add nothing to the **Context**.
    public func hasFullContext(for selection: String) -> Bool {
        SentenceContext(self, selection: replacingImages(selection))?.isSurrounded ?? false
    }
}

public struct SourceApp: Sendable, Equatable {
    public var name: String
    public var bundleID: String?

    public init(name: String, bundleID: String?) {
        self.name = name
        self.bundleID = bundleID
    }

    public func isExcluded(by bundleIDs: Set<String>) -> Bool {
        guard let bundleID else { return false }
        return bundleIDs.contains { Self.bundleID($0, covers: bundleID) }
    }

    /// Whether the second is the same app or one inside it, such as its menu bar part. macOS ignores
    /// case in bundle IDs.
    static func bundleID(_ bundleID: String, covers other: String) -> Bool {
        let bundleID = bundleID.lowercased(), other = other.lowercased()
        return other == bundleID || other.hasPrefix(bundleID + ".")
    }
}
