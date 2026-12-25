# Helmdeck Mobile

Helmdeck Mobile is the phone companion for [Helmdeck](https://github.com/Iwasherd/helmdeck),
a desktop app for working with AI coding agents. Pair your phone with one or more
computers running Helmdeck, then follow and steer your agent sessions from anywhere:
read chats, send messages, browse project files, review changes, and use the project
terminal.

The app is a native Flutter client. It talks to Helmdeck Desktop through Helmdeck's
end-to-end encrypted relay protocol and does not embed the desktop web UI.

> Status: early. The app targets iOS first; the repository currently contains only
> the iOS platform project.

## Features

- **Pairing by QR code** with a short-lived code from Helmdeck Settings (manual
  paste is available as a fallback). Add several computers and keep them connected
  at the same time.
- **Chat with agents** per project: send messages and images, interrupt a running
  turn, answer agent questions, and switch between Codex and Claude Code.
- **Attachments of any size**: photos, videos (also recorded in the app), and files.
  Large ones upload in parts, continue after a lost connection, and reach the agent
  as project files.
- **Model picker** backed by the selected computer's live model catalog.
- **Rich messages**: Markdown, tappable links, text selection, copy as text or
  Markdown, and per-block copy buttons for code.
- **Attachments and previews**: images, PDFs, videos (MP4/MOV/M4V), HTML pages and
  Markdown documents linked by the agent open in native viewers.
- **Diagrams and widgets**: Mermaid diagrams (flowcharts, sequence diagrams, and
  more) and interactive ```` ```widget ```` blocks render on the phone. Mermaid is
  bundled and runs locally, so diagram text is never sent to a rendering service.
- **Voice dictation** streamed to the speech-to-text (Whisper) service running on
  your computer, with a language picker.
- **Projects and worktrees**: list projects, add an existing folder, create a new
  project, and create git worktrees from the phone.
- **Files and Changes tabs**: browse project files and review git status and diffs.
- **Terminal tab**: attach to the project's desktop terminal (ANSI colors,
  key bar with Ctrl+C, Tab, Escape and arrows, copy and paste).
- **Token usage dashboard** for Claude and Codex.
- **Notifications** when an agent finishes a turn.
- **Reliable sync**: a durable local outbox for unsent messages, an ordered event
  journal with catch-up after reconnects, and snapshot fallback.

Some features need a recent Helmdeck Desktop version (for example model selection,
PDF/video transfer, and dictation); older versions show an update message.

## Repository layout

```
apps/deck_mobile/          Flutter app (UI, app state, native iOS helpers)
packages/deck_remote_core/ Pure Dart: pairing, crypto, relay transport, RPC client
docs/                      Design notes (transport and reliability)
tool/                      Helper scripts (iOS release verification)
```

## Requirements

- Flutter (stable channel) with Dart 3.10 or newer
- For iOS builds: macOS with Xcode and CocoaPods; iOS 15 or newer on the device
- A computer running [Helmdeck](https://github.com/Iwasherd/helmdeck) with remote
  access enabled

## Build and run

```sh
cd apps/deck_mobile
flutter pub get
flutter run        # pick a connected iPhone or the iOS Simulator
flutter test
```

The pure Dart core has its own tests:

```sh
cd packages/deck_remote_core
dart pub get
dart test
```

Before installing a device release build, run `bash tool/verify_ios_release.sh`
from the repository root. It checks the app, all embedded frameworks, and the
signature. Flutter's native-assets cache can retain a simulator
`objective_c.framework` after simulator tests even when `flutter build ios --release`
succeeds. If verification fails, run `flutter clean`, `flutter pub get`, and the
release build in `apps/deck_mobile`, then verify again before installing.

The bundle identifier in the iOS project is a placeholder (`com.example.deckMobile`).
Set your own identifier and signing team in Xcode before running on a device.

## How pairing works

1. In Helmdeck Desktop, open Settings and show the pairing QR code. It contains the
   relay address, the computer's ID, and a short-lived pairing secret.
2. In Helmdeck Mobile, tap **Add computer** and scan the code.
3. The phone and the computer exchange device credentials through the relay. The
   phone stores them in the iOS Keychain.
4. From then on the phone reconnects with its device credentials. All requests and
   events are encrypted end to end (AES-256-GCM with per-context keys), so the
   relay only forwards ciphertext. Devices can be revoked from the desktop.

See [docs/transport.md](docs/transport.md) for the transport and reliability design.

## Chat links, previews, and diagrams

- Tap a Markdown link or web address to open it; web pages open in the in-app
  browser. Project files open from the computer that sent the message, including
  relative paths, absolute project paths, and `file://` links. Files must be inside
  the selected project. Large files download in parts, so their size is limited
  only by free space on the phone.
- Agents can deliver files with `[Report](output/report.pdf)`,
  `![Chart](output/chart.png)`, `[Video](output/clip.mp4)`, or
  `[Preview](output/report.html)`. They appear as tappable attachments. HTML pages
  run in an isolated, non-persistent web view.
- ```` ```mermaid ```` blocks render as diagrams (iOS 14+). Tap one for a pinch-to-zoom
  view; the toolbar can show or copy the source. Invalid diagrams keep their source
  visible.

## Contributing

Issues and pull requests are welcome. Please run `flutter analyze` and
`flutter test` in `apps/deck_mobile` before submitting a change.

## License

Helmdeck Mobile is released under the [MIT License](LICENSE). Bundled third-party
components are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
