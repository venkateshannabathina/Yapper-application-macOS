# System-wide dictation architecture

## Reference findings (Wispr Flow, macOS)

On 23 November 2026, the installed Wispr Flow desktop app was accessible through its window and native Dictation menu. The menu exposes Copy last transcript, Microphone and Languages. The app was showing a calendar onboarding dialog, so its live speech-to-insertion path was not exercised. The vendor's public documentation confirms that a global shortcut starts dictation without switching apps, release ends it, and the transcript is delivered to the field focused at release. It also documents Accessibility permission, optional hands-free recording, and a clipboard recovery action when insertion fails. These observations describe its public behavior; they do not establish its private implementation.

Sources:
- https://docs.wisprflow.ai/articles/6409258247-flow-bubble-requirements
- https://docs.wisprflow.ai/articles/1621472516-flow-fails-to-detect-text-fields-or-inserts-incorrectly-on-non-qwerty-keyboard-layouts
- https://docs.wisprflow.ai/articles/6391241694-use-flow-hands-free
- https://docs.wisprflow.ai/articles/1036674442-Supported-devices-and-system-requirements

## FlowDesk implementation

```mermaid
flowchart TD
    A[Global shortcut] --> B[Native audio session]
    B --> C[Release: capture focused field]
    C --> D[Apple Speech final result]
    D --> E[Native formatting and history]
    E --> F{Same field and selection?}
    F -->|No| G[Copy text recovery]
    F -->|Yes| H{Delivery method}
    H --> I[Accessibility selected text]
    H --> J[Clipboard and Command-V]
    I -->|Rejected| J
    J --> K[Restore previous clipboard]
```

| Module | Responsibility |
|---|---|
| `Dictation.swift` | Global Carbon shortcut, optional Fn modifier observer, speech state machine, non-activating status panel, insertion recovery |
| `TextDelivery.swift` | Capture focused app PID and AX element at release; reject secure fields, check selection and focus; deliver through AX or standard paste |
| `TranscriptProcessor.swift` | Apply locally stored vocabulary, snippets and punctuation style |
| `ProfileStore.swift` | Version-compatible JSON storage, atomic writes and revision verification |
| `FlowModel.swift` / `Host.swift` | Coordinate native speech, store updates and the focused Scratchpad selection |
| `FlowViews.swift` | Native SwiftUI history, Scratchpad and Settings; AppKit NSTextView for note editing |

The insertion engine never presses Return, so it does not send messages. It does not inspect the target field's text. The clipboard fallback snapshots available clipboard representations, posts the paste shortcut only to the captured process after focus checks, then restores the clipboard unless the user or another app has changed it. It cannot guarantee that an application handled a posted keyboard event; the manual test below is necessary. When the field is unsupported or changed before posting, a floating Copy text recovery control appears.

The actual speech recognizer is Apple Speech, with on-device recognition preferred when supported. This is independent code, not the Wispr backend.

## Acceptance tests on the Mac

1. Open FlowDesk. Grant Accessibility in System Settings. Grant microphone and speech permission when starting dictation.
2. Open FlowDesk Settings. Click Test insertion, and within five seconds focus an empty draft field in TextEdit or ChatGPT. Confirm the sample appears without a message being sent and the app remains focused.
3. Select some sample text and run the test again. Confirm it replaces the selection and does not overwrite the whole document.
4. Copy a sample string before testing with a browser text area; confirm the original clipboard is restored after delivery.
5. Hold Control + Option + D, speak and release. Confirm the final formatted words appear at the cursor. Repeat with the dashboard window closed.
6. Test the optional Fn setting only after quitting any competing dictation app. Check that releasing Fn finalizes the recording.
7. Move focus during processing and confirm there is no unintended insertion. Use the floating Copy text recovery button if insertion was refused.

The build and pure formatting checks verify the implementation compiles and follows formatting rules. Live microphone, actual target app paste behavior, and macOS permissions are separate interactive acceptance checks.
