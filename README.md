<div align="center">

<img src="assets/logo/cropen.svg" width="120" alt="">

# Cropen

**Crop, cover and share.**

[Download](#install) · [Shortcuts](#shortcuts) · [Sponsor](https://github.com/sponsors/dbarobin) · [Donate](https://ko-fi.com/robinwen) · [简体中文](README_cn.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/editor-en-dark.png">
  <img src="assets/screenshots/editor-en-light.png" width="820" alt="The Cropen editor: emails, phone numbers and a key are blacked out, with an arrow, a frame and a gradient background added">
</picture>

</div>

Cropen takes screenshots and records the screen on your Mac. It finds the private parts of a screenshot and covers them, and lets you point out the rest. It is free, open source and native. Everything stays on your Mac.

## Features

| | |
|---|---|
| **Capture** | Area, window, full screen, scrolling pages, timer, repeat last area. The screen freezes while you select, with a magnifier and pixel-by-pixel adjustment. |
| **Record** | Any area, a window's area or the full screen, as MP4 or GIF, with the sound of the Mac, your microphone and your camera. Show clicks and keys, pause, then trim the result. |
| **Redact** | Pixelate, blur or black out. Press <kbd>R</kbd> to find emails, phone numbers, API keys, IP addresses and bank cards, and cover them at once. |
| **Annotate** | Arrows, lines, shapes, text, numbered steps, highlighter, pen, spotlight, ruler and color picker. Everything stays editable. |
| **Present** | Gradient, solid or wallpaper backgrounds with padding, rounded corners and shadow. Save your own presets. |
| **Quick Access** | Each screenshot and recording waits in the corner of the screen. Copy it, save it, or drag it straight into another app. |
| **Pin** | Keep an image above all windows. Scroll to zoom, hold <kbd>⌥</kbd> and scroll to fade it. |
| **Read** | Copy text from anything on screen, in English or Chinese, and open QR codes. |
| **History** | Find earlier screenshots and recordings and go on editing them. You choose how long they are kept. |

## Install

Cropen needs macOS 14 or later and runs on Apple silicon and Intel. Download `Cropen-x.y.z.dmg` from the [latest release](https://github.com/dbarobin/cropen/releases/latest), or use Homebrew:

```sh
brew tap dbarobin/cropen https://github.com/dbarobin/cropen
brew install --cask dbarobin/cropen/cropen
```

**First launch.** Cropen is not yet signed with a paid developer certificate, so macOS may stop it once. Open System Settings → Privacy & Security and choose **Open Anyway**.

**No icon in the menu bar?** macOS or a menu bar organizer may have hidden it. Open Cropen again to get to its settings; the shortcuts work either way.

## Permissions

| Permission | Used for |
|---|---|
| Screen Recording | Every screenshot and recording. macOS asks the first time. |
| Accessibility | Automatic scrolling, and showing keys in recordings. Without it, you can scroll by hand. |
| Microphone, Camera | Recordings, once you turn them on. |

Until Cropen has a developer certificate, macOS treats every update as a new app. After an update, Cropen can say **Not allowed** although it is turned on in System Settings. Click **Allow…** in Cropen's settings: it removes the outdated entry and asks macOS again.

## Shortcuts

You can change all of these in Settings → Shortcuts.

| Anywhere | |
|---|---|
| <kbd>⌃⇧1</kbd> | All-In-One bar |
| <kbd>⌃⇧2</kbd> | Copy text or read a QR code |
| <kbd>⌃⇧3</kbd> | Full screen |
| <kbd>⌃⇧4</kbd> | Area |
| <kbd>⌃⇧5</kbd> | Window |
| <kbd>⌃⇧6</kbd> | Scrolling |
| <kbd>⌃⇧7</kbd> | Start or stop recording |
| <kbd>⌃⇧V</kbd> | Edit the image on the clipboard |
| <kbd>⌃⇧H</kbd> | History |

| While selecting | |
|---|---|
| <kbd>Space</kbd> | Switch between area and window. While dragging, move the selection |
| <kbd>⇧</kbd> | Lock the shape |
| Arrow keys | Move by one pixel, or ten with <kbd>⇧</kbd> |
| <kbd>Z</kbd> | Magnifier |
| <kbd>⌥</kbd> click | Window without its shadow |

| In the editor | |
|---|---|
| <kbd>M</kbd> <kbd>B</kbd> <kbd>K</kbd> | Pixelate, blur, black out |
| <kbd>R</kbd> | Smart Redact |
| <kbd>V</kbd> <kbd>C</kbd> | Select, crop |
| <kbd>A</kbd> <kbd>L</kbd> <kbd>U</kbd> <kbd>O</kbd> | Arrow, line, rectangle, ellipse |
| <kbd>T</kbd> <kbd>N</kbd> <kbd>H</kbd> <kbd>P</kbd> <kbd>S</kbd> | Text, step, highlighter, pen, spotlight |
| <kbd>G</kbd> <kbd>I</kbd> | Ruler, color picker |

| In the video editor | |
|---|---|
| <kbd>Space</kbd> | Play or pause |
| <kbd>I</kbd> <kbd>O</kbd> | Start or end here |
| <kbd>←</kbd> <kbd>→</kbd> | One frame, or one second with <kbd>⇧</kbd> |

Would you rather use <kbd>⌘⇧3</kbd> and <kbd>⌘⇧4</kbd>? Turn them off for macOS in its Keyboard settings, then record them in Cropen.

## Privacy

Text recognition runs on your Mac. Cropen has no account and no tracking, and its only network request is **Check for Updates**, when you click it.

- **Covered parts are gone from what you share.** Copied, saved and dragged images are flattened, so nothing hides underneath.
- **Prefer black for secrets.** Blurred or pixelated text can sometimes be guessed. Smart Redact blacks out by default.
- **Check the result.** Smart Redact can miss things.
- **The history keeps the original**, so that you can go on editing. Turn on *Keep only the redacted image* to store the covered version instead.

## Good to know

- Smart Redact works on images. It does not cover anything in a recording, but what you trim away is not in the exported file.
- Recording a window records the place where it is. It does not follow the window, and shows what is in front of it.
- The controls, the shade and the cards of Cropen are never part of a recording.
- Text recognition can misread very small print. Compare keys and codes before you use them.
- **Tested on** macOS 27.3 with Apple silicon. Older systems and Intel Macs have had automated tests at most, so [reports are welcome](https://github.com/dbarobin/cropen/issues).

## Contributing

Found a bug or missing something? [Open an issue](https://github.com/dbarobin/cropen/issues). To build Cropen yourself, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Support

Cropen is free. If it helps you, you can [sponsor me on GitHub](https://github.com/sponsors/dbarobin) or [buy me a coffee on Ko-fi](https://ko-fi.com/robinwen).

## License

[MIT](LICENSE). Cropen is inspired by [Shottr](https://shottr.cc) and [CleanShot X](https://cleanshot.com), and not affiliated with them.
