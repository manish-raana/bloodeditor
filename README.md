# Blood Editor

A Mac video editor you talk to, written in [Blood](https://blood-lang.org). Drop in a clip of someone talking and say "remove pauses" or "make this bigger". Everything the assistant changes can also be changed by hand, compared and undone.

## Build and run

You need an Apple silicon Mac on macOS 26 or later, Xcode's command line tools and Blood 0.0.23.

```bash
./build.sh
```

```bash
open "build/Blood Editor.app"
```

Common requests, such as "remove pauses", "make all captions white" or "15% bigger", run at once on your Mac. Anything else goes to Claude Code or Codex, whichever you pick, with your own sign-in.

## Cleaning up the sound

Under Properties, Sound:

- **Remove noise** takes out fans, hiss, traffic and room noise with the voice isolation built into macOS. The strength slider blends it with the original; 100% keeps only the voice.
- **Cut low rumble** takes out what is below 75 Hz.
- **Even out loudness** lifts quiet passages, lowers loud ones and brings the speech to a target: Social -14 LUFS, Podcast -16, Audiobook -19 or Broadcast -23. Peaks are held below -2 dB.

Or say "remove the background noise", "make the volume even" or "clean up the audio". The recording itself is never changed.

## Motion pieces

Say "make this a Relay reel" or "add motion graphics", or press Aa on the timeline and pick a Type in Properties. Relay is the one style so far, with four pieces: a word behind your head, a number that counts up, a list whose items come in as they are said, and an end card. Each is an ordinary title on the Effects track, so it can be moved, trimmed, restyled and undone. In the text box, rows are separated by " / ".

Pieces come with their own sounds, set a little under the speech. Turn one off in its Properties, set them all under Sound, or say "turn off the sound effects".

## Shortcuts

| Key | What it does |
| --- | --- |
| Space, J K L | Play and pause; back, stop, forward |
| ← → (with Shift) | One frame (ten frames) |
| ↑ ↓ | Previous or next cut |
| ⌘B, Delete | Split at the playhead; delete what is selected |
| Return | Edit the text of the selected caption or title |
| Option + arrows | Nudge the selected caption or title |
| ⌘Z, ⇧⌘Z | Undo, redo |
| ⌘K | Type a request |
| ⌘E | Export |
| ⌘0, ⌘+, ⌘− | Fit the timeline, zoom in, zoom out |
| Esc | Close, deselect or leave the plain preview |

## Command line

The same editor without the window. Steps run in order:

```bash
"build/Blood Editor.app/Contents/MacOS/bloodeditor" edit talk.mp4 --cut-silences --ask "Make all captions white" -o out.mp4
```

`src/cli.blood` lists every step, including stills, subtitles and the exact timeline as JSON.

## How it works

Request → Claude, Codex or a built-in phrase → a checked list of changes → the plan → one renderer → preview and export.

- `src/plan.blood`: a version of a video is a small plan (words removed, cuts, zooms, caption style). The clip is never changed.
- `src/cuts.blood`, `src/captions.blood`: turn a plan into pieces of clip and timed captions.
- `src/quick.blood`, `src/agent.blood`, `src/ops.blood`, `src/changes.blood`: requests with one meaning, asking the assistant, checking and applying its changes, and working out what really changed.
- `src/app.blood`, `src/hands.blood`, `src/window.blood`: the state, edits made by hand, and the main loop.
- `src/view.blood` draws the frame. `preview`, `timeline`, `panel`, `transcript`, `inspector`, `sheet` and `home` draw its parts, `theme` holds the colours and controls, and `layout` says where everything is.
- `native/edit.m`, `native/text.m`, `native/export.m`: build, caption and write the video. Preview and export share the same code, so they match.
- `src/motion.blood`, `native/motion.m`: what motion pieces are and where they go, and how they are drawn and move. The word behind you uses Apple's person cut-out, a quicker one in the preview than in the export.
- `native/tone.m`: the clean-up filter that runs while the speech plays, and the loudness measuring behind it (ITU-R BS.1770). What can be chosen is in `src/clean.blood`.
- `native/sound.m`: the sounds of motion pieces, made from noise and sine waves with the same timings as the drawing. No recordings are used.
- `native/transcribe.swift`: speech to text with Apple's on-device model.

The renderer is AVFoundation, not Bloodshot. Bloodshot should only replace it once a test shows that real footage, captions and exports come out right.

What leaves the Mac: the transcript, the plan, the chat and pictures of spots you mark, sent to the assistant you picked. The clip and its sound stay here. Versions are saved in `~/Library/Application Support/BloodEditor`.

## Test

```bash
blood test
```
