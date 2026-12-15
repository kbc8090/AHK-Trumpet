# AHK-Trumpet

A lightweight replacement for Windows 10's volume tray icon and for [EarTrumpet](https://github.com/File-New-Project/EarTrumpet), written as a single [AutoHotkey v2](https://www.autohotkey.com/) script. It's built to use as little CPU as possible: while idle it waits for Windows to report changes instead of polling.

<p>
  <img src="screenshots/panel.png" alt="The panel: per-app volume and output device, plus the default device and main volume" height="387">
  &nbsp;&nbsp;
  <img src="screenshots/scroll-popup.png" alt="The scroll pop-up above the tray icon" height="257">
</p>

<sub>Left: the panel (left-click the tray icon). Right: the pop-up when you scroll on the tray icon.</sub>

## Features

- **Live tray icon.** A speaker icon whose waves follow the volume, like Windows' own, and a tooltip that updates while you hover over it.
- **Flyout panel** (left-click the tray icon), styled like Windows 10's flyouts:
  - the default output device, with a list to switch it, plus the main volume slider;
  - one row per app playing sound, newest first, each with its own volume slider and its own output device.
- **Scroll on the tray icon** to change the volume. A small pop-up shows the level and fades out smoothly. Hover over it to keep it up, then drag or scroll on it; it dings when you let go.
- **Acrylic background** like Windows' own flyouts (or plain blur, or solid), with an accent-coloured border that follows Windows' accent colour. It follows Windows' "Transparency effects" setting.
- **Tray menu** (right-click):
  - **Scan for audio devices** looks for new hardware;
  - **Reset audio devices** restarts Windows' audio service, plus the usual Reload and Exit.

## Requirements

- Windows 10
- AutoHotkey v2.0, 64-bit

## Usage

1. Install AutoHotkey v2.
2. Run `AHK-Trumpet.ahk`.

To start it with Windows, put a shortcut to it in your Startup folder (`Win+R`, then `shell:startup`).

By default the script asks to run as administrator. Without it, Windows doesn't pass mouse-wheel events to the tray icon while a program running as administrator is the active window. If you don't need that, set `RUN_AS_ADMIN := false` near the top of the script.

## Settings

The settings are variables near the top of the script, each with a comment. Some useful ones:

| Setting | What it does |
| --- | --- |
| `BACKDROP` | `"acrylic"` (default), `"blur"` or `"none"` panel background |
| `TINT_STRENGTH`, `TINT_CLR` | How strong (default `0x99`, 60%), and what colour, the tint over the background is |
| `POP_BLUR` | Blur the scroll pop-up too |
| `ACCENT_BORDER` | Accent-coloured border instead of Windows' grey |
| `POP_FADE_MS`, `POP_LEAVE_DELAY` | How long the scroll pop-up takes to fade, and how long it waits after the mouse leaves |
| `TRAY_ICON_BOOST` | Brightens the drawn tray icon's edges |
| `TRAY_ICON_NUMS` | Use Windows' own volume icons instead of drawing them |
| `KEEP_TRAY_RIGHT` | Keep the icon at the right end of the tray, next to the clock |
| `DEBUG_LOG` | Write `AHK-Trumpet.log` next to the script |

## How it works

The script talks to Windows' Core Audio interfaces directly. Per-app output devices use the same undocumented Windows interface EarTrumpet uses. Volume and device changes arrive as notifications through a small machine-code COM callback, so nothing runs on a timer while idle.

## Troubleshooting

- **The panel's background shows a frozen image** instead of what's behind it. Windows sometimes stops updating its plain blur, for example after the monitor sleeps. The default `"acrylic"` doesn't do this. With `"blur"`, pressing Win+D twice clears it.
