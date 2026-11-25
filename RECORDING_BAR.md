# Floating recording bar — reference and native implementation

## Verified reference behavior

The installed Wispr Flow application identifies its main interface as an Electron renderer. Its shipped `flow-bar-listening.png` artwork is 205 × 60 physical pixels and shows a dark outlined capsule, a light waveform, a gray circular cancel control and a coral stop control. This artwork was used for visual observation only; it is not bundled in FlowDesk. The vendor's public documentation describes a resting, recording and processing bar, click-to-start hands-free dictation, stop/cancel controls, bottom/left/right docking and cursor-display tracking.

Sources:
- https://docs.wisprflow.ai/articles/1790396454-move-and-dock-the-flow-bar-on-desktop
- https://docs.wisprflow.ai/articles/6391241694-use-flow-hands-free
- https://docs.wisprflow.ai/articles/2012729330-why-your-dictation-was-cancelled-tap-vs-hold-and-interrupted-starts

The actual implementation, waveform signal processing, private dependencies, and animation timings inside Wispr Flow are not established by the artwork or documentation. FlowDesk uses independent Swift code and native Apple frameworks.

## Architecture

```mermaid
flowchart TD
    A[AVAudioEngine input tap] --> B[Apple Speech]
    A --> C[RMS level meter]
    C --> D[Waveform envelope]
    D --> E[AppKit bar view]
    F[Dictation state machine] --> E
    E --> G[Nonactivating panel]
    E --> F
```

| Module | Responsibility |
|---|---|
| `AudioLevelMeter.swift` | Accelerate RMS calculation, dB normalization, nonblocking scalar handoff; no retained audio samples |
| `WaveformEnvelope` | 11 tapered bars with attack and release smoothing |
| `RecordingBar.swift` | AppKit NSPanel, drawn capsule, native SF Symbol stop/cancel controls, 30 Hz waveform and processing rendering |
| `Dictation.swift` | Starts/stops audio, captures target, controls bar transitions, uses existing transcription and recovery pipeline |
| `FlowViews.swift` | Settings switch and explicitly labeled microphone-free preview control |

The microphone tap computes only a scalar amplitude for the bar; the recording stream continues to the existing Apple Speech recognizer. The visual meter does not store or transmit audio separately. Its nonblocking producer drops a level update if the UI is reading it rather than blocking the audio callback.

## States

| State | Appearance | Interaction |
|---|---|---|
| Resting | 50 × 15 pt dark pill with five quiet dots | Click to start hands-free; drag to dock at bottom, left or right |
| Held dictation | 75 × 31 pt pure-black pill with live 11-bar waveform | Release shortcut or click bar to finish |
| Hands-free | 108 × 31 pt capsule with waveform, gray X and coral stop | Stop transcribes; X cancels |
| Processing | 76 × 29 pt capsule with animated dots | Wait for transcription and insertion |
| Insertion test | Short text capsule | Existing synthetic insertion test |
| Visual preview | Hands-free bar with synthetic animation for eight seconds | No audio capture or recognition; either control closes the preview |

The panel cannot become main or key, so clicking it does not intentionally switch away from the frontmost text editor. It tracks the cursor's monitor and uses the monitor's visible frame to avoid the Dock. The selected edge is stored in local preferences. The Settings switch hides or shows the FlowDesk bar. The existing recovery panel offers manual copying if system-wide insertion fails.

## Test

- Run `swiftc native/AudioLevelMeter.swift tests/audio-level.swift -o /tmp/flowdesk-audio-level-check && /tmp/flowdesk-audio-level-check` for scaling, envelope, silence and reset checks.
- In the app, use Settings → Floating bar → Preview to see the bar without requesting microphone access.
- Grant the required macOS permissions before testing live dictation in another app. Quit competing dictation tools if their bars or global shortcuts conflict.
