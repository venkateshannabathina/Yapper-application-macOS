# System-wide dictation architecture

## Reference findings (Wispr Flow, macOS)

On 23 November 2026, the installed Wispr Flow desktop app was accessible through its window and native Dictation menu. The menu exposes Copy last transcript, Microphone and Languages. The app was showing a calendar onboarding dialog, so its live speech-to-insertion path was not exercised. The vendor's public documentation confirms that a global shortcut starts dictation without switching apps, release ends it, and the transcript is delivered to the field focused at release. It also documents Accessibility permission, optional hands-free recording, and a clipboard recovery action when insertion fails. These observations describe its public behavior; they do not establish its private implementation.

Sources:
- https://docs.wisprflow.ai/articles/6409258247-flow-bubble-requirements
- https://docs.wisprflow.ai/articles/1621472516-flow-fails-to-detect-text-fields-or-inserts-incorrectly-on-non-qwerty-keyboard-layouts
- https://docs.wisprflow.ai/articles/6391241694-use-flow-hands-free
- https://docs.wisprflow.ai/articles/1036674442-Supported-devices-and-system-requirements

### Key access (30 November 2026)

REA inspected the installed Wispr Flow 1.6.1655 ASAR. The shortcut renderer sends a recording-mode request and consumes a keyboard shortcut event carrying a pressed-key set and a release indicator. While the user holds a combination the renderer displays its keycaps; a release validates and saves the combination. The editor distinguishes left and right modifiers and offers Control + Space as a push-to-talk suggestion. The full hub analysis reached its deadline, and a focused preload/status analysis completed. The matching renderer locations were inspected directly. REA evidence IDs: `ev_da17c5b2f360868dc4e96df870abe8e0f6d441a0cfbc89f2cec5def56b46f9a4` (partial hub) and `ev_8621cc07b891ca043121cc68189009d7056d2aaf3de5b858ce5628247e41a975` (focused).

Yapper's Settings → Key access editor uses the same interaction pattern. It lists connected keyboard devices through read-only HID inventory, tests keys while the editor is focused, previews the pressed keycaps, and confirms on release. Fn and dedicated left/right modifiers, modifier combinations, function keys, and standard Carbon chords are supported. Existing saved shortcuts remain compatible. Right Option/Alt, Right Control and Control + Space are available as quick choices. A keyboard's hardware-only Fn key may send no macOS event.

The global router registers explicit ordinary chords with Carbon. Standalone modifier bindings use a flags-only monitor subject to macOS keyboard permissions. The global handler receives modifier changes only, with no text capture or key history. Conflicting registrations at startup leave other bindings active; conflicting edits are rejected before saving.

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
| `Dictation.swift` / `Shortcuts.swift` | Registered Carbon chords and configured standalone modifiers, speech state machine, non-activating status panel, insertion recovery |
| `TextDelivery.swift` | Capture at activation and release; app and system accessibility focus, numeric window identity fallback; framework-independent field classification; one standard paste; bounded clipboard lease |
| `TranscriptProcessor.swift` | Apply locally stored vocabulary, snippets and punctuation style |
| `ProfileStore.swift` | Version-compatible JSON storage, atomic writes and revision verification |
| `FlowModel.swift` / `Host.swift` | Coordinate native speech, store updates and the focused Scratchpad selection |
| `FlowViews.swift` | Native SwiftUI history, Scratchpad and Settings; AppKit NSTextView for note editing |

The insertion engine captures the original foreground process and a stable window anchor without reading the target field's text. It queries both application-level and system-wide accessibility focus, and uses the numeric window ID if AX window objects are unavailable or unstable. It requests Electron's documented AXManualAccessibility attribute where applicable using existing permissions, but opaque-editor compatibility does not depend on Electron. A stable field identifier or matching role and geometry can reconcile recreated accessibility proxies. Explicitly secure, disabled, read-only and known non-text controls are rejected. The destination is the field focused at release (the activation target stands in if the accessibility query fails while its app is still in front); if the app, window or field changes before the paste, automatic insertion is refused. Secure Input alone does not block insertion: it hides keystrokes from other apps but a paste still lands, so only a focused secure field is refused. All eligible targets receive one ordinary Command-V paste through the captured process. The clipboard holds the text as a promise (an NSPasteboardItem data provider, marked transient for clipboard managers): the target app's request for it confirms delivery, after which the original clipboard is restored. If no app takes the paste within 2.5 seconds, the text is left on the clipboard as ordinary data and recovery is offered. No automatic second paste occurs. Control–Command–V explicitly recovers the last transcript into the currently selected field; the menu also offers Copy last transcript and Test insertion.

