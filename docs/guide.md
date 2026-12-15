# User and developer guide

A personal macOS menu bar app for learning English vocabulary where you meet it. Select a word or short phrase in any app and press **Control+Option+D**. A small popup explains, in simple English, what the **Expression** means in that **Context**. Terms in bold are defined in [`GLOSSARY.md`](../GLOSSARY.md).

Requires macOS 26 or later and Xcode 26 (Swift 6.2).

## Build, test and run

| Command | What it does |
|---|---|
| `make test` | Runs the automated tests (`swift test`) |
| `make app` | Builds `build/Smart Lookup.app` |
| `make run` | Builds the app, quits any running copy and starts it |

The app lives in the menu bar and has no Dock icon. Quit it from its menu bar icon.

On first start, a window guides you through the two things a **Lookup** needs: Accessibility permission, turned on in System Settings › Privacy & Security › Accessibility, and a key for an AI provider. It notices by itself when each is done.

Preview, Claude, Antigravity, Helium, Notion, VS Code and other apps are read through Accessibility. If an app that is not a browser exposes nothing, Smart Lookup presses Command+C, reads the **Selection** and restores your clipboard; the popup then says "No context found". See [`compatibility.md`](compatibility.md) for what works in each app.

### The popup

The popup opens on **Meaning**. Two more tabs help when that is not enough: **Picture it** describes a scene in English (an **Illustration**), and **Tiếng Việt** gives the **Translation** of the **Expression** alone. Each is asked for when you first open it and then kept with the **Lookup**. The speaker button reads the Expression with a voice built into macOS; nothing plays by itself.

| Keys, while the popup is open | What they do |
|---|---|
| Control+1, 2, 3 | Switch tabs |
| Command+S | Save |
| Escape | Close |

If macOS uses Control+1 to switch desktops, turn that off in System Settings › Keyboard › Keyboard Shortcuts › Mission Control, or click the tabs.

### Settings

Choose **Settings…** from the menu bar icon to change:

- **Shortcut**: any key with Control or Option, or a function key. If macOS or another app has reserved the shortcut, Settings says so and the old one keeps working. macOS does not report apps that merely listen for the same shortcut, so if both react, choose another.
- **Open at login**: off until you turn it on.
- **Level**: how easy the English of an **Explanation** and an **Illustration** has to be, from A2 to C1. It starts at B1. Stored answers of another level are not reused.
- **Apps that are never read**: common password managers are on the list from the start.

### AI provider

Explanations come from the provider chosen in **Settings…** and need your own key there. Paste the key, then press **Save**, which also tests it with the chosen model. Each provider keeps its own key, stored only in the macOS Keychain, and its own model, so switching back needs nothing again. Smart Lookup never switches provider by itself, also not after an error. Answers already in **Lookup History** are reused whichever provider gave them.

