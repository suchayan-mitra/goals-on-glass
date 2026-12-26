# Goals on Glass

Turn a Google TV or Android TV into a personal vision board. Scan a QR code, send photos and short reminders from your browser, and choose when each card appears. Your TV keeps a copy for offline playback.

### [⬇ Download for TV and Android](https://github.com/suchayan-mitra/goals-on-glass/releases/latest/download/goals-on-glass.apk) · [Setup guide](docs/getting-started.md)

Created by **Suchayan Mitra** · [Apache 2.0](LICENSE)

![Goals on Glass on a TV with a mountain photograph, a Play demo button and local board controls](docs/television.png)

**Start with the TV.** The default build works without an account, a companion app, a cloud service or a subscription. The slideshow plays from local storage.

## Why I built Goals on Glass

I think in pictures. I wanted a screen on my desk that would remind me of what I was working toward whenever I looked up. A photograph, a line of text or a flashcard would do. I already had a TV and a phone. The part I cared about was how easy it would be to change what I saw each day.

[Google TV's Ambient mode](https://support.google.com/googletv/answer/10070821?hl=en) is a good way to show a Google Photos album while the TV is idle. I wanted to turn the screen on and get straight to a board I could edit from my desk. I wanted to type a thought once, choose when it should appear, and let it disappear when it had served its purpose.

Take a first 10K as an example. Put a photo of the finish line on the board. Add “Shoes on before breakfast.” Set that card to mornings through race day. The photo stays in rotation after the reminder expires.

That’s why the simplest version runs on the TV itself. Scan the code, add what matters today, and put your phone away.

— Suchayan Mitra

## First board

1. [Download the app](https://github.com/suchayan-mitra/goals-on-glass/releases/latest/download/goals-on-glass.apk) and [put it on your TV](docs/getting-started.md). Select **Play demo** to see the sample board. Press **Down** to return.
2. On a trusted home network, choose **Add from phone**. Scan the QR code with your phone camera. Keep that screen open.
3. Choose photos or type a short text card in the browser. Tap **Add to board**. The first addition replaces the untouched demo.
4. Choose **Done** on the TV, then **Play**. Open **Manage** to edit a card, add a caption, change its order or remove it.

The QR link accepts uploads for ten minutes. Local transfers use unencrypted HTTP. Use a network you trust and keep the code private. See [privacy and security](SECURITY.md).

| On the remote | During playback |
| --- | --- |
| Left / Right | Go back or forward one card |
| OK | Pause or resume |
| Up | Switch the music off or on. With a connected Drive board, refresh it |
| Down / Back | Return to TV controls |

## Show photos when the TV is idle

Open **TV startup → Screensaver settings** and choose **Goals on Glass** if Android lists it. This optional screensaver displays eligible photos from the local TV board. The [idle setup guide](docs/startup.md#show-photos-while-the-tv-is-idle) covers privacy, TV compatibility and how to switch back.

## Play music behind it

Open **Music** on the TV and choose one of three built-in tracks, or add your own songs from your phone with the same QR code as photos. Music plays during the slideshow and pauses with it. It is off until you choose something. See [background music](docs/getting-started.md#background-music).

## Start with the slideshow

Select **Autoplay off** once to switch it on. When Goals on Glass opens with an active card, the slideshow fills the screen immediately, with the controls hidden. Press **Down** or **Back** to edit. Autoplay starts off so that a shared TV never opts into displaying personal photos on its own.

For a dedicated screen, open **TV startup**. If Android offers **Choose Home app**, you can ask it to start Goals on Glass as Home. This changes what the Home button opens. Some Google TVs keep their own launcher. The [startup guide](docs/startup.md) explains standby, reboot, TCL's last-input setting, and how to undo the change.

## Pick a workflow

| Workflow | Where you edit | How changes arrive |
| --- | --- | --- |
| TV and browser | TV remote for editing, phone browser for adding | Directly over the local network |
| Phone editor | Standalone Android or iOS app, or the same editor inside a Flutter host | Pair once and changes appear by themselves over local Wi-Fi, or choose cards and send them |
| Personal Google Drive | Optional editor in a Drive-enabled build | Publish on the phone, then refresh on TV or let it check every 30 minutes |

The local board and the Drive cache are separate. A Drive-connected TV plays the published board and can keep its own playback settings. Disconnect to return to the editable TV board.

### What you can put on a board

Use **Photos** or the camera for pictures. Choose **Text** for a reminder. Add a **Flashcard answer** to reveal it halfway through the card. Mark a card as an **Action item** and use **Mark as done** to take it out of rotation. Group cards into categories such as Training or Study. Set a default duration, then give longer answers more time.

<p><img src="docs/phone.png" width="42%" alt="Phone editor with photo, text, camera and Send to TV controls"> <img src="docs/edit.png" width="42%" alt="Card preview, color, duration, flashcard answer and category"></p>

**Pair a phone** on the TV, once, and the phone editor keeps that TV up to date by itself whenever both apps are open on the same Wi-Fi. Each card has a **Show on TV** switch. The connection is encrypted and nothing goes through a server. See [keeping a TV up to date](docs/getting-started.md#pair-once-and-keep-the-tv-up-to-date).

**Send to TV** lets you pick individual cards. Scan the temporary TV code on a supported iPhone or an Android phone with Google Play services, or copy the link from the TV’s browser page. Repeat sends update matching cards and keep unrelated TV cards. See [sending from the editor](docs/getting-started.md#send-from-the-editor).

**Sync with phone** lets the phone editor retrieve existing TV cards, including browser uploads. The TV displays a separate code after confirmation. Review edits and deletions on the phone each time. [Learn how sync works](docs/getting-started.md#sync-shared-cards-in-both-directions).

**Google Drive** publishes the entire board. A separate, optional phone action can [refresh a photo folder](docs/google-drive.md#refresh-a-photo-folder) after additional consent. New folder contents reach the TV when you refresh on the phone and publish. There is no always-on folder watcher.

![Quote card on a pine background with a small orange sunrise](docs/quote.png)

## Build from source

This is a development preview. Ready-made builds are under [Releases](https://github.com/suchayan-mitra/goals-on-glass/releases). To make your own, use Flutter 3.41.4 with Dart 3.11.1, a compatible Android SDK and JDK 17. The [setup guide](docs/getting-started.md) includes installation, iOS, TV preview mode and troubleshooting.

```sh
flutter pub get
flutter analyze
flutter test
tool/install_tv.sh --build   # builds the app and installs it on your TV
```

Android uses the same binary on phones and TVs. It detects TV mode at launch. To preview the TV layout on a phone in landscape orientation, run `flutter run --dart-define=TV_PREVIEW=true`.

The built-in music is composed by [make_music.dart](tool/make_music.dart). Run `tool/make_music.sh` after changing it.

## Project guide

- [Design and screenshots](docs/design.md) show the TV, editor and player experience.
- [Architecture](docs/architecture.md) follows cards from input to storage to playback and explains startup.
- [Board format](docs/board-format.md) documents the versioned data contract and limits.
- [Drive setup](docs/google-drive.md) covers OAuth, permissions and publication.
- [Flutter integration](docs/integrations.md) shows how another app can open the editor with selected text.
- [Contributing](CONTRIBUTING.md) and [release checklist](docs/releasing.md) cover testing and distribution.
- [Security](SECURITY.md) describes the trust model and reporting process.

## License

The code is licensed under [Apache 2.0](LICENSE). See [NOTICE](NOTICE) and [third-party credits](docs/credits.md) for fonts, sample photography and dependency licenses.