The wired headset button is part of Live (`HANDS_FREE_AND_LIVE.md`): a press starts a recording and the next press stops it. It claims the Audio Headset and USB EarPods HID controllers only while Live is on and Yapper has event-posting permission. It maps Consumer Play/Pause (usage 205) and Voice Command (usage 207) to middle-button dictation and relays the separate volume-up and volume-down reports to macOS. This prevents the supported remote's ordinary media and voice-command actions from reaching the system while it is claimed. Each press drives the existing recording engine. Live transcripts request Return after paste (Settings → Modes → Send automatically), with a second focus check and a bounded wait for the caret to move when exposed. Editors without a caret use a short delay and the same destination check. Fn, hands-free dictation, recovery and insertion testing continue to paste without Return. The built-in headset controller can exist even without an attached earphone, and its advertised inputs do not establish that a specific headset reports a sustained hold. Bluetooth and other USB headset models are unverified.

Bluetooth earbuds input is active only while Live is on, with a connected Bluetooth audio output and the setting enabled, preferring the default output. It consumes the system Play/Pause auxiliary key and registers play, pause, and toggle commands with macOS's Now Playing APIs for AVRCP accessories. The command session plays an inaudible loop only while this mode is active. A second gesture stops recording and uses the existing headset paste-and-Return delivery path. Disabling the setting or disconnecting releases the command session and cancels an unfinished Bluetooth recording. macOS may combine earbud and keyboard media keys, so keyboard Play/Pause can also trigger dictation while this mode is enabled. Volume and other media key events are passed through. Actual gesture support varies by earbud model.

Bluetooth gesture recording deliberately picks a non-Bluetooth microphone: the user's selected local microphone, a non-Bluetooth default input, or the built-in microphone if the normal input is Bluetooth. An explicit audio-only AVCaptureSession opens that device directly because initializing the default AVAudioEngine graph can activate the headset's microphone before selecting the local input. Opening a classic Bluetooth headset's microphone can switch it from A2DP to HFP and route a subsequent gesture to Siri through the HFP voice-recognition command. This input choice is local to Yapper's recording session and does not change the system's microphone setting. Ordinary Fn and wired headset dictation retain the configured microphone. An explicit Bluetooth stop gesture submits the available nonempty transcript after the paste settles, even if an audio chunk failed. The session still reports incomplete recognition. The Return step requires the original application/window/field and an intact clipboard transaction or confirmed paste; it also allows a chat editor to resize vertically and accepts a bounded 0.75-second delay when accessibility caret data is stale.

Electron's accessibility reference: https://www.electronjs.org/docs/latest/tutorial/accessibility

The actual speech recognizer is Apple Speech, with on-device recognition tried first when supported; a piece it fails on is retried on Apple's server (and on the Mac again if offline). This is independent code, not the Wispr backend.

## Acceptance tests on the Mac

1. Open Yapper. Grant Accessibility in System Settings. Grant microphone and speech permission when starting dictation.
2. Open Yapper Settings. Click Test insertion, and within five seconds focus an empty draft field in TextEdit or ChatGPT. Confirm the sample appears without a message being sent and the app remains focused.
3. Select some sample text and run the test again. Confirm it replaces the selection and does not overwrite the whole document.
4. Copy a sample string before testing with a browser text area; confirm the original clipboard is restored after delivery.
5. Hold Control + Option + D, speak and release. Confirm the final formatted words appear at the cursor. Repeat with the dashboard window closed.
6. Open Settings → Key access → Test keyboard. Press the proposed shortcut on the built-in and USB keyboard. Choose it in the relevant shortcut field, then click Done. Confirm that push-to-talk release finalizes recording and that the hands-free shortcut toggles recording outside Yapper.
7. Move focus during processing and confirm there is no unintended insertion. Use the floating Copy text recovery button if insertion was refused.
8. With wired earphones connected, focus an unsent draft in a test editor. Hold the middle button for several seconds, speak and release. Confirm the recording bar follows the hold, the text arrives and one Return is dispatched. Check both volume buttons and repeat Fn dictation to confirm normal behavior. If no events arrive, check Input Monitoring and use the HeadsetButton log category to see whether the device reports down and up separately.
9. Connect a Bluetooth headset, select its output, and enable Bluetooth earbuds in Settings. Double-tap or perform the headset's Play/Pause gesture, speak, and repeat the gesture. Check that the bar records in hands-free mode and the original draft receives the text and Return. Disable the setting and confirm the gesture is returned to media control.

The build and pure formatting checks verify the implementation compiles and follows formatting rules. Live microphone, actual target app paste behavior, and macOS permissions are separate interactive acceptance checks.
