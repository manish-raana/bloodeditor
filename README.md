# Blood Editor

A Mac video editor you talk to, written in [Blood](https://blood-lang.org). Drop in a clip of someone talking and say "remove pauses" or "make this bigger". Everything the assistant changes can also be changed by hand, compared and undone.

## Build and run

You need an Apple silicon Mac on macOS 26 or later, Xcode's command line tools, Rust and Blood 0.0.23. The first build downloads a 34 MB speech model and checks it.

```bash
./build.sh
```

```bash
open "build/Blood Editor.app"
```

Common requests, such as "remove pauses", "make all captions white" or "15% bigger", run at once on your Mac. Anything else goes to Claude Code or Codex, whichever you pick, with your own sign-in.

You can also open a video from the Finder with Open With, or drop it on the window. Neither Claude Code nor Codex is needed to start; the first screen says how to get one.

## Give it to other people

```bash
./release.sh
```

This makes `build/release/Blood Editor VERSION.dmg`. As it stands the image is only good for a test on this Mac. For other people it has to be signed with an Apple Developer ID certificate and notarized by Apple; the top of `release.sh` says how. They need an Apple silicon Mac on macOS 26 or later. There are no automatic updates.

The version is in `native/Info.plist` and `package.blood`. The licences of everything inside the app are in its `Contents/Resources/Licenses`.

## Your edits are safe

- The clip itself is never changed. Every edit is a version you can go back to.
- If you move or rename a video, it stays in the list. Click it and say where the file is now. If only the folder changed, opening the file is enough.
- If a file under the same name is a different length, or its saved edits can't be read, the video starts fresh and the old edits are put aside next to the others, with `.kept` at the end of their name.
- Quitting while a video is exported or pictures are drawn asks first.

## Recording with spoken commands

Press Record screen (⌘R) and talk. The main screen and the microphone are recorded; the editor's own window is left out. While you talk you can say:

| Say | What happens |
| --- | --- |
| "Scratch that" | The last take goes. If you start the sentence again, only what you said again is replaced |
| "Zoom in", "Zoom out" | Zooms in 30% until you say "zoom out", or for the next sentence |
| "Add a marker" | A marker on the timeline |
| "Stop recording" | The recording ends and opens |

Leave a short pause around a command, so "you can stop recording from the menu" stays an ordinary sentence. The commands are cut, long pauses are shortened and captions are on. All of it is one version, so Undo brings the whole recording back. Recordings are saved in Movies, Blood Editor.

For a video recorded elsewhere, say or press "Follow spoken commands". The commands are in English.

macOS asks for the microphone and the screen the first time. A new build may have to ask again, because the app is only signed for this Mac.

## Storyboards

Plan a video as a list of shots before making it. On the first screen press Storyboard, say what the video is about and how many shots it has, and press Write shot list. Claude (or Codex, whichever you picked) writes what is seen and said in each shot and how long it lasts. It opens as cards on the timeline, so you can play it through with captions right away.

The Draw button at the top of the media panel then makes one still for each shot, and the Draw on a card makes just that one. They are drawn by Codex with your ChatGPT sign-in and count toward your plan's allowance; there is no API key. Each takes a little under a minute, three at a time. A reference picture of the people and the place is drawn first and goes with every shot, so they look the same throughout.

| To | Do this |
| --- | --- |
| Change a picture | Edit what it shows in Properties and press Draw again, or select the shot and say "make it a close-up". Only that shot is drawn again |
| Reorder | Drag a shot along the timeline, or "move shot 4 to the start" |
| Make it longer or shorter | Drag its right edge, use Length in Properties, or "make shot 2 shorter" |
| Change what is said | Type it in Properties, or ask |
| Add, remove | "Add a shot of the boat after shot 3"; Delete |

Titles, zooms, music, markers and export work as on any video, and titles and zooms move with the shot they are on. Undo brings back earlier pictures without drawing them again. The pictures and a `.board` file are in `~/Movies/Blood Editor/`, in a folder with the storyboard's name.

Your description goes to the assistant, and the shot descriptions and reference pictures go to OpenAI. The stills drift slowly; moving video isn't made yet, and lines are shown as captions, not spoken.

## The media panel

The left side shows what the open video is made of. Each card has how often it is used and how long it lasts. Switch between cards and a list, or to **Videos** for everything else you have opened. The first button in the title bar hides the panel.

In a storyboard, a click on a card selects its shot. Under **Not in the video** are the reference, pictures that were replaced and ones you brought in. Click one to see it large, and press Use in shot to put it in; or drag any picture onto a shot on the timeline. **Import** adds your own pictures (PNG, JPEG, HEIC, WebP, TIFF) or a song, and so does dropping them on the window. They are copied into the storyboard's folder.

## Saying a request

Press the microphone beside the message (⌘J) and say what should change. It is sent when you pause. Esc forgets it.

## Speech recognition

[TinyASR](https://github.com/dkaraush/tinyasr) by Telegram turns speech into words, for clips and live, in English, Spanish, Italian and Portuguese. Other languages go to Apple's on-device model, which can also be picked for everything under Properties, Speech recognition. TinyASR is Apache 2.0; `native/tinyasr/WHERE.md` says which version is included and why.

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
| ↑ ↓ | Previous or next cut or marker |
| M | Add a marker, or remove the one there |
| ⌘B, Delete | Split at the playhead; delete what is selected |
| Return | Edit the text of the selected caption or title |
| Option + arrows | Nudge the selected caption or title |
| ⌘Z, ⇧⌘Z | Undo, redo |
| ⌘K, ⌘J | Type a request, say a request |
| ⌘R | Record the screen; stop recording |
| ⌘E | Export |
| ⌘0, ⌘+, ⌘− | Fit the timeline, zoom in, zoom out |
| ⌘N, ⌘O | New video, open a video |
| Esc | Close, deselect or leave the plain preview |
| ⌘/ | The list of shortcuts |

Everything is in the menu bar too. Right-click a clip, shot, caption, title, zoom, cut, the music, a picture or a video to see what you can do with it.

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
- `src/acts.blood`: the menu bar, the right-click menus and the list of shortcuts, from one list of actions.
- `src/view.blood` draws the frame. `preview`, `timeline`, `panel`, `transcript`, `inspector`, `sheet` and `home` draw its parts, `theme` holds the colours and controls, and `layout` says where everything is.
- `native/edit.m`, `native/text.m`, `native/export.m`: build, caption and write the video. Preview and export share the same code, so they match.
- `src/motion.blood`, `native/motion.m`: what motion pieces are and where they go, and how they are drawn and move. The word behind you uses Apple's person cut-out, a quicker one in the preview than in the export.
- `native/tone.m`: the clean-up filter that runs while the speech plays, and the loudness measuring behind it (ITU-R BS.1770). What can be chosen is in `src/clean.blood`.
- `native/sound.m`: the sounds of motion pieces, made from noise and sine waves with the same timings as the drawing. No recordings are used.
- `native/tiny.swift`, `native/transcribe.swift`: speech to text with TinyASR or Apple's on-device model.
- `native/record.swift`, `src/record.blood`: recording the screen and hearing requests live. `src/spoken.blood` finds the commands and turns them into changes.

The renderer is AVFoundation, not Bloodshot. Bloodshot should only replace it once a test shows that real footage, captions and exports come out right.

What leaves the Mac: the transcript, the plan, the chat and pictures of spots you mark, sent to the assistant you picked. The clip, its sound and what the microphone hears stay here; only the words of a request are sent. Versions are saved in `~/Library/Application Support/BloodEditor`.

## Test

```bash
blood test
```
