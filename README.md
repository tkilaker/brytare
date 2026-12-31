# Brytare

Control Apple Home from the command line on a Mac.

```
$ hem on "Desk Lamp" 40
Desk Lamp, Study: on, 40%
```

Apple only lets apps into Apple Home, not commands. So there are two parts:

- **Brytare**, a small Mac app that talks to Apple Home. It has no network code and no third-party packages.
- **`hem`**, the command. It asks the app through a local socket and starts the app when needed.

It also suits scripts and AI assistants, because the app itself refuses to touch anything sensitive.
The names are Swedish: *brytare* is a switch and *hem* is home.

## Commands

| To see | To change |
|---|---|
| `hem list [--room R] [--kind K]` | `hem on NAME [PERCENT]` |
| `hem get NAME` | `hem off NAME` |
| `hem rooms`, `hem scenes`, `hem automations` | `hem color NAME 2700K` or `hem color NAME "#ff8800"` |
| `hem status` | `hem run SCENE` |
| `hem listen [SECONDS]` | |

- Names are the ones in the Home app, in any mix of large and small letters. Add `--room` when a name exists in several rooms.
- Lamps that you have grouped in the Home app, like two bulbs in one fixture, act as one.
- `hem listen` waits for the next press of a remote and says which one it was. Useful when you don't know which name in the Home app
  is the remote on the wall. It waits 60 seconds unless you say otherwise, at most an hour.
- The commands that show something can also give JSON, with `--json`. `hem --help` lists the exit codes.

## What it refuses

The app decides this, not the command, so a program that talks straight to the socket meets the same lock.
It checks right before every change, from what the thing is in Apple Home at that moment.

| Answer | What |
|---|---|
| controllable | lamps, sockets, switches, fans, air purifiers, humidifiers, blinds, TV, speakers |
| read-only | sensors, buttons |
| locked | locks, alarms, doors, garage doors, windows, water, heating, cameras, routers |
| unknown | everything else, refused like locked |

- One locked part locks the whole accessory. One locked or unknown action locks the whole scene.
- No setting, file or command loosens it. Changing it means changing `Core/Policy.swift` and building again.
- It never adds, edits or removes accessories, rooms, scenes or automations.

**What it can't see:**

- What is plugged into a socket. A heater on a smart plug counts as a plain socket and can be turned on.
- Your automations. If one opens a door when a lamp is turned on, turning on the lamp opens the door. Look through `hem automations`.

**Who can use it:** every program that runs as your user on the Mac. Other users can't open the socket.

## Install

You need a Mac with macOS 14 or later, Xcode, and an Apple Developer Program membership. Apple requires a signing
profile for HomeKit and does not offer one for apps signed with Developer ID, so there is no ready-made app to download.

1. Sign in to your Apple account in Xcode, under Settings, Accounts.
2. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig`, and fill in your team id and an app id of your own.
3. Run `./build.sh register` once. It builds for iOS, which makes Xcode register your app id with HomeKit.
   A Mac build alone does not do that. This creates an app id and a certificate in your developer account.
4. Run `./build.sh install`. It installs `~/Applications/Brytare.app` and `~/bin/hem`, and adds this Mac to your account's devices.
5. Allow it when macOS asks about Apple Home. Then try `~/bin/hem list`, and add `~/bin` to your `PATH` if it isn't there.

The signing lasts about a year. `hem status` shows the date. Run `./build.sh install` again before then.

## Settings

Nothing about your home is in the code or in a file. Names, rooms, groups and scenes are read from Apple Home every time,
so a change in the Home app shows at once.

| Setting | Where | Default |
|---|---|---|
| Team id, app id | `Config/Local.xcconfig`, ignored by git. Example in `Config/Local.example.xcconfig` | none, you must fill it in |
| Where `hem` is installed | `BIN_DIR=~/.local/bin ./build.sh install` | `~/bin` |
| Which app and socket `hem` uses | the variables `HEM_APP` and `HEM_SOCKET` | `~/Applications/Brytare.app` and its own socket |

What may be controlled is not a setting, on purpose. See above.

## Known limits

- Used on one Mac (Apple silicon, macOS 27, Xcode 27) and in one home so far. Lamps, grouped lamps, scenes
  and listening for a remote are tested on real things. Sockets are tested only against a made-up home.
- The commands only do on, off, brightness and color. Blinds, fan speed and volume need a scene.
- HomePod and Apple TV did not show up in the home it was tried in.
- The Mac must be awake with you logged in, because Brytare is an app and not a system service.

## Tests

- `tests/run.sh` tests the lock, the socket and the command against a made-up home. It needs no Apple Home, and fails if
  code appears that edits the home or talks to the network.
- `./build.sh check` compiles the app without signing or installing anything.

MIT license, see [LICENSE](LICENSE). Not made by or connected to Apple.
