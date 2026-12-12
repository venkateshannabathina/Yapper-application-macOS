# Hands-free and Live dictate

Yapper has three ways to dictate: hold Fn, Hands-free, and Live dictate ("Live" below). Each recording keeps the mode it started in (`DictationMode` in `native/LiveMode.swift`), and only that mode decides whether text is sent and whether an answer is read aloud.

| | Hold to talk | Hands-free | Live dictate |
|---|---|---|---|
| When to use it | A quick line | A long prompt at the desk | Away from the screen |
| Needs | — | — | Earphones as the sound output (Bluetooth, the headphone jack, or USB) |
| Start | Hold Fn | Double-tap Fn, press the hands-free shortcut once, or click the pill | Double-tap the earbuds, or press the wired earphone button (once Live is on) |
| Stop | Release | Press Fn or the shortcut again, or click the pill's ✓ | 2 s of quiet on the earbuds' mic; otherwise tap or press again |
| Cancel | Esc | Esc, or the bar's ✕ | Esc, or the bar's ✕ |
| Delivery | Paste | Paste, no Return | Paste, then Return (Settings → Modes → Send automatically / Send with) |
| "ChatGPT, …" | The open chat window | The open chat window | Sent, and the answer is summarized (Codex for ChatGPT) |
| Answer read aloud | No | No | Yes, in the earphones (Settings → Agents → Read summary aloud: Live only) |
| Chimes | No | No | When listening starts and stops (Settings → Voice → Start and stop sounds) |
| Stops itself | — | Optional, after 10 or 30 s of quiet once you've spoken (Settings → Modes) | As above |

Live reads answers aloud. Through speakers the microphone would hear them, so it needs earphones.

## Fn: hold or double-tap

- **Hold Fn** to talk; it listens only while you hold it. It starts at once, with no added delay.
- **Double-tap Fn** (two presses within 0.4 s, the first shorter than 0.3 s) to start Hands-free. The first tap's split-second recording is dropped. Press Fn once more to stop.
- **Double-press Control-Option** (both keys together, twice within 0.5 s, nothing else pressed) to turn Live dictate on or off (`ModifierDoubleTap` in `native/Shortcuts.swift`). Live still needs earphones.
- A press with another key in it (Fn-Delete, Fn-arrow, an F-key) is a keyboard shortcut: its recording is dropped, unless Fn was held 1.5 s or more.
- Fn is read two ways at once: macOS's key events and the keyboard hardware itself (`FnKeyReader` in `native/FnKey.swift`, under Input Monitoring). The hardware still reports Fn while an app holds Secure Input or another app's event tap swallows it; `FnSources` merges the two into one press.
- This works for whatever the hold shortcut is (`HoldTaps` in `native/LiveMode.swift`).
- While Fn is a shortcut, Yapper sets System Settings → Keyboard → "Press 🌐 key to" to **Do Nothing** (out of the box it opens the emoji picker on every tap), and puts the old choice back if Fn stops being a shortcut (`GlobeKey` in `native/FnKey.swift`). A Dictation shortcut of "Press 🌐 twice" still reacts; turn that one off yourself.

## Turning Live dictate on and off

Live is off at every launch. It has two steps on purpose, so an accidental earbud tap or the keyboard's Play key can't start it:

1. **Turn Live on:**
   - Hover the pill and click the ring's red button (its tooltip says "Live dictate").
   - Or press the hands-free shortcut twice within 0.4 s.
   - Or use Live dictate in the menu bar or Settings → Modes.
   - You hear a chime. The pill turns red and blinks twice, then opens with "Live dictate on". The menu bar icon becomes headphones.
2. **Talk:** double-tap the earbuds (or press the wired earphone button) as often as you like.

**While Live is on the pill stays red:** resting, hovered and recording. A notice's bubble is still black, and the pill turns red again when the bubble folds.

Live turns off when you click the red button again, press the shortcut twice again, switch it off in the menu or Settings, or take the earphones out.

- **Without earphones as the sound output, Live stays off.**
  - With no earphones, the pill says "Live dictate · Earphones required".
  - With earphones connected but not selected, it says "Earphones required · headsu" with a **Switch** button.
- **While Live is off,** earbud Play/Pause and the wired earphone button control music as usual: Yapper doesn't claim them.

## Rules that keep the modes apart

1. **One recording at a time.** Any other trigger is ignored until it finishes. Only the trigger that started a recording stops it; Esc and the bar's ✕ cancel any of them.
2. **The mode is fixed when a recording starts.** Hands-free never sends, never reads aloud and never detours through Codex, even with earphones in. Hands-free with earbuds connected records from their mic, but it's still Hands-free.
3. **A double press of the shortcut means Live, never Hands-free.**
   - The first press starts Hands-free right away, with no added delay. If a second press comes within 0.4 s, that recording is dropped (nothing is pasted) and Live turns on or off.
   - A double press only counts when it starts while nothing is recording, or during a Live recording. The press that stops Hands-free can't begin one.
