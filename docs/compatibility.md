# App compatibility checklist

Real-app capture cannot be tested automatically. After changing `Sources/SelectionCapture`, go through this list in each app and fill in the table.

For each app check:

1. **Selection and sentence**: a word in a plain paragraph shows its whole sentence.
2. **Link and code**: a sentence containing a link or `inline code` is complete, also when the link or the code is what you selected.
3. **Position**: the popup is beside the selection, not at the mouse pointer.
4. **Clipboard**: copy something first. After the lookup, pasting still gives what you copied.

| App | Bundle ID | Read by | 1. Sentence | 2. Link and code | 3. Position | 4. Clipboard | Checked |
|---|---|---|---|---|---|---|---|
| Preview | `com.apple.Preview` | Accessibility | Yes | n/a | Yes | | 2026-12-15, before other apps were added |
| Claude | `com.anthropic.claudefordesktop` | Text markers | Yes | | | | 2026-12-15, the learner reported that it works, without details per check |
| Antigravity | `com.google.antigravity` | Text markers | Yes, in the message box | | Yes | Yes | 2026-12-15; the learner confirmed it again after image placeholders were removed |
| Helium | `net.imput.helium` | Text markers | Yes | Yes | Yes | | 2026-12-15, on a local test page |
| Notion | `notion.id` | Text markers | | | | | |
| VS Code | `com.microsoft.VSCode` | Text markers or copy | | | | | |
| Antigravity IDE | `com.google.antigravity-ide` | Text markers or copy | | | | | |

"Read by" is what the app is expected to use. The capture prototype read selection, sentence and position in Claude, Antigravity and Helium on 2026-12-14, and once each in Notion and Antigravity IDE, where the sentence was partial. VS Code was not tried.

Antigravity's message box reported U+FFFC characters in front of the sentence. They are now replaced by spaces.

Also check once:

- In Helium, "Reading…" appears at once. While AeroSpace is running the answer can take about 4.5 seconds to start. The clipboard is never used.
- In an app that gives only the **Selection**, the popup says "No context found" and explains the most common **Sense**.
- With nothing selected, the popup says "No text is selected", in VS Code too, where Command+C would copy the whole line.
- In a password field of a web page: "Password fields are never read".

## How text is read

| Kind of app | How it is asked | How long it may take |
|---|---|---|
| Native | Selected range, or text markers in Safari | 1.5 s |
| Electron (has `Electron Framework.framework`) | `AXManualAccessibility` is set on every **Lookup** | 2.5 s |
| Chromium browser (listed in `AppKind`) | `AXEnhancedUserInterface` is set only when it is off | 4.5 s |

Electron apps and Chromium browsers are also asked when they come to the front, and a browser once a second while it stays there, because AeroSpace switches it off. Only the request is made early; text is read only on a **Lookup**. Excluded apps are not asked.

Only when this finds nothing in a native or Electron app does Smart Lookup press Command+C for you and put the clipboard back. It never does so while any app has secure input on. Clipboard managers may still record the copied text.
