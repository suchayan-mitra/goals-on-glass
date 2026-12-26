# Set up Goals on Glass

## Install on Android TV or Google TV

Use a TV, smart monitor or HDMI box running Android TV or Google TV with Android 7.0 (API 24) or later. An ordinary monitor can use a compatible HDMI box. A Fire TV running Vega OS, Samsung Tizen and LG webOS cannot run this Android app directly.

**[Download the latest APK](https://github.com/suchayan-mitra/goals-on-glass/releases/latest/download/goals-on-glass.apk)**. The same file is the TV app and the Android phone editor. If you use an HDMI box or stick, that device runs the app, so install it there. For an iPhone, see the [optional mobile editor](#optional-mobile-editor).

### From a computer over Wi-Fi

This needs a Mac or Linux computer with [Android SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools). The TV needs **Wireless debugging**, which Android's [wireless pairing instructions](https://developer.android.com/tools/adb#wireless) specify for Android 13 or later on TVs. Menu names vary by manufacturer.

1. Join the same trusted Wi-Fi on both devices. On the TV open **Settings → System → About**. Select **Android TV OS build** [seven times](https://developer.android.com/studio/debug/dev-options) to reveal developer options.
2. Open **Settings → System → Developer options → Wireless debugging** and turn it on.
3. On the computer, get the [install script](../tool/install_tv.sh) and run it. It downloads the app, finds the TV and asks before it installs.

   ```sh
   curl -fsSLO https://raw.githubusercontent.com/suchayan-mitra/goals-on-glass/main/tool/install_tv.sh
   bash install_tv.sh --download
   ```

4. The first time, the script asks you to pair. On the TV choose **Pair device with pairing code**, then type the address and the six-digit code from that pop-up. Do not share the code.
5. Check the TV's name on the computer and answer `y`. The script installs the app and opens it.
6. Turn wireless debugging off. If desired, select the paired computer on the TV and choose **Forget**. Photos and playback work with debugging off.

To update later, run the last command again. It updates in place, so the cards on the TV stay. The script never uninstalls an app, accepts only private network addresses, and checks that the file on the TV is the one it sent. `bash install_tv.sh --help` lists its options, such as `--no-open` for a TV somebody is watching.

### From a USB drive

1. Copy the APK to the top level of a USB drive the TV can read. Eject it and insert it into the Google TV device's data-capable USB port. If asked to erase or format the drive, cancel. The TV's own USB socket usually cannot transfer files to an HDMI box.
2. Open a file manager on Google TV. If needed, get a trusted TV file manager from the Play Store. Navigate to the USB drive and open the APK.
3. If prompted, select **Settings** and allow **Install unknown apps** for that file manager only. Return to the APK and choose **Install → Open**. Turn the file manager's installation permission back off when finished. Only allow a package you built or trust. See the [Android TV sideloading guide](https://www.androidauthority.com/sideloading-apps-on-android-tv-1189896/).

Once installed, launch **Goals on Glass** from the TV apps row and choose **Add from phone** to send pictures.

### On an Android phone

Open the download link on the phone, then open the file. Android asks you to allow installs from your browser. Allow it, install, and turn that permission back off. Android may warn that it does not know the developer, because the app is not on the Play Store.

### Check the download

Each release lists the SHA-256 of its APK. Compare it with `shasum -a 256 goals-on-glass.apk`. Every release is signed with the same certificate, whose SHA-256 is:

```text
0178a040067c584b1a54a869339a11c07680675b49f149806181d45087f1da95
```

### Build it yourself

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.41.4, the [Android tools](https://docs.flutter.dev/platform-integration/android/setup) with Android SDK 36, and JDK 17. `flutter doctor -v` says what is missing. In the project folder run:

```sh
tool/install_tv.sh --build
```

Your build is signed with the Android debug key of your computer, not the release key. **A build and a download cannot update each other**, and neither can builds from two computers. If the script reports a different key, keep the installed app until you have saved its cards: removing it deletes them. On a Mac you can double-click [Install on TV.command](../tool/Install%20on%20TV.command) once the app is built.

### The same steps by hand

The script runs these [adb](https://developer.android.com/tools/adb) commands. With a downloaded APK, skip the first two and set `APK` to that file. Replace the addresses with the ones on your TV. The pairing pop-up and the main **Wireless debugging** screen show different ports.

```sh
flutter pub get
flutter build apk --profile

adb mdns services                      # lists TVs with Wireless debugging on
adb pair 192.168.1.40:41234            # first time only, then type the code
adb connect 192.168.1.40:37123
adb devices -l                         # check that this is your TV

APK=build/app/outputs/flutter-apk/app-profile.apk
adb -s 192.168.1.40:37123 install -r "$APK"      # -r keeps the cards
adb -s 192.168.1.40:37123 shell dumpsys package org.goalsonglass.app | grep versionName
adb -s 192.168.1.40:37123 shell am start -n org.goalsonglass.app/.MainActivity
adb disconnect 192.168.1.40:37123
```

A profile build plays as smoothly as a release and needs no signing key of your own. A box that reports itself as a tablet may show the phone UI. Add `--dart-define=TV_PREVIEW=true` to the build command to force the TV UI on that device.

## Send a photo without installing a phone app

Select **Add from phone** and keep that TV screen open. Scan the QR code in the normal camera app. Use the file picker to select one or more pictures. If the phone exposes Google Drive as a file location, you can select individual downloaded pictures there too. The browser sends a resized copy of each photo. Text in the text box becomes its own card. To put words over a picture, edit that picture on the TV.

Tap **Add to board** once and wait for the count. Select **Done** on the TV when finished. To send more later, scan a fresh code. The browser form adds content. Anyone with the active link can also use the editor to update matching cards and playback settings. To share the whole local board, use the separate sync code below.

**No phone nearby?** Select **Manage → New text card** and type with the TV keyboard. Press **Back** to close the keyboard, then press **Up** until **Add** is highlighted. Up leaves the text box from the start of the text and Down leaves it from the end. Select **Add**, then return to **Play**.

## Background music

Open **Music** on the TV home screen. Each choice plays at once, so you can pick by ear. **Quiet**, **Medium** and **Full** set how loud it is next to other apps. The TV's own volume still applies.

- **Built in:** First light (piano), Still water (slow strings, bells and waves) and Evening glow (electric piano), or all three in turn. Each loops without a gap you would notice.
- **Your own songs:** choose **Add from phone** on that screen, or on the home screen. Scan the code, pick files under **Background music** and tap **Add to board**. Then select **Done** on the TV.

The TV takes MP3, M4A, AAC, WAV, FLAC and OGG files up to 60 MB each. It holds up to 30 songs, 500 MB in all. On an iPhone the songs must be files, for example in **Files**. Songs from Apple Music and Spotify are copy-protected and cannot be sent. Only use music you have the right to play where the TV stands.

Music plays only during the slideshow. It pauses when you pause, when another app takes over and when no card is scheduled. Press **Up** during playback to switch it off until the slideshow starts again. The screensaver is silent. Songs stay on this TV: they are not part of the board, so paired phones, sync and Drive never see them.

## Daily use

- Under **Manage**, choose a card to edit its text, colors, photo fit, time window and last active day. The up arrow beside a card moves it one place earlier. The trash button asks before removing it.
- Choose **Playback** to set 3 seconds to 30 minutes per card, shuffle or disable fading. A 2-minute interval is a good starting point for a desk.
- A TV uses its own clock. A card displayed through Friday remains eligible until the end of Friday. Expired cards stay in the editor.
- **Clear board** clears the local TV board. Keep original photos somewhere safe. Uninstalling or clearing app storage also removes local cards.

## Startup and sleep

Select **Autoplay off** on the TV menu to switch it on. It remembers this setting on this TV. The next time Goals on Glass opens with an active card, it shows just the slideshow. Press **Down** or **Back** to reach the menu. Waking from standby can resume an existing slideshow. A full reboot starts the TV's configured Home or input.

For hands-free power-on, read the [startup guide](startup.md) before choosing **TV startup**. Android controls whether this device accepts a different Home app. The stock launcher stays installed. No PC, USB debugging or background service is needed to play the board.

During active playback the app requests that the display stay awake. A device sleep timer or panel protection may still apply. Pausing releases the keep-awake request. Avoid prolonged static images.

## Optional mobile editor

On Android phones the same APK opens the editor. [Install it from the download](#on-an-android-phone). Add photos from your library, take a picture or create a text card. Drag the handle to reorder and use the card menu to remove. **Play** on the top card previews the board locally. A picture taken with the camera button is saved only on this board, so removing its card deletes the picture. Pictures chosen from your library stay there. To publish an entire board to a TV, follow [Drive setup](google-drive.md). The normal TV browser workflow does not require this editor.

There is no iPhone download, because Apple does not allow installing one this way. To build it on macOS with [Flutter's iOS tooling](https://docs.flutter.dev/platform-integration/ios/setup), Xcode and CocoaPods installed, run `flutter pub get`, then `cd ios && pod install`. Open `Runner.xcworkspace`, set your own signing team and unique bundle identifier, and run on a physical phone. Once signing is set, `flutter devices` lists the phone and `flutter run --release -d DEVICE_ID` installs the app without Xcode. The iOS app is a companion editor. Apple TV is outside this release.

### Pair once and keep the TV up to date

Use version 0.5.0 or later on both the TV and the phone. No Google sign-in is needed. A TV connected to Drive does not pair, because it already shows a board from there.

1. On the TV choose **Pair a phone** and leave the code on screen. It works once, for two minutes.
2. In the phone editor tap **Send to TV**. If it says **Your TV** there, this phone already has one: tap that, then **Send with a code**. On a supported iPhone, or an Android phone with Google Play services, choose **Scan TV code**. Otherwise read the code with your phone's camera app, copy its text and paste it in the editor. If that app shows no text for this code, use any QR reader that does. Tap **Pair with this TV** and read what a paired phone can do.
3. Check the cards the TV may show. The others stay on the phone unless you send them yourself with a code. You can change this later with **Show on TV** on each card.

From then on, use the board as usual:

| You do this | What happens |
| --- | --- |
| Add, edit or reorder a card on the phone | The TV shows it a few seconds later. A running slideshow carries on from the same card. |
| Remove a card on the phone, or switch off **Show on TV** | It goes from the TV too. More than three at once, or all of several, waits for your yes. |
| Edit a card on the TV, or add one from the browser page | It is on the phone the next time the editor is open there. |
| Remove a card on the TV | It stays on the phone, with **Show on TV** off. |
| Change something while the TV is off | The editor says **2 changes waiting for the TV**. They go across the next time both apps are open. |

**Both apps must be open on the same Wi-Fi at some moment.** A phone cannot reach a TV whose app is closed, and the phone editor does not run in the background. The line under **My board** says where things stand. Tap it, or the two circular arrows, to update now.

If the same card changed on both, the TV's version takes its place and the phone's version is kept next to it with **Show on TV** off. If a card was removed on the phone but edited on the TV, the edited card comes back. The order of shared cards follows the phone. Playback settings stay separate on each device.

A phone keeps one TV up to date, and a TV accepts up to five phones. **Manage → Paired phones** on the TV removes a phone. **Your TV** on the phone changes the selection or forgets the TV. **Send with a code** there is for another TV. If you send cards to the paired TV that way, they are switched on. **Sync with phone**, below, is for a TV this phone is not paired with. After reinstalling the phone app, pair again: the cards on the TV come back to the phone, and an empty phone does not empty the TV.

### Send from the editor

Use version 0.4.2 or later on both the TV and the phone. An older TV refuses cards set to 3 or 4 seconds and cannot link the cards you send for later syncs. No Google sign-in is needed.

1. On the TV’s local board, choose **Add from phone**. Leave the code visible.
2. In the phone editor tap **Send to TV**, or **Your TV → Send with a code** if this phone already has one. On supported iPhones, and Android phones with Google Play services, choose **Scan TV code**. The first scan on Android needs internet while Google Play services downloads its scanner. Allow the camera and local network prompts if requested. The editor waits for your answer to the network prompt, then connects.
3. To use the link instead, scan with your regular phone camera, open the page, expand **Send a board from the app**, then tap **Copy TV link**. Paste it in the editor. Check that the destination is your TV. Keep this temporary link private.
4. Select the cards to send. No cards are selected initially. Each includes its answer, schedule, completion state and per-card time. Turn on **Use phone playback settings on TV** if you also want the phone defaults, transitions, shuffle and category filter.
5. Tap **Send** and wait for confirmation. Select **Done** on the TV, then **Play**. A repeated send updates matching IDs and places those cards at the end, in the order you chose on your board. The untouched demo disappears. Other TV cards stay in place.

The basic send does not remove TV cards. To link cards and sync removals, use the separate session below.

### Sync shared cards in both directions

This is for a TV this phone is not paired with. A paired TV syncs by itself.

1. Use version 0.4.2 or later on both devices. Choose **Add from phone** on a TV with local cards, then **Sync with phone**. Read the warning and choose **Show sync code**. Use only your trusted home network.
2. Open the phone editor and tap the two circular arrows (**Sync TV**), even if your phone board is empty. If this phone has another TV, use **Your TV → Send with a code** instead. Scan the new code or paste the private sync link. Choose **Review TV sync**.
3. Review counts on both devices, including deletions. Choose **Sync now** to import existing TV cards, including browser uploads, into the phone editor. Choose **Done** on the TV to end access.
4. Edit or delete linked cards on either device and repeat the sync to apply those changes. Cards you sent with the ordinary code are linked as well. If a sync would delete cards, it asks about that first. Choose **Keep them** to bring TV cards back to the phone, or to leave phone cards on the phone only. For brand-new phone cards, explicitly select and send them first using the ordinary upload code. Playback defaults and card order remain local.

This sync runs on request. No connection stays open after it. Conflicting edits keep both versions on the phone. If an edit conflicts with a deletion, the edited copy survives. If an upload arrives during review, repeat the sync. A new source image replacing a linked photo needs an explicit send.

### Flashcards, actions and timing

- Enter a question or add a photo, then add a **Flashcard answer**. A 10-second card shows the front for five seconds and the answer for five. The flip icon switches the preview. A single flashcard repeats.
- Turn on **Action item** for a reminder. From the card menu choose **Mark as done** or **Reopen action**. You can also edit the Completed checkbox. Completed actions are saved but skipped. Re-send or publish changes to update the TV.
- Enter an optional category. Set **Play category** in Playback to focus on one category or choose **All cards**. Categories are case-sensitive. Scheduling uses the display’s local time.
- Choose the default in **Playback settings** on the phone or **Manage → Playback** locally on the TV. A card’s own **Show for** value takes precedence. The choices range from 3 seconds to 30 minutes.
- A Drive-connected TV offers **Playback** directly. Save overrides for this screen or choose **Use phone settings** to restore the published defaults. A filter affects playback only. A Drive publication includes hidden cards too.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| QR page will not open | Use the same trusted network. Disable guest client isolation by using a normal home network. Check local network permission, VPN routing, multiple adapters and the ten-minute timeout. A simulator's private network may be unreachable from a phone. |
| Page says to scan again | Refreshing the browser clears the temporary access key. Scan the current code again. |
| Photo fails | Try a JPEG or PNG that opens in the browser. Some browsers cannot decode HEIC. Check free space and the 150-card limit. The page sends the other photos and names the ones that failed. Tap **Add to board** again to retry only those. |
| Music will not add | Use an MP3 or M4A file up to 60 MB without copy protection. Keep the phone page open until it says the song was added. Remove songs under **Music** if the TV is full. |
| No sound | Check the TV's volume and output, then **Music** on the TV home screen. If another app took over the sound, pause and resume the slideshow. |
| “Not linked for sync” after sending | The cards are on the TV. Send them again with the same code to link them. If the message returns, update the app on the TV. Until then, syncing a card you edited keeps both versions. |
| “Scanner unavailable” on Android | The scanner is part of Google Play services, which downloads it the first time. Connect to the internet, update Google Play services and try again. If it has no camera access, allow the camera under **Settings → Apps → Google Play services → Permissions**. Pasting the TV link works without the scanner. |
| Phone editor cannot find the TV | Leave the code open on the TV. On iPhone check **Settings → Privacy & Security → Local Network**. A code that has ended needs a fresh scan. |
| Changes stay “waiting for the TV” | Open Goals on Glass on the TV and use the same Wi-Fi. If this phone was removed on the TV, or the TV app's storage was cleared, pair again: a TV with no paired phone does not answer, so the phone cannot tell. Close **Add from phone** and **Manage** there. On iPhone check **Settings → Privacy & Security → Local Network**. A guest network can keep devices apart. If the router gave the TV a new address, an iPhone looks for it again by itself. An Android phone needs to pair again. |
| “The TV forgot this phone” | The phone was removed under **Manage → Paired phones** while another phone is still paired. Pair again. |
| “The TV is out of space” | Remove cards on the TV or free storage there. The phone tries again about once a minute, or at once when you tap the two circular arrows. |
| “This board cannot be opened” | Update the app first. **Start a new board** sets the old one aside in app storage. It is not deleted, but this version cannot show it. |
| Nothing scheduled | Edit an end date or switch a card to Any time. Check the TV's time zone. |
| No Connect Drive option | The default build is local. Follow the optional OAuth guide to configure a Drive build. |
| Changes missing after publishing | Confirm the same account and Cloud project on both clients. Press Up in the player. Check the status on the TV home screen. |
