# Third-party software in Blood Editor

Blood Editor itself is under the MIT License, see [LICENSE](LICENSE). The app also contains:

- **TinyASR** by Telegram, which turns speech into words. Its source is in `native/tinyasr`, unchanged, and `build.sh`
  downloads its speech model. Both are under the Apache License 2.0, see [native/tinyasr/LICENSE](native/tinyasr/LICENSE).
  Telegram trained the model mostly on [YODAS v3](https://huggingface.co/datasets/espnet/yodas3) by ESPnet, CC BY 3.0.
  <https://github.com/dkaraush/tinyasr>
- **Silero VAD**, which tells speech from silence. `build.sh` downloads it too. MIT License, Copyright (c) 2020-present
  Silero Team, see [native/licenses/Silero VAD.txt](native/licenses/Silero%20VAD.txt).
  <https://github.com/snakers4/silero-vad>
- **Blood** standard library, runtime and UI packages. MIT License, Copyright (c) 2026 Anomaly. Blood's own notices are in
  its repository: <https://github.com/anomalyco/blood/blob/HEAD/THIRD-PARTY-NOTICES.md>

`build.sh` puts the full text of all of these licences in the app, in `Contents/Resources/Licenses`.

Not included: Claude Code and Codex. You install them yourself, under their own terms, and Blood Editor works without them.
