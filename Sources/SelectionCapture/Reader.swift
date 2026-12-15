import ApplicationServices
import Carbon.HIToolbox
import LookupCore

/// One read of one app. Accessibility calls block, so this runs off the main thread.
struct Reader {
    let target: Target
    let app: AXUIElement
    let deadline: Date

    init(_ target: Target) {
        self.target = target
        deadline = Date().addingTimeInterval(target.kind.patience)
        app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
    }

    func read() -> CaptureResult {
        var isFirst = true, isEmpty = false
        /// What to settle for when no text around it turns up.
        var withoutPassage: CapturedSelection?, extraRounds = 0
        repeat {
            // Checked before anything is read, so a password is never touched.
            if isSecure() { return .secureInput }
            target.kind.requestAccessibility(of: app, isFirst: isFirst)
            isFirst = false
            let focused = element(attribute(app, kAXFocusedUIElementAttribute))
            for candidate in candidates(focused: focused) {
                guard let found = readMarkers(candidate) ?? readRange(candidate) else { continue }
                if found.passage != nil { return .captured(found) }
                if withoutPassage == nil { withoutPassage = found }
            }
            if var found = withoutPassage {
                // Tagged PDFs keep the text in the group's children.
                if target.kind == .native, let focused { found.passage = readGroup(focused, selection: found.selection) }
                // A tree that is still being built can have the selection before the text around it.
                if found.passage != nil || target.kind == .native || extraRounds == 3 { return .captured(found) }
                extraRounds += 1
            }
            isEmpty = focused.map(hasEmptySelection) ?? false
            // The accessibility tree can take a moment to build the first time.
            usleep(100_000)
        } while Date() < deadline && !Task.isCancelled

        if let withoutPassage { return .captured(withoutPassage) }
        // A native app itself says when nothing is selected.
        guard target.kind.mayBeCopiedFrom, !(target.kind == .native && isEmpty) else { return .nothingSelected }
        if isSecure() { return .secureInput }
        guard let selection = nonEmpty(CopiedSelection.read(from: target.pid)) else { return .nothingSelected }
        return .captured(CapturedSelection(selection: selection, sourceApp: target.app))
    }

    private func hasEmptySelection(_ e: AXUIElement) -> Bool {
        guard let value = attribute(e, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) && range.location >= 0 && range.length == 0
    }

    private func isSecure() -> Bool {
        // Secure input is system-wide: a background app (or a terminal's secure keyboard entry) can
        // hold it. Refuse only when the app being read holds it, or when the owner is unknown.
        if IsSecureEventInputEnabled() {
            let session = CGSessionCopyCurrentDictionary() as? [String: Any]
            guard let owner = session?["kCGSSessionSecureInputPID"] as? Int, owner != target.pid else { return true }
        }
        guard let focused = element(attribute(app, kAXFocusedUIElementAttribute)) else { return false }
        return isSecureField(focused)
    }

