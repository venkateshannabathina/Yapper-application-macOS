#!/usr/bin/env node
// Renders the loops in loops.html to MP4: every frame is drawn at its exact time, captured with a
// transparent background, then laid over Yapper's clouds video (native/Assets/OnboardingClouds.mp4,
// a seamless 12 s loop) so the sky loops with the clip.
//
//   node motion/render.js                      all three loops → motion/out/*.mp4
//   node motion/render.js live                 one loop
//   node motion/render.js --still 3.2 hold     one frame as PNG (for checking a moment)
//   node motion/render.js --fps 30 hold        a quicker draft
//
// Needs Node, Playwright's Chromium and ffmpeg.

const { chromium } = require("playwright");
const { execFileSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const here = __dirname;
const out = path.join(here, "out");
const clouds = path.join(here, "..", "native", "Assets", "OnboardingClouds.mp4");
const LOOP = 12, W = 960, H = 600, SCALE = 2;          // 1920 × 1200 (16:10)
// The clouds video is 1104 × 1000: scaled to cover the frame and cropped to its middle, as
// object-fit: cover does in loops.html.
const SKY = `scale=${W * SCALE}:-2:flags=lanczos,crop=${W * SCALE}:${H * SCALE}`;

const args = process.argv.slice(2);
let fps = 60, still = null;
const scenes = [];
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--fps") fps = Number(args[++i]);
  else if (args[i] === "--still") still = Number(args[++i]);
  else scenes.push(args[i]);
}
if (!scenes.length) scenes.push("hold", "handsfree", "live");

const NAMES = { hold: "yapper-hold-fn", handsfree: "yapper-hands-free", live: "yapper-live-dictate" };

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: SCALE });
  const cdp = await page.context().newCDPSession(page);
  await cdp.send("Emulation.setDefaultBackgroundColorOverride", { color: { r: 0, g: 0, b: 0, a: 0 } });
  page.on("pageerror", e => { console.error("page error:", e.message); process.exitCode = 1; });

  for (const scene of scenes) {
    await page.goto(`file://${path.join(here, "loops.html")}?scene=${scene}&capture=1`);
    await page.evaluate(() => window.ready);
    const shot = async (t, file) => {
      await page.evaluate(t => window.renderAt(t), t);
      const { data } = await cdp.send("Page.captureScreenshot", { format: "png", fromSurface: true, clip: { x: 0, y: 0, width: W, height: H, scale: SCALE } });
      fs.writeFileSync(file, Buffer.from(data, "base64"));
    };

    if (still != null) {
      const file = path.join(out, `${NAMES[scene] || scene}-${still.toFixed(2)}s.png`);
      const fg = path.join(os.tmpdir(), `yapper-still-${process.pid}.png`);
      await shot(still, fg);
      // The same sky moment the video would show.
      execFileSync("ffmpeg", ["-v", "error", "-y", "-ss", String(still % LOOP), "-i", clouds, "-i", fg,
        "-filter_complex", `[0:v]${SKY}[sky];[sky][1:v]overlay=0:0:format=auto`, "-frames:v", "1", file]);
      fs.rmSync(fg);
      console.log(file);
      continue;
    }

    const frames = fs.mkdtempSync(path.join(os.tmpdir(), `yapper-${scene}-`));
    const count = Math.round(LOOP * fps);
    const began = Date.now();
    for (let i = 0; i < count; i++) {
      await shot(i / fps, path.join(frames, `${String(i).padStart(5, "0")}.png`));
      if (i % fps === 0) process.stdout.write(`\r${scene}: ${i}/${count} frames`);
    }
    process.stdout.write(`\r${scene}: ${count}/${count} frames in ${((Date.now() - began) / 1000).toFixed(0)} s\n`);

    const file = path.join(out, `${NAMES[scene] || scene}.mp4`);
    execFileSync("ffmpeg", ["-v", "error", "-y",
      "-stream_loop", "1", "-i", clouds,
      "-framerate", String(fps), "-i", path.join(frames, "%05d.png"),
      "-filter_complex", `[0:v]fps=${fps},${SKY},setpts=PTS-STARTPTS[sky];[sky][1:v]overlay=0:0:format=auto,format=yuv420p`,
      "-frames:v", String(count), "-c:v", "libx264", "-preset", "slow", "-crf", "18",
      "-profile:v", "high", "-tag:v", "avc1", "-movflags", "+faststart", "-an", file]);
    fs.rmSync(frames, { recursive: true, force: true });
    console.log(file);
  }
  await browser.close();
})().catch(e => { console.error(e); process.exit(1); });
