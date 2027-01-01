# TinyDictate

Fully offline voice dictation for macOS. Double-tap **⌘ Command** (or another key you choose), speak, double-tap again, and the text is typed into whatever input field has focus. Persian and English, with automatic language detection.

Built on [tinyasr](https://github.com/dkaraush/tinyasr). The models ship inside the app, so nothing is sent over the network.

<div dir="rtl">

## فارسی

تایپ صوتی کاملاً آفلاین برای مک. روی هر اینپوتی کلیک کنید، **دوبار ⌘** بزنید، صحبت کنید و دوباره **دوبار ⌘** بزنید. متن در همان اینپوت نوشته می‌شود. فارسی و انگلیسی پشتیبانی می‌شود و زبان را خودش تشخیص می‌دهد. هیچ داده‌ای از مک شما خارج نمی‌شود.

</div>

## Features

- **Offline**: speech recognition runs locally with tinyasr (about 0.2 s for a 5 s clip on Apple Silicon)
- **Persian + English**, auto-detected with `tinylid`, or pinned from the menu
- **Configurable trigger**: double-tap ⌘ (either side), right ⌘, left ⌘, ⌥, right ⌥, ⌃, ⇧ or 🌐 Fn
- Double-tap speed, start/stop sounds, launch at login
- **Esc** cancels a recording
- Pastes into the focused field and then restores your previous clipboard

## Install

Download `TinyDictate.zip` from [Releases](../../releases), unzip it and move `TinyDictate.app` to `/Applications`.

The app is not notarized, so macOS blocks it on first launch. Either right-click the app and choose **Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/TinyDictate.app
```

On first run, grant:

1. **Accessibility** (System Settings › Privacy & Security › Accessibility). This is needed for the global hotkey and for typing the text.
2. **Microphone**, when asked.

Requires an Apple Silicon Mac with macOS 13 or later.

## Build from source

Requires Xcode command line tools and [Rust](https://rustup.rs).

```bash
./build.sh
ditto build/TinyDictate.app /Applications/TinyDictate.app
```

`build.sh` clones tinyasr (source only), builds it, downloads the Persian, English, VAD and language-ID models once, and assembles an ad-hoc signed app. Each rebuild changes the signature, so after reinstalling you need to toggle TinyDictate off and on again under Accessibility.

## Layout

| File | Role |
|---|---|
| `Sources/main.swift` | Menu bar app, menu, recording flow, on-screen indicator |
| `Sources/HotkeyMonitor.swift` | Global double-tap detection for modifier keys |
| `Sources/AudioRecorder.swift` | Microphone capture, converted to 16 kHz mono |
| `Sources/Transcriber.swift` | tinyasr and tinylid wrapper |
| `Sources/TextInserter.swift` | Pastes into the focused field and restores the clipboard |

## License

Apache-2.0. tinyasr and its models are by [dkaraush/tinyasr](https://github.com/dkaraush/tinyasr) (Apache-2.0). The models were trained on YODAS (CC BY 3.0). Voice activity detection uses Silero VAD (MIT).