| Provider | Models | What happens to your text |
|---|---|---|
| [OpenAI](https://platform.openai.com/api-keys) (default) | GPT-6 Luna | Smart Lookup asks OpenAI not to store the answers. |
| [Gemini](https://aistudio.google.com/apikey) | Gemini 3.5 Flash-Lite, 3.6 Flash, 3.8 Flash | On the free tier, [Google may use it](https://ai.google.dev/gemini-api/terms) to improve its products. The app warns about this the first time. |
| [DeepSeek](https://platform.deepseek.com/api_keys) | DeepSeek Flash | It is stored in China and [may be used](https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html) to improve its models. |
| [OpenRouter](https://openrouter.ai/settings/keys) | Gemma 4 31B and Nemotron 3.5 Super, both free, or any model ID you type | It goes on to the company that runs the model. Those with free models may train on it, depending on your OpenRouter privacy settings. |

OpenRouter allows 20 requests a minute to free models and 50 a day, or 1,000 a day after buying 10 credits. If a free model "cannot be used", it was withdrawn or your privacy settings exclude it. Gemini 3.8 Flash always thinks a little first, so it starts later.


Each **Lookup** sends the **Selection** and its **Context** (at most about 1,000 characters), and only when you press the shortcut, Retry or, for an older lookup, Save. Opening **Picture it** or **Tiếng Việt** for the first time sends the Expression, its **Explanation** and the same Context. If **Vocabulary Entries** share a word with the selection, up to 10 of them are sent too (**Expression**, part of speech and **Explanation**, never their sentences), so that the provider can tell whether this **Sense** is already saved. Save sends the same request again only if those entries have changed since the lookup. The app name, the document and the rest of the page are never sent.

### Lookup History

Every completed **Lookup** is kept in `~/Library/Application Support/Smart Lookup/smart-lookup.sqlite`, with its sentence, **Context**, source app and date. The file is not encrypted and never leaves your Mac. Looking up the same **Selection** in the same sentence again shows the stored **Explanation**, and any tabs you opened, at once, with no request, so it also works offline. For a sentence of fewer than five words, such as a heading or table cell, the text around it must be the same too, and so must the level.

Choose **History** from the menu bar icon to see what you looked up, grouped by **Expression**. Open a group to see each sentence. You can save a lookup you forgot, delete one lookup or a whole group, or clear everything. After a lookup is deleted, looking it up again asks the provider again, which is the way to replace a wrong answer. Lookups older than 90 days are deleted automatically. None of this changes your vocabulary.

### Vocabulary

Press **Command+S** or **Save** in the popup to keep an **Expression** as a **Vocabulary Entry**, with a copy of its sentence. Nothing is kept in the vocabulary unless you save it. Choose **Vocabulary** from the menu bar icon to search and sort your entries. They are stored in the same file as **Lookup History** but do not depend on it.

When a lookup has a **Sense** you already saved, the popup shows "Saved" with the number of sentences. Saving then adds the new sentence to that entry as an **Encounter** instead of creating another one. From the third lookup of an unsaved **Expression**, the popup asks whether it is worth keeping. If the app chose the wrong entry, press **Different meaning** right after saving to give the sentence its own entry.

### Signing

macOS ties the Accessibility grant to the app's signature. `make app` signs with the first of these it finds:

1. The identity named by `SIGN_IDENTITY`, for example `SIGN_IDENTITY="Apple Development: …" make app`.
2. A certificate called **Smart Lookup Dev** in your keychain.
3. An ad-hoc signature. It works, but you must grant Accessibility again whenever the code changes.

To create the certificate, open Keychain Access, select the **login** keychain and choose Keychain Access › Certificate Assistant › Create a Certificate…. Name it `Smart Lookup Dev`, with identity type **Self Signed Root** and certificate type **Code Signing**. It is valid only on your Mac and is not suitable for distributing the app.

## Layout

| Path | Module |
|---|---|
| `Sources/LookupCore` | **Lookup core**: size limit, sentence and **Context** finding, the progress of a **Lookup** and its tabs, reuse of earlier ones, grouping and deleting **Lookup History**, saving, matching and finding **Vocabulary Entries**, and the learner's preferences. No UI, app or provider dependencies. |
| `Sources/SelectionCapture` | **Selection capture**: reads the selection and its passage through Accessibility, or only the selection by copying it when an app exposes nothing. Refuses excluded apps, password fields and secure input before reading anything. |
| `Sources/AIClient` | **AI client**: asks the chosen provider for the **Explanation** and the saved **Sense** it matches, and for the **Illustration** and **Translation** of an open tab, and reads the streamed answers. The prompts are in `Prompt.swift`, the providers, their models and request parameters in `Provider.swift`, and their errors in `ChatClient.swift`. Also keeps the chosen provider and model, and the keys in the Keychain. |
| `Sources/Store` | **Store**: keeps **Lookup History** and **Vocabulary Entries** in SQLite. Schema changes are steps added in `SQLiteStore.swift`. |
| `Sources/SmartLookup` | **App shell**: menu bar item, global shortcut, popup, speech, Vocabulary and History window, first steps and Settings. |
| `Sources/CompareModels` | Developer tool that explains the same sentences with several models. Not part of the app. |
| `Tests/LookupCoreTests` | Tests that drive the Lookup core's public interface with capture and the network faked and a real temporary database, plus the AI client's key test, the requests and errors of each provider, the choice of provider and model, the Store's schema changes and restoring the clipboard. No key is needed. |

## Manual capture check

Real-app capture cannot be tested with fakes. After changing capture, go through [`compatibility.md`](compatibility.md). After changing capture or the popup, also check these in Preview on a PDF with selectable text:

- A word in plain text, in a list, in a table, and at the start and end of a wrapped line: the sentence is right and no words are glued together.
- A word that occurs twice on the page: the sentence is the one you selected.
- The popup appears beside the selection, stays on screen near the screen edges, and focus stays in Preview.
- Escape, a click outside, or switching apps closes the popup. Escape works normally in other apps while it is closed.
- Nine or more words: "Select a word or short phrase".
- A password field in any app: "Password fields are never read".
- With Accessibility off: the popup says what to enable.

## Manual vocabulary check

- **Command+S** and **Save** both keep the **Expression**, and the popup then shows "Saved". Looking it up again in the same sentence shows "Saved" at once.
- Save "put up with", then look it up in another sentence: the popup shows "Saved · 1 sentence". Saving adds the sentence, and **Different meaning** moves it to its own entry.
- Save "bank" of a river, then look up "bank" where money is kept: it is not shown as saved.
- While the popup is closed, Command+S works normally in other apps.
- The History window shows a new lookup while it is open, at the top. Saving there behaves as in the popup.
- Delete a lookup in History, then look it up again: "Explaining…" appears, because the answer is asked for again.
- **Clear History…** asks first, and the Vocabulary section is unchanged afterwards.
- The Vocabulary window shows each new entry while it is open, with no row hidden at the top in either order, and entries are still there after restarting the app.

## Manual settings check

- Change the shortcut: the new one works at once and after a restart, and the old one no longer does. Control+Left is refused, and the old shortcut keeps working.
- Press **Change…**, then the current shortcut: recording ends and no popup opens.
- Add an app to **Apps that are never read**: the popup there says that it is never read. Remove it: lookups work again.
- Change the level: an **Expression** looked up before is explained again. Changing back shows the earlier answer at once.
- Turn **Open at login** on, log out and in: the app is running.
- The first steps appear only until both are done. To see them again: `defaults delete local.smartlookup.app isSetUp`, then remove the key or turn off Accessibility and restart the app.

## Comparing models

`make compare-models` explains the 26 made-up sentences in `Sources/CompareModels/Cases.swift` with GPT-6 Luna, Gemini 3.5 Flash-Lite and DeepSeek Flash, leaving out any without a key in Settings. It first shows the sentences and the expected cost, and sends nothing until you type `yes`. macOS then asks whether it may read your keys.

It prints failures, how often the right **Expression** and saved **Sense** were found, the time to the first text, the total time and the cost. In `.scratch/compare-models/` it writes all answers and `rate.html`, a page to rate the **Explanations** on without seeing which model wrote them.

- `make compare-models ARGS="--dry-run"` only shows what would be sent.
- `make compare-models ARGS="--limit 5 --models gpt-6-luna,gemini-3.8-flash"` is a quick check with other models. A model that is not listed is asked through OpenRouter.

Prices are in `Sources/CompareModels/Prices.swift` and have to be updated by hand.

## Manual provider check

The automated tests use each provider's documented format, not its real service. After changing `Sources/AIClient`, check with a real key for each:

- **Test** says that the key works, for every listed model, and that a wrong key is not accepted.
- A lookup, **Picture it** and **Tiếng Việt** give complete answers.
- Choosing Gemini for the first time shows the warning. **Cancel** keeps the earlier provider.
- Switch to another provider and back: the key and model are still there.

## Manual explanation check

Explanation quality, speed and the Keychain need a real key:

- Without a key, the popup points to Settings. Saving a key tests it at once, and then only its last four characters are shown. **Remove** deletes it.
- "put" in "She put up with the noise" explains "put up with".
- "bank" in a heading that says only "Break the bank" explains the idiom.
- "haven't" in "We haven't met for a long time" explains "haven't", not "haven't met".
- The Explanation covers only the **Sense** used, in easy words, and does not open with "In this context".
- The popup appears at once, and the Explanation normally starts within about 1.5 seconds.
- With Wi-Fi off, the popup shows one short line and **Retry**. Retry works after turning Wi-Fi on.
- The same word in the same sentence shows its Explanation at once the second time, also with Wi-Fi off and after restarting the app.
- A second lookup started while the first is loading shows only the second. A popup closed while loading does not come back.

- **Picture it** describes a new scene with the same **Sense**, and **Tiếng Việt** translates only the Expression. Opening a tab again, or in a later lookup of the same sentence, is instant.
- Control+1, 2 and 3 switch tabs while the popup is open and do what they normally do while it is closed. Every popup opens on Meaning.
- The speaker button reads the Expression aloud.

If the popup says the answer could not be read, the technical reason is in the system log. The key and the text are never logged:

```sh
/usr/bin/log show --last 1h --predicate 'subsystem == "local.smartlookup.app"'
```
