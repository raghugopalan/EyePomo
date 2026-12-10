# EyePomo

A free, open-source Pomodoro timer for macOS that also looks after your eyes.

<p align="center">
  <img src="docs/timer.png" width="49%" alt="Timer">
  <img src="docs/reports.png" width="49%" alt="Reports">
</p>
<p align="center">
  <img src="docs/break.png" width="80%" alt="Full-screen break with eye exercises">
</p>

## Features

- **Pomodoro timer**: focus sessions, short breaks, and a long break every few rounds. You choose all the lengths.
- **20-20-20 eye rest**: every 20 minutes of focus it reminds you to look at something 20 ft (6 m) away for 20 seconds.
- **Full-screen breaks** with guided eye exercises and a breathing guide.
- **Projects and tasks**: log your focus time for each project and see what you worked on.
- **Reports**: daily and weekly charts and per-project totals, with PDF export.
- **Menu bar timer** with start, pause and skip.
- **"Back at the Mac" detection**: after a break, it starts focus or reminds you as soon as you use the Mac again.
- **Off-screen mode**: focus keeps running while the screen is off, for reading, calls or paper work.
- **Sleep-aware**: breaks keep running while the Mac sleeps, and focus pauses so time away isn't counted as work.
- **Private**: all your data stays on your Mac in `~/Library/Application Support/EyePomo/data.json`. There's no account, no tracking and no network access.

## Install

1. Download `EyePomo.dmg` from the [latest release](../../releases/latest).
2. Open it and drag **EyePomo** to **Applications**.
3. The first time you open it, **right-click EyePomo → Open**, then click **Open**.
   The app is free and isn't notarized by Apple, so macOS asks once. If it still won't open, run:
   ```sh
   xattr -dr com.apple.quarantine /Applications/EyePomo.app
   ```

Requires macOS 14 (Sonoma) or later. It runs natively on both Apple silicon and Intel Macs.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/raghugopalan/EyePomo.git
cd EyePomo
./build.sh
```

This builds `dist/EyePomo.app` and `dist/EyePomo.dmg`.

## Contributing

Issues and pull requests are welcome. The code is plain SwiftUI with no dependencies:

| File | What it does |
| --- | --- |
| `Sources/Engine.swift` | Timer, phases, eye rest, sleep/wake and return detection |
| `Sources/Models.swift` | Settings, projects, sessions, storage |
| `Sources/Views.swift` | Timer, settings, menu bar and overlay screens |
| `Sources/Report.swift` | Reports and PDF export |

## License

[GPL-3.0](LICENSE) © 2026 RG STUDIO. You're free to use, study, share and change EyePomo. If you share a changed version, it must also be open source under the GPL.
