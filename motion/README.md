# Motion loops

Three 12-second loops that show how to dictate with Yapper. They're drawn from the app's own parts
on Yapper's sky with the drifting clouds.

| File | Shows |
|---|---|
| `out/yapper-hold-fn.mp4` | Hold **fn** and talk into a ChatGPT-style window. Let go and the text is pasted; press **return** to send. |
| `out/yapper-hands-free.mp4` | Double-tap **fn**, talk with hands free into a Claude-style window, click **✓** (or tap fn) to finish and paste. |
| `out/yapper-live-dictate.mp4` | Turn on Live dictate from the pill's red button: the pill blinks red and the island says "Live dictate on". Double-tap the earbuds, ask "ChatGPT, …", pause. The message is sent and the reply plays in the earphones. |

Each one is 1920 × 1200 (16:10; the layout is 960 × 600 points, rendered at 2x), 60 fps, H.264,
silent. Each loops without a seam, sky included: the clouds video
(`native/Assets/OnboardingClouds.mp4`) is also 12 s long. It's 1104 × 1000, so it's scaled up to
cover the frame and cropped to its middle.

## What's drawn from where

- **Pill.** Ported from `BarSurface.swift` and `BarMotion.swift`: the same states (resting, hover,
  hold, hands-free, processing), sizes, colours, growth curve, waveform envelope and spinner. It's
  drawn 1.75 times its real size so it reads in the clip.
- **Tooltips and island.** The tooltips ("Live dictate", "Finish and paste") and the "Live dictate
  on" island copy `BarSurface` and `IslandNotice.swift`. That includes the spring as the island
  opens and Live's two red blinks (`RecordingBar.blink`).
- **Keycaps, captions, colours and type.** These come from `OnboardingTheme.swift`: Figtree for UI
  text and a serif for spoken words. Source Serif 4 stands in for Apple's New York; it's in
  `fonts/`, under the OFL.
- **Claude mark.** `native/Assets/OnboardingClaude.svg`. The ChatGPT window uses only the name, no
  logo.

## Changing them

`loops.html` holds all three loops. Each frame is a pure function of time, like the onboarding
clips, so timings are plain numbers at the top of each scene (`holdScene`, `handsFreeScene`,
`liveScene`).

- **Watch them live.** Open `loops.html` in a browser, then switch loops with the buttons under the
  clip.
- **Render.** Needs Node, Playwright's Chromium and ffmpeg (`npm i -g playwright && npx playwright
  install chromium`, `brew install ffmpeg`).

```bash
node motion/render.js                    # all three → motion/out/*.mp4 (about a minute each)
node motion/render.js live               # one loop
node motion/render.js --still 2.6 live   # one frame as a PNG, to check a moment
node motion/render.js --fps 30 hold      # a quicker draft
```
