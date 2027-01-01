# TinyDictate

Offline voice dictation for macOS. Double-tap **⌘**, speak, and the text is typed where your cursor is.
Speech recognition runs entirely on your Mac with [tinyasr](https://github.com/dkaraush/tinyasr)
(75 languages, ~30–38 MB per model). Only the model files are downloaded, from Hugging Face.

## Features

- **Double-tap ⌘** to start, double-tap again to stop and insert the text. **Esc** cancels.
- **Stops by itself** after a short silence (1–5 s, or off). It listens for words, not volume, so room noise doesn't keep it recording.
- **Live text** while you speak, then a more accurate full pass over the whole recording.
- **Languages**: download, update and delete models in Settings. Pick one, or let it auto-detect among the ones you downloaded.
- **Characters**: an animated character lives in the menu bar and the dictation window. It listens, thinks, celebrates and follows your cursor. Choose Mochi or one of five others (Snow, Lilac, Cocoa, Pebble, Blip) in Settings.
- Types into the active app (clipboard + ⌘V, restoring your clipboard afterwards), or only copies the text.

## Requirements

- Apple Silicon Mac, macOS 13 or later
- Xcode command line tools and Rust (`brew install rust`)

## Build

```bash
./build.sh
open build/TinyDictate.app
```

`build.sh` fetches the tinyasr source into `vendor/tinyasr`, builds `libtinyasr.a`, compiles the app and draws its icon.
On first launch, allow **Microphone** and **Accessibility** (System Settings → Privacy & Security), then download a language in Settings → Languages.

The app is ad-hoc signed, so macOS forgets the Accessibility permission after each rebuild: turn it off and on again in System Settings.

## Layout

| Path | What |
|---|---|
| `Sources/main.swift` | Menu bar app, dictation flow, silence auto-stop, Esc |
| `Sources/ASREngine.swift` | tinyasr / tinylid C API wrapper |
| `Sources/ModelStore.swift` | Model list, version rule, downloads |
| `Sources/AudioRecorder.swift` | Microphone → 16 kHz mono float |
| `Sources/Hotkey.swift` | Double-⌘ detection, Esc, text insertion |
| `Sources/Avatar.swift` | The characters (drawn in code), app icon |
| `Sources/MochiAvatar.swift` | Mochi driven by the dictation stages |
| `Sources/Mochi/` | Mochi's engine, from Coucou |
| `Sources/SettingsView.swift`, `Sources/HUD.swift` | Settings window, floating dictation window |

## License

TinyDictate's own code is under the Apache License 2.0 (`LICENSE`). tinyasr is Apache-2.0.

**Mochi** comes from [Coucou](https://github.com/Louis-CFM/coucou) by Louis Raillé. Its code in `Sources/Mochi/` is MIT
(`Sources/Mochi/LICENSE-coucou`), but the Mochi character itself (name, design, look, expressions, animations) is
© Louis Raillé and not covered by any open-source license (`Sources/Mochi/LICENSE-ASSETS-coucou.md`). It is used here
with the author's permission. If you fork or redistribute this app, remove Mochi or ask the author for permission.
