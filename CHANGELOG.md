# Changelog

## 0.1.1

- Isolate pending capture and recognition across source switches and transcript boundaries.
- Pause now stops capture; resuming starts a fresh session.
- Add a source-isolation regression test that uses no live audio.

## 0.1.0 preparation

- System-audio and microphone captions with local recognition.
- Russian and English recognition and automatic language selection.
- Portable source build; text recording defaults to off.
- Removed private room-microphone integration and development-signing dependency.