4. **Turning Live off during a Live recording drops it,** so getting out never sends half a sentence.
5. **When the earphones are taken out,** a Live recording keeps what was said so far and Live turns off. Live is checked once a second and needs two misses in a row, so a brief Bluetooth route change doesn't end it.
6. **Any new recording stops an answer being read aloud,** and so does turning Live off.
7. **An answer arriving while the sound output isn't earphones** isn't read aloud, unless Read summary aloud is set to Always.
8. **While setup or the shortcut editor is open,** Live's buttons are released, as all shortcuts already are.

## Island notices

The recording pill is the island. When something happens, the resting pill springs open into a bubble, the way the iOS 17 Dynamic Island goes from compact to expanded. The bubble holds for about 3 seconds (5 with a button), then folds back into the pill.

- **Copied from the Figma file.** The bubble copies the compact banners of the *iOS 17 Dynamic Island Components* Figma file element for element: positions, sizes, colours and SF type sizes.
- **Scale.** Figma's island is 38 pt tall and Yapper's active pill is 30, so every Figma measurement is multiplied by 30/38. The bubble is the 367 × 86 banner at that scale (289.7 × 67.9 pt, fully round). The pill grows 30 → 67.9, exactly as the island grows 38 → 86.
- **Docks.** The bubble opens wherever the pill is docked. At the bottom or top it widens along the edge. On the left or right it swells outward from the edge. It is always one upright row.
- **Code.** `native/IslandNotice.swift` draws it and holds `NoticeQueue`. `native/Island.swift` writes the words. `RecordingBar.notify` opens the pill. The device events and `EarphoneBattery` are in `native/AudioOutputs.swift`.

| Event | Figma banner it copies | What it shows |
|---|---|---|
| Earphones connect | Connected · Ladislav's Air Pods | Glyph, "Connected" / name, battery ring with % (AirPods and others that report it) or the check circle |
| Earphones disconnect | same | Dimmed glyph, "Disconnected" / name |
| Earphones connect and take the sound, or the sound moves | Moved to iPhone | Glyph, "Moved to headsu", ↩ switches back while the old output is there |
| Live dictate on | CONNECTED · Keep pointing at Satelite, without its radar (text starts where "Screen Recording" starts it) | Red "LIVE DICTATE ON" / "Double-tap headsu to talk", and Figma's X button (from "Timer"), which turns Live dictate off |
| Live dictate off | same | Grey "LIVE DICTATE OFF" / "Earphones control music again" |
| Live dictate off, earphones gone | same, in grey | "LIVE DICTATE OFF" / "headsu disconnected" |
| Live dictate, earphones elsewhere | SilentMode · On · Unmute | Glyph, "Earphones required" / headsu, **Switch**: moves the sound to them, then turns Live on |
| Live dictate, no earphones | same, no button | "Live dictate" / "Earphones required" |

### How notices share the pill with dictation

- **Dictation always wins.** A notice opens only while the pill rests.
  - When a recording, processing or a bar message starts, an open notice goes at once, and the pill becomes the recording pill as usual.
  - A notice that arrives meanwhile waits and opens 0.4 s after the pill rests.
  - Only one notice waits, the most important one. A waiting notice is dropped after 30 s.
- **Live's notices outrank device notices.** A device notice never covers "Live off", and a new Live notice replaces whatever is open.
- **Clicks and hovering.**
  - Hovering keeps the bubble open.
  - A click on the bubble folds it; it never starts a dictation.
  - A click on its button runs the button, then folds.
  - While a notice is open, the pill can't be dragged to another edge.
- **With the recording bar turned off** (Settings → Modes), the pill appears for the notice and goes with it.
- **macOS often adds a device and moves the sound a moment apart.** Changes settle for a second, and a follow-up within 4 seconds merges into one notice.
- **Device notices can be turned off.** Settings → Voice → Device notices turns off the earphone and sound notices. Live's notices always show.
- **USB outputs count as earphones only by name** (headset, headphone, EarPods, …), so a Studio Display's speakers or USB speakers can't turn Live on.
- **VoiceOver reads each notice aloud.** The button is its own control.
- **Development builds have a preview.** The menu's *Preview island notices* plays them all, and so does launching with `YAPPER_PREVIEW_ISLAND=1`.

## History

New entries store `"mode"` (`dictate`, `handsFree`, `live`) and `"live"`. Entries from before this change stored `"handsFree"`, which is read as `live`. It only matters for reading a late answer aloud.

## Not built yet

- A grace period after Live sends, in which another double-tap takes the message back.
- With Auto microphone and Bluetooth earbuds, the first press of a double press briefly opens the earbuds' mic (call mode). The "Live on" chime can be clipped while the earbuds switch back.
