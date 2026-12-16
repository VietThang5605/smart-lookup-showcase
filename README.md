# Smart Lookup

Smart Lookup is an AI-powered macOS menu bar app for learning English vocabulary where you meet it. Select a word or short phrase in any app, press **Control+Option+D**, and a small popup explains in simple English what it means *in that sentence*.

![The popup with its three tabs: Meaning, Picture it and Tiếng Việt](docs/images/popup.png)

Saved expressions are kept with every sentence they were met in:

![The Vocabulary window, showing "put up with" and the two sentences it was saved from](docs/images/vocabulary.png)

The project is a native Swift app with no third-party dependencies. It reads the selection and its surrounding sentence from other apps through the macOS Accessibility API, streams explanations from a choice of AI providers, and keeps lookup history and vocabulary in a local SQLite database.

> **Repository Note:** This repository is a cleaned showcase version of the original development project. The commit history was reset so it only includes the current source code, tests and documentation.

## Features

- Explanations for the meaning used in the sentence, not a list of dictionary senses. Selecting "put" in "She put up with the noise" explains "put up with".
- Works across PDFs in Preview, Chromium browsers, and Electron apps such as Claude and Antigravity.
- Two optional tabs: a short scene that illustrates the meaning, and a Vietnamese translation.
- Streamed answers from OpenAI, Google Gemini, DeepSeek or OpenRouter, each with the user's own API key.
- Lookup history that answers repeated lookups instantly and offline.
- Vocabulary with sense matching: the same meaning met in a new sentence is added to the existing entry, while a different meaning gets its own.
- Adjustable English level (A2 to C1), custom shortcut, open at login, and guided first-run setup.
- Privacy controls: password fields and excluded apps are never read, and API keys are stored only in the macOS Keychain.

## Tech Stack

- **Language:** Swift 6.2
- **UI:** SwiftUI, AppKit
- **System APIs:** Accessibility (AXUIElement), Carbon hot keys, Keychain Services, AVFoundation speech
- **Text processing:** NaturalLanguage
- **Storage:** SQLite
- **AI:** OpenAI, Google Gemini, DeepSeek and OpenRouter, through streaming chat completions
- **Testing:** Swift Testing

## Architecture Overview

```text
Global shortcut
  -> Selection capture (Accessibility, or copying as a fallback)
  -> Lookup core (finds the sentence and its context)
  -> Lookup history (SQLite) -> stored answer, shown at once
  -> AI provider             -> streamed answer, then stored
  -> Popup -> Save -> Vocabulary (SQLite)
```

The core has no UI, app or provider dependencies, so its behaviour is tested through its public interface with capture and the network faked.

Key implementation areas:

- `Sources/LookupCore`: sentence and context finding, lookup progress, reuse of earlier answers, history and vocabulary.
- `Sources/SelectionCapture`: reads the selection and the text around it from native, Chromium and Electron apps.
- `Sources/AIClient`: provider definitions, prompts, streaming, error handling and Keychain access.
- `Sources/Store`: SQLite storage and schema migrations.
- `Sources/SmartLookup`: menu bar item, global shortcut, popup, history and vocabulary windows, and Settings.
- `Sources/CompareModels`: developer tool that compares models on speed, cost and blind-rated quality.
- `Tests/LookupCoreTests`: automated tests. No API key is needed.

## Engineering Highlights

- **Every app exposes text differently.** Preview reports character ranges, while web-based apps use text markers and split a sentence at each link or piece of inline code. Capture widens outwards from the selection until it has the whole sentence and a neighbour on each side.
- **Accessibility is off by default in Chromium and Electron.** The app requests it early, when such an app comes to the front, and waits for the text tree to be built.
- **Repeated words.** When a word occurs several times, its position is used to find the one that was selected, even when an app counts characters differently.
- **Less data sent.** A lookup sends only the selection, about 1,000 characters of context, and up to 10 related vocabulary entries for sense matching. It never sends the app name or the rest of the page.

## Requirements

- macOS 26 or later
- Xcode 26 (Swift 6.2)
- An API key for one of the supported AI providers

## Local Setup

```bash
make run
```

This builds `build/Smart Lookup.app` and starts it in the menu bar. On first start, a window guides you through the two things it needs:

1. Accessibility permission, in System Settings › Privacy & Security › Accessibility.
2. An API key for an AI provider, pasted into the app and stored in the Keychain.

There is no environment file, and no credentials belong in this repository.

## Scripts

```bash
make test            # Run the automated tests
make app             # Build the app
make run             # Build the app and start it
make compare-models  # Compare AI models; shows the cost and asks first
```

## Documentation

- [User and developer guide](docs/guide.md): settings, providers, privacy, signing and manual checks
- [App compatibility](docs/compatibility.md): how text is read and what was checked in each app
- [Glossary](GLOSSARY.md): the terms used in the code and documentation
