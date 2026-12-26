# Embed the editor in another Flutter app

A host can show the same phone editor, preview and optional publish flow. Keep the host's own data and account permissions separate. The optional inputs are user-selected text and a host iOS OAuth client ID.

## Local development

Add a path dependency and run `flutter pub get`. Replace the path with the location of your checkout.

```yaml
dependencies:
  goals_on_glass:
    path: ../goals-on-glass
```

```dart
import 'package:goals_on_glass/goals_on_glass.dart';

// Inside a user-initiated handler with a mounted BuildContext.
await openGoalsOnGlass(context);

// Or open a draft. Cancelling the draft leaves the board unchanged.
await openGoalsOnGlass(context, selectedText: selectedPassage);

// Optional on iOS when the host has already registered its own client.
await openGoalsOnGlass(context, iosClientId: hostIosClientId);
```

Use one call per user action. Limit supplied text to 240 UTF-16 units. Handle `BoardFull` for a full board and `FormatException` for text that is too long. The host starts with an empty board in its own application support directory under `goals-on-glass`. Saving the card, sending selected cards over Wi-Fi and publishing to Drive are separate actions. A user who pairs a TV chooses which cards it shows, and **Show on TV** starts off for text supplied by the host. No host data is automatically collected. Do not send entire conversations or mailboxes to this entry point.

A paired TV is updated while the editor is open. To also deliver changes that were made while the TV was off, call this when the host app comes to the front. It returns at once unless a TV is paired and changes are waiting. It shows nothing and never throws.

```dart
unawaited(syncBoardWithTv());
```

### Host setup

- Target Android API 24 or later. Include network access in the host manifest for Drive. Respect the host's Android lost-image recovery policy.
- On iOS, provide camera and photo library purpose strings and configure the sign-in callback scheme in the host target when using Drive.
- Declare DM Sans and DM Serif as host fonts with paths to real files relative to the host pubspec. For a vendored copy use `vendor/goals_on_glass/assets/DMSans.ttf` and `vendor/goals_on_glass/assets/DMSerifDisplay.ttf`. Preserve their license files.
- For iOS transfers, add a local network purpose string and local networking allowance as in [Info.plist](../ios/Runner/Info.plist). To scan in the editor, add [BoardScanner.swift](../ios/Runner/BoardScanner.swift) to the host Runner target and register it as in [AppDelegate.swift](../ios/Runner/AppDelegate.swift). The [VisionKit scanner](https://developer.apple.com/documentation/visionkit/scanning-data-with-the-camera) requires iOS 16 or later and supported hardware. Link paste works without it. To find a paired TV after its address changed, add [TvFinder.swift](../ios/Runner/TvFinder.swift) in the same way and list `_goalsonglass._tcp` under `NSBonjourServices`.
- To scan in the editor on Android, add [BoardScanner.kt](../android/app/src/main/kotlin/org/goalsonglass/app/BoardScanner.kt), its dependency from [build.gradle.kts](../android/app/build.gradle.kts) and its manifest entry, and register the channel as in [MainActivity.kt](../android/app/src/main/kotlin/org/goalsonglass/app/MainActivity.kt). Tell your users about [Google's metrics](../SECURITY.md#scanning-a-tv-code). Without it the button reports that the scanner is unavailable, and link paste works.
- To use Drive, register the host's actual bundle ID or package name and signing certificate with the same board project as its TV client. Only combine clients belonging to the same application and trust boundary. A private fork should use its own project and TV build. Configure [OAuth](google-drive.md) for the host. A separate email grant cannot authorize Drive.
- The editor uses the process-wide Google Sign-In singleton. A host that already configures that plugin should coordinate initialization and sign-out, or call the lower-level interface with its own token instead. Test in the host before distribution.

## For other publishers

The package exports `Board`, `Slide`, `BoardStore`, `Cloud`, `Drive` and `BoardSync`. For an existing editor, build a validated [v1 board](board-format.md) and stage each local PNG with `BoardStore.addPhoto`. Pass an authenticated HTTP client and a short-lived Drive access token to `Drive`. Use `BoardSync.publish` only after the user explicitly approves replacing that account's current board. Close the HTTP client when done.

The public project has no dependency on any private host. Applications with different Google Cloud projects cannot assume shared `drive.file` permissions across projects.
