TinyASR, Telegram's on-device speech recognizer, unchanged: https://github.com/dkaraush/tinyasr
at commit c2e03f26442ab2e4b9e14c3919a85eede2f86d84 (29 December 2026). Apache License 2.0, see LICENSE.
Commits before 29 December 2026 and version 0.1.0 on crates.io are GPL-3, so don't swap those in.

Only the source is here. `build.sh` gets the English model (32 MB) and the voice detector (2 MB) from
the same commit and checks them against the checksums of Telegram's copy at
https://huggingface.co/TelegramMessenger/TinyASR.