    /// The focused element and its ancestors, then a bounded search of the focused window.
    private func candidates(focused: AXUIElement?) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var current = focused
        while let e = current, found.count < 40 {
            found.append(e)
            current = element(attribute(e, kAXParentAttribute))
        }
        var queue: [AXUIElement] = []
        if let focused { queue.append(focused) }
        if let window = element(attribute(app, kAXFocusedWindowAttribute)) { queue.append(window) }
        var i = 0
        while i < queue.count, i < 1_500, Date() < deadline {
            let e = queue[i]
            i += 1
            found.append(e)
            queue.append(contentsOf: children(e).prefix(200))
        }
        return found
    }

    /// How many enclosing elements to try for more text.
    static let maximumDepth = 12

    /// Web pages, in browsers, Electron apps and Safari, describe text by markers instead of offsets.
    private func readMarkers(_ e: AXUIElement) -> CapturedSelection? {
        guard let selected = markerRange(attribute(e, "AXSelectedTextMarkerRange")), !isSecureField(e) else { return nil }
        func text(_ range: AXTextMarkerRange) -> String? {
            parameter(e, "AXStringForTextMarkerRange", range) as? String
        }
        guard let selection = nonEmpty(text(selected)) else { return nil }
        var captured = CapturedSelection(selection: selection, sourceApp: target.app)
        captured.selectionBounds = rect(parameter(e, "AXBoundsForTextMarkerRange", selected)).map(toAppKit)

        let start = AXTextMarkerRangeCopyStartMarker(selected)
        /// The part of `range` in front of the selection.
        func textBefore(in range: AXTextMarkerRange) -> String {
            text(AXTextMarkerRangeCreate(nil, AXTextMarkerRangeCopyStartMarker(range), start)) ?? ""
        }
        var enclosing = element(parameter(e, "AXUIElementForTextMarker", start))
        if captured.selectionBounds == nil, let enclosing, let all = markerRange(parameter(e, "AXTextMarkerRangeForUIElement", enclosing)) {
            // Helium can give no position for markers; the text element knows it for the same characters.
            var range = CFRange(location: textBefore(in: all).utf16.count, length: selection.utf16.count)
            if let range = AXValueCreate(.cfRange, &range) {
                captured.selectionBounds = rect(parameter(enclosing, kAXBoundsForRangeParameterizedAttribute, range)).map(toAppKit)
            }
        }

        // Links and inline code are elements of their own, so one element can hold only part of a
        // sentence. Each step reads the larger element in one piece, because joining parts would lose
        // the line breaks between them.
        for _ in 0..<Self.maximumDepth {
            guard let current = enclosing, Date() < deadline else { break }
            if let all = markerRange(parameter(e, "AXTextMarkerRangeForUIElement", current)), let whole = text(all) {
                if let passage = Passage(webText: whole, before: textBefore(in: all), selection: selection) {
                    captured.passage = passage
                    if passage.hasFullContext(for: selection) { break }
                }
                // Larger elements would only cost time.
                if whole.utf16.count > 2 * Passage.radius { break }
            }
            if attribute(current, kAXRoleAttribute) as? String == "AXWebArea" { break }
            enclosing = element(attribute(current, kAXParentAttribute))
        }
        return captured
    }

    /// Text elements with a selected range. Preview reports the selected text on every element,
    /// but only the one holding it has a valid range; the others return nonsense.
    private func readRange(_ e: AXUIElement) -> CapturedSelection? {
        guard !isSecureField(e), let selection = nonEmpty(attribute(e, kAXSelectedTextAttribute) as? String) else { return nil }
        var captured = CapturedSelection(selection: selection, sourceApp: target.app)
        guard let value = attribute(e, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else {
            return captured
        }
        var range = CFRange()
        let limit = 1_000_000_000
        guard AXValueGetValue(value as! AXValue, .cfRange, &range),
              range.location >= 0, range.length > 0, range.location < limit, range.length < limit else { return captured }
        captured.selectionBounds = rect(parameter(e, kAXBoundsForRangeParameterizedAttribute, value)).map(toAppKit)

        func passage(_ text: String) -> Passage {
            Passage(text: text, selectionOffset: range.location - lower, lineBreaks: target.kind.lineBreaks)
        }
        let lower = max(0, range.location - Passage.radius)
        let upper = range.location + range.length + Passage.radius
        if let all = attribute(e, kAXValueAttribute) as? NSString, all.length >= range.location + range.length {
            let text = all.substring(with: NSRange(location: lower, length: min(upper, all.length) - lower))
            captured.passage = passage(text)
        } else {
            let total = (attribute(e, kAXNumberOfCharactersAttribute) as? Int) ?? upper
            var wanted = CFRange(location: lower, length: min(upper, max(total, range.location + range.length)) - lower)
            if let request = AXValueCreate(.cfRange, &wanted),
               let text = parameter(e, kAXStringForRangeParameterizedAttribute, request) as? String {
                captured.passage = passage(text)
            }
        }
        return captured
    }

    /// Tagged PDFs: Preview reports the selection on a group without a range, so read the group's
    /// own text, one piece per line. A repeated word is taken from the piece nearest to the mouse.
    private func readGroup(_ group: AXUIElement, selection: String) -> Passage? {
        var pieces: [(text: String, frame: CGRect?)] = []
        var stack = [group], visited = 0
        while let e = stack.popLast(), visited < 800 {
            visited += 1
            if isSecureField(e) { continue }
            let kids = children(e)
            if kids.isEmpty, let text = nonEmpty(attribute(e, kAXValueAttribute) as? String)
                ?? nonEmpty(attribute(e, kAXDescriptionAttribute) as? String)
                ?? nonEmpty(attribute(e, kAXTitleAttribute) as? String) {
                pieces.append((text, frame(e)))
            }
            stack.append(contentsOf: kids.reversed())
        }
        let needle = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "", offset: Int?, nearest = CGFloat.infinity
        for piece in pieces {
            if !text.isEmpty { text += "\n" }
            if piece.text.contains(needle) {
                let distance = piece.frame.map { distanceToMouse($0) } ?? .greatestFiniteMagnitude
                if offset == nil || distance < nearest {
                    nearest = distance
                    offset = text.utf16.count
                }
            }
            text += piece.text
        }
        // A phrase selected across two lines is in no single piece; search the whole text then.
        return Passage(text: text, selectionOffset: offset ?? 0, offsetIsExact: false)
    }

    private func distanceToMouse(_ frame: CGRect) -> CGFloat {
        let m = target.mouse
        return hypot(max(frame.minX - m.x, 0, m.x - frame.maxX), max(frame.minY - m.y, 0, m.y - frame.maxY))
    }

    /// Accessibility rectangles have their origin at the top left of the primary screen.
    private func toAppKit(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: target.primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}
