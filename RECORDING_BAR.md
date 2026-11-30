# Floating recording bar — reference and native implementation

## Verified reference behavior

The 29 November 2026 reference recordings contain 1,848 encoded frames, including a 205 × 60 physical-pixel dictation capsule with a dark cancel button and white checkmark, hover tooltips, an animated ring/badge, three docking targets, and a processing spinner. The local Wispr Flow 1.6.1583 status renderer was inspected with REA to confirm the motion parameters. The recordings are silent. The renderer establishes the visual meter's level-response formula.

Sources:
- https://docs.wisprflow.ai/articles/1790396454-move-and-dock-the-flow-bar-on-desktop
- https://docs.wisprflow.ai/articles/6391241694-use-flow-hands-free
- https://docs.wisprflow.ai/articles/2012729330-why-your-dictation-was-cancelled-tap-vs-hold-and-interrupted-starts

Yapper draws its own controls in AppKit using the measured geometry and timing. The tooltip uses the openly licensed Figtree font, distributed with its SIL Open Font License. Its secondary ring starts hands-free dictation without opening the home window.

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
| `FlowBarEnvelope` | Ten tapered marks, 0.85/0.15 exponential level smoothing, staggered 1-second wave |
| `BarMotion.swift` | Reference timing, cubic Bézier interpolation, growth geometry, ring and badge keyframes |
| `RecordingBar.swift` | Nonactivating panel, 60 Hz state transitions, hover, audio input and docking |
| `BarSurface.swift` | Native capsule, microphone, check/cancel, tooltip, ring, spinner and docking overlay drawing |
| `Dictation.swift` | Starts/stops audio, captures target, controls bar transitions, uses existing transcription and recovery pipeline |
| `FlowViews.swift` | Settings switch and explicitly labeled microphone-free preview control |

The microphone tap computes only a scalar amplitude for the bar; the recording stream continues to the existing Apple Speech recognizer. The visual meter does not store or transmit audio separately. Its nonblocking producer drops a level update if the UI is reading it rather than blocking the audio callback.

## States

| State | Appearance | Interaction |
|---|---|---|
| Resting | 40 × 8 pt translucent handle including its rim | Hover to expand; click to dictate; drag to dock |
| Hover | 50 × 30 pt microphone and 30 × 30 pt ring; 100 ms growth | Dictate tooltip and animated ring; click ring to open Yapper |
| Held dictation | 60 × 30 pt pure-black pill with live ten-bar waveform | Release shortcut or click bar to finish |
| Hands-free | 102.5 × 30 pt capsule with waveform, dark X and white checkmark | Checkmark finishes and pastes; X cancels |
| Processing | Frozen dimmed waveform, then 84 × 30 pt capsule and radial spinner | Wait for transcription and insertion |
| Insertion test | Short text capsule | Existing synthetic insertion test |
| Visual preview | Hands-free bar with synthetic animation for eight seconds | No audio capture or recognition; finish previews the spinner |

Docking uses a 120 ms dim-in, 200 ms dim-out, four pale targets with 150 ms highlight transitions and an 8% scale increase, then a 300 ms return to the closest docking anchor. Yapper adds a top-center dock immediately below the display's notch or menu bar. Side docks rotate the layout, while the top dock expands downward with its tooltips below the controls. Icons and text stay upright.

The panel cannot become main or key, so clicking it does not intentionally switch away from the frontmost text editor. It tracks the cursor's monitor and uses the monitor's visible frame to avoid the Dock. The selected edge is stored in local preferences. The Settings switch hides or shows the FlowDesk bar. The existing recovery panel offers manual copying if system-wide insertion fails.

## Test

- Run `swiftc native/AudioLevelMeter.swift tests/audio-level.swift -o /tmp/flowdesk-audio-level-check && /tmp/flowdesk-audio-level-check` for scaling, envelope, silence and reset checks.
- Run `swiftc native/AudioLevelMeter.swift native/BarMotion.swift native/BarSurface.swift native/RecordingBar.swift tests/recording-bar.swift -o /tmp/yapper-bar-check && /tmp/yapper-bar-check` for geometry, motion and interaction assertions. Give the check a directory argument to render Retina samples and add `--window-smoke` to exercise the actual nonactivating windows.
- In the app, use Settings → Floating bar → Preview to see the bar without requesting microphone access.
- Grant the required macOS permissions before testing live dictation in another app. Quit competing dictation tools if their bars or global shortcuts conflict.
