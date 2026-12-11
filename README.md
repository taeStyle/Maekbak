# Maekbak

**English** | [한국어](README.ko.md)

**Website:** [itchworks.net/en/maekbak](https://itchworks.net/en/maekbak)

A macOS menu bar app that tells you, in plain words, how your Mac is doing: network speed, CPU, memory and GPU, plus the apps using the most of each. *Maekbak* (맥박) means "pulse" in Korean.

<img src="docs/screen-en.png" width="360" alt="Maekbak window: status line, four tiles for network, CPU, memory and GPU, top apps, and data used today">

## Why I made it

When my Mac slowed down or the fan started spinning, the first thing I wanted to know was *what is using it*. Activity Monitor can tell you, but it takes a lot of columns and tabs to get there. I wanted one glance at the menu bar: is the Mac fine, and if not, which app is the cause.

## Features

- **Menu bar:** a colored dot (green: all good, yellow: a bit busy, red: low memory) and one number you choose: network speed, free memory, CPU, GPU, or the icon only.
- **Click it to see:**
  - One line that says how the Mac is doing, such as *All good* or *Memory is getting tight*
  - Network, CPU, memory and GPU, each with a graph of the last minute
  - The 5 apps using the most network, memory or CPU right now
  - Data used today (download and upload)
  - A button that opens Activity Monitor
- **Low memory notice:** when memory stays low for more than 10 seconds, Maekbak tells you once and names the apps using the most.
- **Open at Login**

Helper processes are counted under the app they belong to, so Chrome and Safari tabs show up as Chrome and Safari. Windows games run through Wine or CrossOver show up under the game's own name.

## Language

Maekbak follows your Mac's language: Korean on a Korean Mac, English everywhere else. To pick one yourself, open **Settings** and choose **Language**.

## Install

You need an Apple Silicon Mac with macOS 14 or later. So far it has only been tested on macOS 27.

1. Download the DMG file from [Releases](https://github.com/taeStyle/Maekbak/releases/latest), open it, and drag `Maekbak.app` to the Applications folder. From then on the app tells you when a new version is out and can update itself.
2. Open the app. It isn't signed with an Apple certificate, so macOS may block it. If it does, go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. A dot and a number appear in the menu bar. Click them to open the window.
4. If you want the low memory notice, click **Allow** when macOS asks about notifications.

Maekbak needs no other permissions.

## How it measures

Everything comes from macOS itself:

| What | Where it comes from |
|---|---|
| CPU | Time each core spent busy since the last second |
| Memory | The same used memory and memory pressure that Activity Monitor shows |
| GPU | The graphics chip's own utilization figure (some Macs don't report it) |
| Network | The Wi-Fi and wired network counters |
| Network per app | macOS's built-in `nettop` command |
| Memory and CPU per app | Each process's memory footprint and CPU time |

While the window is closed, Maekbak only reads the four totals once a second, which takes about 0.3% CPU. Per-app figures are read only while the window is open.

## Privacy

Maekbak measures how much your Mac uses the network, but sends nothing anywhere itself (it uses the internet only to check for new versions). *Data used today* is stored only on your Mac.

## Build it yourself

You need the Xcode command line tools.

```bash
./build.sh
```

Copy `build/Maekbak.app` to your Applications folder. `./test.sh` runs the tests.

## License

[MIT](LICENSE)

---

Built with [Claude Code](https://claude.com/claude-code).
