# Third-party notices

Helmdeck Mobile is released under the MIT License (see `LICENSE`). It bundles or
depends on the following third-party components.

## Vendored files

### Mermaid

- File: `apps/deck_mobile/assets/mermaid/mermaid.min.js` (Mermaid 11.15.0, browser bundle)
- Project: https://github.com/mermaid-js/mermaid
- License: MIT, Copyright (c) 2014 - 2022 Knut Sveidqvist
- Full license text: `apps/deck_mobile/assets/mermaid/LICENSE`

The bundle is self-contained and includes Mermaid's own dependencies. Their license
notices are preserved inside the file (see the "Bundled license information"
comments). This includes DOMPurify 3.4.0 (Cure53 and other contributors), released
under the Apache License 2.0 or the Mozilla Public License 2.0. It is used locally
to render diagrams offline; no diagram text is sent to an external service.

## Dart and Flutter packages

The app depends on packages from pub.dev, resolved in `apps/deck_mobile/pubspec.lock`.
Direct dependencies include `file_picker`, `flutter_markdown_plus`, `markdown`,
`path`, `flutter_secure_storage`, `image_picker`, `mime`, `mobile_scanner`,
`path_provider`, `record`, `flutter_local_notifications`, `cupertino_icons`, and
`xterm`. The core package (`packages/deck_remote_core`) uses `crypto`,
`cryptography`, and `web_socket_channel`. Each is distributed under its own
open-source license (BSD-3-Clause, MIT, or Apache-2.0 for these packages), and the
Flutter SDK is distributed under the BSD 3-Clause license.

Licenses of all packages included in a built app are collected by Flutter and shown
by `showLicensePage`. Run `flutter pub deps` or inspect each package on pub.dev for
the exact license of a given version.

## Fonts and icons

- `cupertino_icons` (MIT) provides the Cupertino icon font.
- Material Icons come from the Flutter SDK (Apache License 2.0).
