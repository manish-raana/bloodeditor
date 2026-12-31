# Building Blood Editor

## You need

- A Mac with Apple silicon and macOS 26 or later
- Apple's command line tools: `xcode-select --install`. The full Xcode works too
- [Rust](https://rustup.rs), for the speech recognizer
- [Blood](https://blood-lang.org/) 0.0.28:

  ```sh
  curl -fsSL https://blood-lang.org/install.sh | sh -s -- --version 0.0.28
  ```

It was last built with version 27.2 of the command line tools, Xcode 27.3 and Rust 1.98.

### A newer Blood

Blood Editor is written for 0.0.28 and hasn't been tried with a newer one. Versions can be installed side by side:

```sh
blood toolchain install 0.0.28
```

`package.blood` names this version, so every `blood` command here uses it, whichever version is your default. To move to another one, change it
in `package.blood` and `build.sh`, then update Blood's packages:

```sh
blood pkg update
```

## Build and run

```sh
./build.sh
```

```sh
open "build/Blood Editor.app"
```

The first build downloads Blood's interface packages and a 34 MB speech model, and checks both. After that it works offline.

Quit Blood Editor with ⌘Q before you open a new build. Otherwise macOS brings the old one to the front. The app is only signed for the Mac it was
built on, so a new build may have to ask for the screen and the microphone again.

## Test

```sh
blood test
```

The tests cover the rules of every edit, the requests, storyboards and the window's layout, including clicks, drags and typing. They need no
permissions and no assistant. One of them looks for a title in the finished picture. Nothing else checks how a picture looks, what the sound is
like or a real screen recording, so check those yourself. The [command line](GUIDE.md#command-line) helps with the first two.

## Give it to other people

```sh
./release.sh
```

This makes `build/release/Blood Editor VERSION.dmg`. As it stands the image is only good for a test on this Mac. For other people it has to be
signed with an Apple Developer ID certificate and notarized by Apple; the top of `release.sh` says how. They need an Apple silicon Mac on macOS
26 or later. There are no automatic updates.

The version is in `native/Info.plist` and `package.blood`. The licences of everything inside the app are in its `Contents/Resources/Licenses`.

## How it works

Request → Claude, Codex or a built-in phrase → a checked list of changes → the plan → one renderer → preview and export.

**The edit**

- `src/plan.blood`: a version of a video is a small plan (words removed, cuts, zooms, caption style). The clip is never changed.
- `src/cuts.blood`, `src/captions.blood`: turn a plan into pieces of clip and timed captions.
- `src/quick.blood`, `src/agent.blood`, `src/ops.blood`, `src/changes.blood`: requests with one meaning, asking the assistant, checking and
  applying its changes, and working out what really changed.
- `src/board.blood`, `native/board.m`: storyboards, their shots and their pictures.

**The window**

- `src/app.blood`, `src/hands.blood`, `src/window.blood`: the state, edits made by hand, and the main loop.
- `src/acts.blood`: the menu bar, the right-click menus and the list of shortcuts, from one list of actions.
- `src/view.blood` draws the frame. `preview`, `timeline`, `shelf`, `panel`, `transcript`, `inspector`, `sheet` and `home` draw its parts,
  `theme` holds the colours and controls, and `layout` says where everything is.

**Picture and sound**

- `native/edit.m`, `native/text.m`, `native/export.m`: build, caption and write the video. Preview and export share the same code, so they
  match.
- `src/motion.blood`, `native/motion.m`: what motion pieces are and where they go, and how they are drawn and move. The word behind you uses
  Apple's person cut-out, a quicker one in the preview than in the export.
- `native/tone.m`: the clean-up filter that runs while the speech plays, and the loudness measuring behind it (ITU-R BS.1770). What can be
  chosen is in `src/clean.blood`.
- `native/sound.m`: the sounds of motion pieces, made from noise and sine waves with the same timings as the drawing. No recordings are used.

**Speech**

- `native/tiny.swift`, `native/transcribe.swift`: speech to text with TinyASR or Apple's on-device model.
- `native/record.swift`, `src/record.blood`: recording the screen and hearing requests live. `src/spoken.blood` finds the commands and turns
  them into changes.

The renderer is AVFoundation, not [Bloodshot](https://github.com/anomalyco/bloodshot). Bloodshot should only replace it once a test shows that
real footage, captions and exports come out right.
