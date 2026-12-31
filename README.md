<p align="center">
  <img src="docs/images/banner.webp" alt="Blood Editor. A video editor you talk to. For Mac, written in Blood." width="100%">
</p>

Blood Editor is a native Mac app for videos of people talking. Drop in a clip and say what should change: "remove the pauses",
"make the captions bigger", "remove the background noise". It happens at once, you see what changed, and you can undo it.

Everything you can ask for can also be done by hand, on the timeline, in the transcript or in Properties.

**macOS 26 or later · Apple silicon · MIT license · written in [Blood](https://blood-lang.org/)**

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: no-preference)" type="image/avif" srcset="docs/images/film.avif">
    <img src="docs/images/film.webp" alt="The launch film. A voice is drawn as a heartbeat line. Asked to remove the pauses, the film closes the gaps and goes from 14 to 7 seconds. Then the noise goes, the captions grow and turn red, and the Blood Editor window shows the same edits." width="100%">
  </picture>
</p>

*Our launch film, silent here. The edits, the numbers and the window are the app's own. The heartbeat, the bloodstream and the bar
with the requests are drawn. [Download it with sound](docs/film.mp4?raw=true) (MP4, 9 MB, generated voice).*

> [!NOTE]
> **This is the first version, 1.0.0.** There is no ready-made download yet, so you [build it yourself](#install). Recording
> and spoken requests have been tested with made-up voices and a stand-in for the screen, but not yet with a real microphone.

## What it does

**Does what you ask.** Type a request, or press ⌘J and say it. Everyday requests run on your Mac. For the rest, Blood Editor asks
Claude Code or Codex, whichever you have, with your own sign-in.

**Shows what changed.** Every request is answered with a before and after, such as "Duration 14.0s → 7.0s". Compare with the original,
undo, or go back to an earlier version. The clip itself is never changed.

**Cuts by the words.** Select words in the transcript and press Delete. Pauses, filler words and repeats go with one click each.

**Captions every word.** The captions follow the speaker word by word. Start from one of eight looks, then restyle them all at once or
one at a time.

**Cleans up the sound.** It takes out fans, hiss, traffic and rumble, and evens out quiet and loud passages.

**Adds motion.** Zooms that find the speaker's face, titles, a word standing behind you, a number that counts up, a list that fills in
as you say it, and an end card.

**Records your screen.** Talk while you show something. Say "scratch that" and the bad take is cut for you. "Zoom in", "add a marker" and
"stop recording" work too.

**Plans a video before you make it.** Describe it and get a storyboard: a list of shots with captions, and a picture for each. Reorder and
retime the shots on the timeline, then export them as a video.

**Exports for where it's going.** Reels, Shorts, TikTok, YouTube or your own settings, from 720p to 4K, in H.264, HEVC or ProRes. Add a
subtitle file if you need one.

<p align="center">
  <img src="docs/images/window.webp" alt="The Blood Editor window: the video with a red caption, the conversation with the assistant beside it, and below them a timeline with captions, effects, video, sound and music" width="860">
</p>

## Just say it

<img src="docs/images/chat.webp" alt="A conversation in Blood Editor. Remove the pauses: duration 14.0s to 7.0s. Remove the background noise: off to 80%. Make the captions bigger: size 81 to 97. Make all captions red: white to red, with buttons to compare and undo." width="300" align="right" hspace="16">

These run on your Mac, without an assistant or the internet:

- "Remove the pauses"
- "Remove filler words"
- "Make all captions white and 15% bigger"
- "Move the captions slightly lower"
- "Remove the background noise"
- "Make the volume even"
- "Compare with the original"

For these, it asks Claude Code or Codex:

- "Zoom in when I say Blood Editor"
- "Keep only the part about what the app does"
- "Make it vertical for Reels"
- "Add a title at the start that says Blood Editor"

The assistant can't change anything itself. It answers with a list of changes, and Blood Editor checks each one before making it.

<br clear="right">

## What leaves your Mac

- **Never:** your clip, its sound and what the microphone hears. Speech is turned into words on your Mac, by
  [TinyASR](https://github.com/dkaraush/tinyasr) or by Apple's own model.
- **Only when a request needs the assistant:** the request, the words in the clip and when they are said, the settings of the edit, your last
  few messages, and a picture of any spot you marked. They go to the assistant you picked, through your own account.
- **Only for a storyboard:** your description goes to the assistant. If you have pictures drawn, the descriptions of the shots and the
  pictures they build on go to OpenAI, through Codex.

No account, no tracking and no update checks. [The guide](docs/GUIDE.md#what-is-sent) has the full list.

## Install

You need an Apple silicon Mac on macOS 26 or later, and three free tools. If you have one already, skip it.

1. Apple's command line tools:

   ```sh
   xcode-select --install
   ```

2. Rust, from [rustup.rs](https://rustup.rs).

3. Blood 0.0.28. [Have a newer Blood?](docs/BUILDING.md#a-newer-blood)

   ```sh
   curl -fsSL https://blood-lang.org/install.sh | sh -s -- --version 0.0.28
   ```

Then get the code and build it. The first build also downloads a 34 MB speech model.

```sh
git clone https://github.com/manish-raana/bloodeditor.git
cd bloodeditor
./build.sh
```

```sh
open "build/Blood Editor.app"
```

[Claude Code](https://claude.com/claude-code) and [Codex](https://openai.com/codex) are optional. Without them you have the everyday requests
and everything you can do by hand. Storyboards need one of them, and their pictures are drawn by Codex with your ChatGPT sign-in.

## First steps

<p align="center">
  <img src="docs/images/start.webp" alt="The first screen: What are you editing? Drop a video and describe your edit, or choose Edit a video, Record your screen or Plan a storyboard" width="640">
</p>

1. **Drop in a video** of someone talking, record your screen, or plan a storyboard.
2. **Say what should change,** or change it by hand.
3. **Press ⌘E** to export.

[**The guide**](docs/GUIDE.md) explains every part, with all the shortcuts and what you can say while recording.

Blood Editor also works without its window:

```sh
"build/Blood Editor.app/Contents/MacOS/bloodeditor" edit talk.mp4 --ask "Remove the pauses" -o out.mp4
```

## How it's built

**Blood decides, Apple's frameworks do the media work.** The window, the timeline, the rules of every edit and the understanding of requests are
written in [Blood](https://blood-lang.org/). Objective-C and Swift connect it to what macOS offers for video, sound, text and recording.

| Folder | Language | What's inside |
|---|---|---|
| `src/` | Blood | the window, the timeline, the edits and the requests |
| `native/` | Objective-C and Swift | playing, captions, motion, sound, export and recording |
| `native/tinyasr/` | Rust | TinyASR, Telegram's speech recognizer |
| `tests/` | Blood | the tests |

An edit is a small plan: which words are gone, where the zooms are, how the captions look. The preview and the export are made from the same
plan by the same code, so what you see is what you get.

[docs/BUILDING.md](docs/BUILDING.md) goes further: how the code is laid out, the tests, and how to make a disk image.

## Contributing

Bug reports and pull requests are welcome. Before you send a change, run the tests:

```sh
blood test
```

The most useful help right now is trying what we couldn't:

- recording with a real screen and microphone, and saying requests with ⌘J
- clips in languages other than English, and clips longer than ten minutes
- vertical and square storyboards with drawn pictures
- older Macs, such as an M1

Please keep private footage and transcripts out of issues.

## License

Blood Editor is under the [MIT License](LICENSE). Notices for the software it includes are in [THIRD_PARTY.md](THIRD_PARTY.md).
