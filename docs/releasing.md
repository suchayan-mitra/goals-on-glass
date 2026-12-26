# Release checklist

Version 0.6.0 is a development preview. Local debug and profile builds are for testing. This checklist describes work to complete before releasing to other people.

## Source release

- [ ] Choose a public project owner, enable private security reports and document a working contact. Check the project name and application IDs for the intended distribution.
- [ ] Review every tracked file, commit author and any Git history. Exclude debug binaries, private integrations, personal photos, account identifiers, local paths, OAuth values and signing files.
- [ ] Check [credits](credits.md), [NOTICE](../NOTICE), [LICENSE](../LICENSE) and dependency notices. Include all required attribution when distributing binaries.
- [ ] Run the [contributor checks](../CONTRIBUTING.md) from a clean checkout. Review CI results and pin workflow actions to audited revisions before allowing privileged jobs.
- [ ] Update version and build numbers in `pubspec.yaml`. Record known limitations, compatibility and test results alongside the release.

## Physical device checks

| Area | Exercise |
| --- | --- |
| Google TV and Android TV | Launch from Apps. Check focus, keyboard, overscan and all controls using only the remote. Test normal launch, Autoplay with an active board, standby, power cycle and no active cards. Describe the observed launcher behavior per device. |
| Optional Home app | Test on a dedicated device with permission to change Home. Verify initial opt-out, cancellation, unavailable role, Android confirmation, Home button, full reboot and reversal. Check that a normal phone install never registers a launcher candidate. |
| Phone browser | Scan the code on a real home network from Safari and Chrome. Send portrait and landscape images and text. Verify Done, timeout, a stale link, network loss and low storage. |
| Local changes | Add, edit, reorder and delete with the remote. Force-stop and reopen. Verify the board survives. Test offline playback and release of the wake lock on pause. |
| Companion | Test camera, library permission denial, app interruption, scheduling and text preview on Android and iOS. |
| Local sharing | Test both the browser and editor with a real QR code. Check cancellation, expiry, iOS camera permission, a first Android scan before Google Play services has its scanner, an Android phone without Google Play services, link paste, card updates, action state and TV-only settings. |
| Paired phone | Pair with the real QR code. Refuse and then allow the iPhone's local network question. Add, edit, reorder, hide and remove on the phone during a slideshow. Edit and remove on the TV. Change the TV's address in the router. Put the TV in standby, change a card, and open both again. Remove the phone on the TV. Repeat with a second phone. |
| Folder refresh | Verify restricted-scope consent, denial, an empty folder and changed or removed photos. Confirm that refreshing never publishes automatically. |
| Drive builds | Complete the [live pairing test](google-drive.md#pair-and-test). Try revocation, a failed publish, an offline restart, empty board, cache cleanup and account switching with separate test accounts. |

## Signing and distribution

Verify control of the intended package and bundle identifiers before registration. The development identifier is `org.goalsonglass.app`. Update the application, registrations, callback settings and docs together if it changes.

For Android, keep the release keystore outside the checkout and back it up securely. Next to it create `key.properties` with `storeFile` (an absolute path), `storePassword`, `keyAlias` and `keyPassword`, and point `GOALS_KEY_PROPERTIES` at that file when building. The ignored `android/key.properties` works too. Without either, the project has no release signing configuration. For a local-only distribution build, run `flutter build appbundle --release`. Verify the signing certificate and test the resulting build before submission. See [Android signing](https://docs.flutter.dev/deployment/android), [TV quality](https://developer.android.com/docs/quality-guidelines/tv-app-quality) and [local network protections](https://developer.android.com/privacy-and-security/local-network-permission) when changing target SDKs.

For iOS, configure the team's certificates, bundle identifier and provisioning profile in Xcode. Review camera and photo descriptions, plugin privacy manifests and applicable store disclosures. Test the signed archive on an iPhone. See [iOS distribution](https://docs.flutter.dev/deployment/ios).

For Drive builds, verify consent, privacy disclosures, data removal, Google client distribution rules, scopes and verification requirements for the actual release. Configure production registrations for each signed client. Compiled configuration can be extracted. Keep privileged secrets and personal tokens out of all builds. A local-only release can omit Drive entirely.

## APK for people who want to try the app

Commit the version, then run `GOALS_KEY_PROPERTIES=/private/folder/key.properties tool/release_apk.sh`. It builds the signed, multi-architecture APK from a temporary copy of the committed source, refuses a debug key or a file that names your home folder, and writes the APK and its checksum to `build/release/`. Test that file on a TV and a phone. Every release must carry the certificate listed under [Check the download](getting-started.md#check-the-download), or people cannot update.

Attach `goals-on-glass.apk` and `goals-on-glass.apk.sha256` under exactly those names to a [GitHub Release](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases). Link the release to installation instructions, tested devices, limitations and the source tag. State whether Drive is enabled. Keep local debug and device-specific profiling builds out of the public downloads. Warn early testers that changing signing keys can require a fresh installation and loss of local data.

Publishing source, distributing binaries and enabling a public Google integration are separate decisions.
