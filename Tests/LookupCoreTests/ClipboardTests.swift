import AppKit
import SelectionCapture
import Testing

/// Uses a private pasteboard, never the learner's clipboard.
@MainActor @Suite struct Copying {
    let pasteboard = NSPasteboard.withUniqueName()

    @Test func putsBackEveryItemInEveryFormat() throws {
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        first.setString("plain", forType: .string)
        first.setData(Data([1, 2, 3]), forType: .init("com.example.custom"))
        second.setString("<b>rich</b>", forType: .html)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])

        let saved = try #require(Clipboard(pasteboard))
        pasteboard.clearContents()
        pasteboard.setString("put up with", forType: .string)
        saved.restore(to: pasteboard)

        let items = try #require(pasteboard.pasteboardItems)
        #expect(items.count == 2)
        #expect(items.first?.string(forType: .string) == "plain")
        #expect(items.first?.data(forType: .init("com.example.custom")) == Data([1, 2, 3]))
        #expect(items.last?.string(forType: .html) == "<b>rich</b>")
    }

    @Test func leavesAnEmptyClipboardEmpty() throws {
        pasteboard.clearContents()
        let saved = try #require(Clipboard(pasteboard))
        pasteboard.setString("put", forType: .string)
        saved.restore(to: pasteboard)
        #expect(pasteboard.pasteboardItems?.isEmpty == true)
    }

    @Test func ignoresWhatIsNotASelection() {
        pasteboard.clearContents()
        pasteboard.setString("put", forType: .string)
        #expect(CopiedSelection.selectedText(on: pasteboard) == "put")
        // VS Code with no selection.
        pasteboard.setData(#"{"version":1,"isFromEmptySelection":true}"#.data(using: .utf16LittleEndian),
                           forType: .init("org.chromium.web-custom-data"))
        #expect(CopiedSelection.selectedText(on: pasteboard) == nil)
        // Finder with a file selected.
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(filePath: "/tmp/report.pdf") as NSURL])
        #expect(CopiedSelection.selectedText(on: pasteboard) == nil)
    }
}
