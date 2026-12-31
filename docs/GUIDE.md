# The Blood Editor guide

What every part does. New here? Start with the [README](../README.md).

- [Asking for a change](#asking-for-a-change)
- [Your edits are safe](#your-edits-are-safe)
- [Recording with spoken commands](#recording-with-spoken-commands)
- [Storyboards](#storyboards)
- [The media panel](#the-media-panel)
- [Speech recognition](#speech-recognition)
- [Cleaning up the sound](#cleaning-up-the-sound)
- [Motion pieces](#motion-pieces)
- [Shortcuts](#shortcuts)
- [Command line](#command-line)
- [What is sent](#what-is-sent)

## Asking for a change

Drop a video on the window, choose one, or open it from the Finder with Open With. Then type what should change.

Common requests, such as "remove pauses", "make all captions white" or "15% bigger", run at once on your Mac. Anything else goes to Claude
Code or Codex, whichever you pick, with your own sign-in. Neither is needed to start; the first screen says how to get one.

Everything the assistant changes can also be changed by hand, compared and undone.

**To say a request,** press the microphone beside the message (⌘J) and say what should change. It is sent when you pause. Esc forgets it.

## Your edits are safe

- The clip itself is never changed. Every edit is a version you can go back to.
- If you move or rename a video, it stays in the list. Click it and say where the file is now. If only the folder changed, opening the file
  is enough.
- If a file under the same name is a different length, or its saved edits can't be read, the video starts fresh and the old edits are put
  aside next to the others, with `.kept` at the end of their name.
- Quitting while a video is exported or pictures are drawn asks first.

Versions are saved in `~/Library/Application Support/BloodEditor`.

## Recording with spoken commands

Press Record screen (⌘R) and talk. The main screen and the microphone are recorded; the editor's own window is left out. While you talk you
can say:

| Say | What happens |
| --- | --- |
| "Scratch that" | The last take goes. If you start the sentence again, only what you said again is replaced |
| "Zoom in", "Zoom out" | Zooms in 30% until you say "zoom out", or for the next sentence |
| "Add a marker" | A marker on the timeline |
| "Stop recording" | The recording ends and opens |

Leave a short pause around a command, so "you can stop recording from the menu" stays an ordinary sentence. The commands are cut, long pauses
are shortened and captions are on. All of it is one version, so Undo brings the whole recording back. Recordings are saved in Movies, Blood
Editor.

For a video recorded elsewhere, say or press "Follow spoken commands". The commands are in English.

macOS asks for the microphone and the screen the first time. A new build may have to ask again, because the app is only signed for this Mac.

## Storyboards

Plan a video as a list of shots before making it. On the first screen choose Plan a storyboard, say what the video is about and how many shots
it has, and press Write shot list. Claude (or Codex, whichever you picked) writes what is seen and said in each shot and how long it lasts. It
opens as cards on the timeline, so you can play it through with captions right away.

The Draw button at the top of the media panel then makes one still for each shot, and the Draw on a card makes just that one. They are drawn by
Codex with your ChatGPT sign-in and count toward your plan's allowance; there is no API key. Each takes a little under a minute, three at a
time. A reference picture of the people and the place is drawn first and goes with every shot, so they look the same throughout.

| To | Do this |
| --- | --- |
| Change a picture | Edit what it shows in Properties and press Draw again, or select the shot and say "make it a close-up". Only that shot is drawn again |
| Reorder | Drag a shot along the timeline, or "move shot 4 to the start" |
| Make it longer or shorter | Drag its right edge, use Length in Properties, or "make shot 2 shorter" |
| Change what is said | Type it in Properties, or ask |
| Add, remove | "Add a shot of the boat after shot 3"; Delete |

Titles, zooms, music, markers and export work as on any video, and titles and zooms move with the shot they are on. Undo brings back earlier
pictures without drawing them again. The pictures and a `.board` file are in `~/Movies/Blood Editor/`, in a folder with the storyboard's name.

The stills drift slowly; moving video isn't made yet, and lines are shown as captions, not spoken.

## The media panel

The left side shows what the open video is made of. Each card has how often it is used and how long it lasts. Switch between cards and a list,
or to **Videos** for everything else you have opened. The first button in the title bar hides the panel.

In a storyboard, a click on a card selects its shot. Under **Not in the video** are the reference, pictures that were replaced and ones you
brought in. Click one to see it large, and press Use in shot to put it in; or drag any picture onto a shot on the timeline. **Import** adds
your own pictures (PNG, JPEG, HEIC, WebP, TIFF) or a song, and so does dropping them on the window. They are copied into the storyboard's
folder.

## Speech recognition

[TinyASR](https://github.com/dkaraush/tinyasr) by Telegram turns speech into words, for clips and live, in English, Spanish, Italian and
Portuguese. Other languages go to Apple's on-device model, which can also be picked for everything under Properties, Speech recognition. macOS
may have to download that model first.

TinyASR is Apache 2.0. [native/tinyasr/WHERE.md](../native/tinyasr/WHERE.md) says which version is included and why.

## Cleaning up the sound

Under Properties, Sound:

- **Remove noise** takes out fans, hiss, traffic and room noise with the voice isolation built into macOS. The strength slider blends it with
  the original; 100% keeps only the voice.
- **Cut low rumble** takes out what is below 75 Hz.
- **Even out loudness** lifts quiet passages, lowers loud ones and brings the speech to a target: Social -14 LUFS, Podcast -16, Audiobook -19
  or Broadcast -23. Peaks are held below -2 dB.

Or say "remove the background noise", "make the volume even" or "clean up the audio". The recording itself is never changed.

## Motion pieces

Say "make this a Relay reel" or "add motion graphics", or press Aa on the timeline and pick a Type in Properties. Relay is the one style so
far, with four pieces: a word behind your head, a number that counts up, a list whose items come in as they are said, and an end card. Each is
an ordinary title on the Effects track, so it can be moved, trimmed, restyled and undone. In the text box, rows are separated by " / ".

Pieces come with their own sounds, set a little under the speech. Turn one off in its Properties, set them all under Sound, or say "turn off
the sound effects".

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

Everything is in the menu bar too. Right-click a clip, shot, caption, title, zoom, cut, the music, a picture or a video to see what you can do
with it.

## Command line

The same editor without the window. Steps run in order:

```bash
"build/Blood Editor.app/Contents/MacOS/bloodeditor" edit talk.mp4 --cut-silences --ask "Make all captions white" -o out.mp4
```

| Step | What it does |
| --- | --- |
| `--ask TEXT` | A request, the way it is typed in the window |
| `--cut-silences` | Short for `--ask "remove silences"` |
| `--music FILE` | A song under the video |
| `--mark T,X,Y` or `T,X,Y,W,H` | A spot or a box for the next `--ask` |
| `--ops JSON` | Changes written the way the assistant answers with them, like `[{"op":"aspect","name":"1:1"}]` |
| `--undo`, `--redo` | Takes the last change back, or makes it again |
| `--still T,FILE.png` | The finished frame at T seconds |
| `--subtitles FILE.srt` | The captions as a subtitle file |
| `--timeline FILE.json` | The cuts, captions and effects exactly as they are played and exported |
| `--set NAME=VALUE` | Export settings: `short`, `fps`, `codec`, `mbps`, `kbps`, `captions`, `audio` |
| `-o OUT.mp4` | Exports |

It remembers a clip's edits between runs, like the window does. Here, requests that need an assistant always go to Claude Code. Storyboards open
only in the app.

## What is sent

Your clip, its sound and what the microphone hears stay on your Mac. The app's own code never connects to the internet. What leaves goes through
the assistant you picked, Claude Code or Codex, under your own account with it, and only for a request it is needed for.

**With such a request:**

- the request
- every word of the transcript and when it is said, and where the pauses are
- the clip's length and size, the settings of the edit, what is selected, and the file name of the music
- the last eight lines of the chat
- a picture of each spot you marked
- in a storyboard, its shots

Not the clip's own name or where it is.

**For a storyboard,** the description you wrote goes to the assistant. When pictures are drawn, the descriptions of the shots, the reference
picture and, for a shot that is drawn again, its earlier picture go to OpenAI, through Codex.

Claude Code is run without tools and without saving the session. Codex is run read-only, also without saving it. Neither can change anything
on your Mac: they answer with a list of changes, and the app checks each one before making it.
