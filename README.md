# Subtitry · Субтитры

Live, local captions in a floating macOS window. Built for following spoken Russian in calls and in-person conversations; English and automatic language detection are available too.

## Setup

Requires macOS 14 or newer, Xcode Command Line Tools, [whisper.cpp](https://github.com/ggml-org/whisper.cpp), and a compatible GGML model (about 1.6 GB for large-v3-turbo). A local Apple silicon build is tested; Intel is unverified.

1. Install `whisper-cpp` with Homebrew or build `whisper-server` using the upstream instructions.
2. Obtain `ggml-large-v3-turbo.bin` via the upstream model instructions. Put it in `~/Library/Application Support/Subtitry/models/`.
3. Run `./build.sh` and open `dist/Subtitry.app`. This local, ad-hoc signed build does not replace your installed apps. To rebuild, move the old bundle out of `dist` first.
4. Use the 💬 menu: **Звонок** captions system audio without adding a microphone feed; **Рядом** captions the microphone. For system audio, allow Screen & System Audio Recording in macOS Settings and restart. The microphone mode requests microphone permission separately.

For alternate locations, launch the executable directly with `SUBTITRY_MODEL` and/or `SUBTITRY_WHISPER_SERVER` set. The bundled app starts a local recognizer bound to IPv4 loopback (default port 8973, configurable through `SUBTITRY_PORT`). Models and binaries are not bundled. A single app instance is intended. Set `SUBTITRY_CPU_ONLY=1` when launching the executable to use CPU inference if GPU inference hangs.

## Privacy

Captured audio is sent to the local recognizer only. No audio is saved by Subtitry. Text export is off on every launch; enable **Сохранять текст разговора** in the menu to save transcripts deliberately. Logs and opted-in transcripts live in `~/Library/Application Support/Subtitry`; review them before sharing. The public build does not include the private room microphone integration.

Pause stops audio capture. Switching source or toggling transcript saving clears pending recognition and starts a new session.

## Smoke test

```sh
dist/Subtitry.app/Contents/MacOS/Subtitry --test-source-isolation
dist/Subtitry.app/Contents/MacOS/Subtitry --uitest
dist/Subtitry.app/Contents/MacOS/Subtitry --selftest /path/to/your-test.wav
```

The UI check builds the menu and caption panel without listening. The file test runs the same recognition pipeline without microphone or screen access. Live capture requires manual confirmation on your Mac.

## License

Application source: [MIT](LICENSE). The upstream recognizer and model have their own terms.

For a reproducible Russian fixture, run `./tests/synthetic-russian.sh` with the macOS Milena voice installed.
