# System-wide dictation architecture

## Reference findings (Wispr Flow, macOS)

On 23 November 2026, the installed Wispr Flow desktop app was accessible through its window and native Dictation menu. The menu exposes Copy last transcript, Microphone and Languages. The app was showing a calendar onboarding dialog, so its live speech-to-insertion path was not exercised. The vendor's public documentation confirms that a global shortcut starts dictation without switching apps, release ends it, and the transcript is delivered to the field focused at release. It also documents Accessibility permission, optional hands-free recording, and a clipboard recovery action when insertion fails. These observations describe its public behavior; they do not establish its private implementation.

Sources:
- https://docs.wisprflow.ai/articles/6409258247-flow-bubble-requirements
- https://docs.wisprflow.ai/articles/1621472516-flow-fails-to-detect-text-fields-or-inserts-incorrectly-on-non-qwerty-keyboard-layouts
- https://docs.wisprflow.ai/articles/6391241694-use-flow-hands-free
- https://docs.wisprflow.ai/articles/1036674442-Supported-devices-and-system-requirements

## Yapper 0.1.2 implementation

```mermaid
flowchart TD
    A[Activation: capture target] --> B[Native audio session]
    B --> C[Release: reconcile destination]
    C --> D[Apple Speech final result]
    D --> E[Native formatting and history]
    E --> F{Same app/window/field?}
    F -->|No| G[Copy or explicit recovery]
    F -->|Yes| H{Delivery method}
    H -->|Editable or opaque focused window| J[Clipboard lease and Command-V]
    J --> K[Observe caret / await receiver]
    K --> L[Restore clipboard if still owned]
```

| Module | Responsibility |
|---|---|
| `Dictation.swift` | Global Carbon shortcut, optional Fn modifier observer, speech state machine, non-activating status panel, insertion recovery |
| `TextDelivery.swift` | Capture at activation and release; app and system accessibility focus, numeric window identity fallback; framework-independent field classification; one standard paste; bounded clipboard lease |
| `TranscriptProcessor.swift` | Apply locally stored vocabulary, snippets and punctuation style |
| `ProfileStore.swift` | Version-compatible JSON storage, atomic writes and revision verification |
| `FlowModel.swift` / `Host.swift` | Coordinate native speech, store updates and the focused Scratchpad selection |
| `FlowViews.swift` | Native SwiftUI history, Scratchpad and Settings; AppKit NSTextView for note editing |

The insertion engine never presses Return or reads the target field's text. It captures the original foreground process and a stable window anchor, queries both application-level and system-wide accessibility focus, and uses the numeric window ID if AX window objects are unavailable or unstable. It requests Electron's documented AXManualAccessibility attribute where applicable using existing permissions, but opaque-editor compatibility does not depend on Electron. A stable field identifier or matching role and geometry can reconcile recreated accessibility proxies. Explicitly secure, disabled, read-only and known non-text controls are rejected. If the app or window changes, automatic insertion is refused. All eligible targets receive one ordinary Command-V paste through the captured process. The clipboard lease is preserved for up to seven seconds and restored only if still owned; a caret movement can confirm delivery early. No automatic second paste occurs after an ambiguous dispatch. Control–Command–V explicitly recovers the last transcript into the currently selected field; the menu also offers Copy last transcript and Test insertion.

Electron's accessibility reference: https://www.electronjs.org/docs/latest/tutorial/accessibility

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
