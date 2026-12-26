# Security and privacy

This is a development preview. Review a build's origin before installing it. Keep private photos off shared screens. Anyone with the remote can view or change local content. There is no PIN.

**Autoplay** can expose a saved board on app launch or return from standby. It starts off. The separate [TV startup](docs/startup.md) option can change what the Home button opens for this Android user if they approve it in the system dialog. Use it only on a display where that is appropriate. Keep access to the original launcher and Android settings.

## Local transfers

Only use **Add from phone** on a network you trust. The TV temporarily serves a page over **unencrypted HTTP**. People able to intercept or change local traffic may see the content or key, tamper with the page or submit cards. Keep the QR code out of photos, recordings, chat and bug reports. Do not expose the service through a router or tunnel.

- The TV listens on a private IPv4 address and a temporary port. The QR fragment contains a fresh 128-bit random key. The page removes the fragment and puts the key in the authorization header for uploads.
- A holder of the active key can add cards and music, update known card IDs and change playback settings. The ordinary upload code grants no read or delete access. After a transfer from the editor, the reply contains a random name for this display and fingerprints of the photos just sent. A copied link can remain in clipboard history. Close the session promptly. It checks the host, origin when supplied, key, size and media header. The TV decodes images before storing them.
- **Sync with phone** creates a separate key after TV confirmation. Holders can read every local card and its photos, edit cards and remove them. The app asks for review but a key holder can access this data directly. Never use this on public Wi-Fi or share that code. **Stop sync** revokes this extra key.
- Close the screen with **Done** after each transfer. Leaving the screen, sending the app to the background or reaching ten minutes ends the session. A card already being saved can finish. The link cannot be reused for a new session.
- Each board can hold 150 cards. A photo upload is limited to 16 MiB and 1920 pixels per side. A song is limited to 60 MiB, and a TV holds 30 songs and 500 MiB. A large batch can still exhaust storage. Keep originals and remove unwanted cards.

## Paired phones

Pairing is optional. A temporary code ends after ten minutes. A pairing lasts until someone removes it, so everything a paired phone and the TV exchange is encrypted.

- **A paired phone can read, change and remove every card on that TV**, including answers and hidden cards, whenever the TV app is on screen on the same network. Only pair phones whose owners you trust with the whole TV board.
- The TV makes its own key and certificate the first time it pairs. The code on its screen carries the certificate's fingerprint. The phone accepts that certificate and no other, over TLS 1.3, so another device that answers in the TV's place is refused before the phone sends anything.
- The pairing code works once, for two minutes, while the pairing screen is open. Five wrong tries close it. Keep it out of photos and recordings. Each phone then has its own random 256-bit key: in the Keychain or Android's protected storage on the phone, and only as a SHA-256 hash on the TV.
- The TV listens only while its app is on screen, it is not connected to Drive, and a phone is paired or being paired. It answers private IPv4 addresses, with the size limits of the temporary receiver, and slows down repeated wrong keys.
- While it listens it announces a random number and a port on the local network, so that a phone can find it after its address changed. Others on that network can tell that a Goals on Glass display is there. The number names no person and no board.
- **Show on TV** is a switch on every card on the phone. An automatic sync never sends a card with the switch off, nor how many there are. Words handed over by a host app start with it off. Sending with a temporary code is a separate choice: it sends the cards you check, and on the paired TV it switches them on.
- An automatic sync never deletes a card from a phone. A paired phone can remove cards from the TV. Removing more than three at once, or all of several, waits for a yes on the phone. A single card goes without a question. That question protects against mistakes, not against someone who has a paired phone's key.
- **Manage → Paired phones** on the TV removes a phone at once. **Your TV → Forget this TV** does it from the phone. Do this before you give away or lose either device. Clearing the TV app's storage revokes every phone.
- The TV's private key and the paired phones are kept in the TV app's storage without extra encryption, like the board. Someone who can read that storage could pretend to be the TV.

## Scanning a TV code

- **iPhone** reads the code with Apple's scanner on the phone. The app asks for the camera.
- **Android** uses Google's [code scanner](https://developers.google.com/ml-kit/vision/barcode-scanning/code-scanner), which is part of Google Play services. The app has no camera permission. Google says that the picture and the code are processed on the phone and not stored.
- Google's scanner library sends Google [usage and performance metrics](https://developers.google.com/ml-kit/android-data-disclosure), such as the phone model, app version, an identifier for this installation, timings and error codes. Google describes no way to turn this off. To avoid it, paste the TV link and never tap **Scan TV code**. The app starts the library only on that tap, and never on a TV.
- The app does not log a scanned code or save it. It is a key to the TV: see the limits above.

## Storage and Google accounts

The default app has no hosted account and no analytics service of its own. The Android code scanner described above sends Google usage metrics. The app stores board text and image copies in app storage, without additional file encryption. Device backups, screenshots, media pickers and OS diagnostics may retain data. Clear local content before transferring a device to someone else.

The [optional Drive build](docs/google-drive.md) uses Google authorization and `drive.file`. Do not share codes or accept unexpected pairing requests. Publishing uploads the selected board, replaces the previous manifest and sends obsolete app photos to Drive trash. Check the account shown before confirming. Treat that account and every authorized publisher as trusted. The TV keeps a local copy for offline playback and a refresh token in platform secure storage.

**Refresh photo folder** on the phone is optional. It requests the broader restricted `drive.readonly` permission after an explanation. Use the camera, picker or local upload to avoid this permission. The last source folder ID and image index are kept in phone app storage. Review changes before importing and review all cards before publishing. Playback filters and completed actions only affect display. A Drive publish includes the entire board, including answers and hidden cards.

**Disconnect** on the TV removes its Drive cache and saved grant from that TV. The separate local board remains. Phone sign-out retains local drafts. To stop account access, [revoke the connection at Google](https://myaccount.google.com/connections). Revoking access or deleting files remotely cannot erase copies already on offline devices.

## Reporting

On GitHub, use **Security → Report a vulnerability**. The report stays private between you and the maintainers. Please do not open a public issue for a security problem. For a private build contact its distributor directly. Include the version, device type and minimal reproduction with synthetic content. Keep tokens, QR links, addresses, private images and signing material out of issues and logs.
