# Contributing to Goals on Glass

Start with the [setup guide](docs/getting-started.md), [design](docs/design.md) and [architecture](docs/architecture.md). The default app should work offline with an ordinary TV remote. Preserve the option to use the phone browser without installing anything or creating an account.

## Local checks

The reference toolchain is Flutter 3.41.4, Dart 3.11.1, JDK 17 and Android SDK 36. Run from the repository root.

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --debug --no-pub
```

The tests use fixtures, temporary storage, a loopback server and fake Drive responses. They require no sign-in. To regenerate the UI pictures, run `flutter test --no-pub --dart-define=CAPTURE=true test/widget_test.dart` and inspect the changes in `docs/`. Use demo content only.

## Proposing a change

- Describe the user action, expected result and devices tested. For layout changes, check focus from a remote and a narrow phone screen.
- Cover changed behavior with a regression test. Include offline and failure cases when storage or networking changes.
- Preserve existing [board data](docs/board-format.md). Document migration steps and backwards compatibility before changing the format.
- Keep signing keys, live OAuth configuration, personal data and debug builds out of Git. Follow the [security guide](SECURITY.md) for sensitive reports.
- Include sources and license terms for new assets. Submit only changes you can contribute under the project's [Apache 2.0 license](LICENSE).

Before distribution, follow the [release checklist](docs/releasing.md).
