# Architecture

The application has one Flutter renderer, a phone editor and a TV interface. Playback reads a local board. Network code runs during a temporary upload session, between a TV and the phones paired with it, or when the user chooses Drive.

```mermaid
flowchart LR
  B[Phone browser] -->|Temporary link over LAN| R[TV receiver]
  R --> L[(TV local board)]
  T[Remote editor] --> L
  A[Optional mobile editor] --> P[(Phone board)]
  I[Flutter host app] --> A
  F[Optional Drive photo folder] -->|Review import on phone| A
  P -->|Selected cards| R
  P <-->|Paired phone, TLS| H[TV host]
  H <--> L
  P -->|Publish| D[(User's Google Drive)]
  D -->|Pull on TV| C[(TV Drive cache)]
  C --> V[Player]
  L --> V
  P --> V
  V --> U[Artwork renderer]
```

## Boundaries

| File | Responsibility |
| --- | --- |
| [main.dart](../lib/main.dart) | Select the interface from Android UI mode, Leanback capability or the preview override. Locate app storage. |
| [goals_on_glass.dart](../lib/goals_on_glass.dart) | Own board state, user actions, connection lifecycle, optional embedding and foreground checks. |
| [board.dart](../lib/data/board.dart) | Define a slide, a board, validation and schedule eligibility. |
| [store.dart](../lib/data/store.dart) | Store immutable photos by SHA-256, save the current JSON and remove unused files. |
| [receiver.dart](../lib/data/receiver.dart) and [send.html](../assets/send.html) | Handle local uploads and optional separately authorized sync. The phone runs the page directly from the TV. |
| [music.dart](../lib/data/music.dart) and [BoardMusic.kt](../android/app/src/main/kotlin/org/goalsonglass/app/BoardMusic.kt) | Keep a TV's songs and choice beside the board, not in it. Play them with Android's own player, with fades and audio focus. |
| [local_share.dart](../lib/data/local_share.dart) | Validate temporary destinations, stage photos, merge selected cards and apply optional settings. |
| [tv_sync.dart](../lib/data/tv_sync.dart) | Link sent cards to a display, compare both boards and apply reviewed changes. |
| [pairing.dart](../lib/data/pairing.dart) | Read the pairing code and keep the records of a pairing: the TV's certificate, port and phones, and the phone's record of its TV. |
| [tv_host.dart](../lib/data/tv_host.dart) and [tv_channel.dart](../lib/data/tv_channel.dart) | The two ends of the encrypted connection between a paired phone and the TV. |
| [auto_rules.dart](../lib/data/auto_rules.dart) | Decide what changes on each side. A pure function without any input or output. |
| [auto_sync.dart](../lib/data/auto_sync.dart) | Run one automatic sync at a time on the phone, and report its state. |
| [unfinished.dart](../lib/data/unfinished.dart) | Finish a local change, including photos still being chosen, when a host app closes the editor. The next editor waits until it is saved. |
| [folder.dart](../lib/data/folder.dart) | Compare a phone-selected Drive folder with its linked cards and refresh after confirmation. |
| [auth.dart](../lib/data/auth.dart) | Obtain phone access through Google Sign-In and handle the TV device code and refresh token. |
| [drive.dart](../lib/data/drive.dart) | Implement the Drive v3 transport behind `Cloud` and coordinate publication and download through `BoardSync`. |
| [ui](../lib/ui) | Render the board, editor, TV controls, transfer page and playback. |

## Local session

1. Selecting **Add from phone** starts a server on a private IPv4 interface and an OS-assigned port. A random session key goes in the QR link's fragment.
2. The browser loads the embedded page, reads the key and removes the fragment from the visible URL. Upload requests carry a bearer header. A bare URL cannot write cards.
3. The browser scales each image, converts it to PNG and sends it to `POST /photo`. `POST /text` accepts a UTF-8 string. The receiver checks the host, origin when present, token, path, byte count and image dimensions. One request can write at a time. `POST /music` streams a song to storage, checks its first bytes and asks the TV's player whether it can play the file before keeping it.
4. The TV decodes and re-encodes the image, stages the file and commits the updated board. The first successful addition clears the untouched sample. A failed batch can leave the earlier cards saved.
5. Done, Back, timeout or backgrounding the transfer screen closes the session. The UI reloads the persisted board. The upload link has no read or remove permission. The reply to an accepted editor transfer names only that transfer.

### Phone-initiated sync

After confirmation on the TV, a fresh temporary sync key allows [TvSync](../lib/data/tv_sync.dart) to read the local board and only its currently referenced photos. The ordinary upload key is rejected on these routes. The phone retains fingerprints of linked cards per display ID. An accepted `/board` transfer replies with that random ID and the saved hash of each photo just delivered, so sent cards are linked without giving the upload key any read access. If that reply is missing or incomplete, the editor says that the cards arrived without a link and offers to send them again. Only this reply can show that two different files are the same photo. Without it, sync treats them as different versions and keeps both. The phone compares this baseline with both copies, previews pending changes, downloads new photos, and conditionally commits edits to the TV. A changed TV revision rejects a stale commit. Deletions are confirmed separately before the summary, and can be declined. Updating and deleting existing IDs is allowed, but new phone-only content must be selected separately. A session ends after ten minutes or when closed, and its listener with it. Only paired phones have one that stays, described next.

### Paired sync

[AutoSync](../lib/data/auto_sync.dart) on the phone does the work and the TV only answers. It runs when the editor opens, two seconds after a saved change, every ten seconds while the editor is open, and when a host app comes to the front with changes waiting. The regular check asks for the board's fingerprint and stops there if nothing changed on either side.

A sync reads the TV's board, [compares](../lib/data/auto_rules.dart) both boards with the last agreement for each card, saves the phone's side, sends missing photos and then replaces the TV's board on the condition that it is still the board that was read. The TV refuses while someone is in **Add from phone** or **Manage**, because those screens hold their own copy. It says so before the phone sends any photo. After a full disk or refused content, the phone waits a minute before it tries the same content again, unless someone taps.

Four rules hold for every step, and a [random test](../test/auto_fuzz_test.dart) checks them with two phones and a connection cut at arbitrary points: no automatic sync deletes a card from a phone, no version disappears unless someone replaced or deleted it, a card that is not shown never leaves the phone, and repeating a finished sync changes nothing.

An answer can be lost after the TV has already applied a change. The phone therefore writes down what it is about to send before it sends it, and settles that against the TV's board next time. The TV saves each photo in its own form. It keeps the link between the original and the saved photo in `photo-names.json` and repeats it in every answer, so cards stay recognised after a lost answer or a new pairing.

The phone's record is `paired-tv.json` beside its board: which cards are shown, the last agreement for each card and the TV's last address. Its key is in the Keychain or Android's protected storage. A card without a record counts as not shown. The TV keeps `identity.json` with its certificate and port, and `phones.json` with a hash of each phone's key. No board format changed.

The certificate is written by [TvIdentity.kt](../android/app/src/main/kotlin/org/goalsonglass/app/TvIdentity.kt) with Android's own cryptography. Its dates are always valid because a TV's clock can be wrong, and the phone checks only its fingerprint. A changed address is found by Bonjour, with [TvBeacon.kt](../android/app/src/main/kotlin/org/goalsonglass/app/TvBeacon.kt) on the TV and [TvFinder.swift](../ios/Runner/TvFinder.swift) on iPhone. The answer is only a place to try. The certificate decides whether it is the right TV.

### Editor transfer

The editor accepts a temporary TV URL through the [iPhone scanner](../ios/Runner/BoardScanner.swift), the [Android scanner](../android/app/src/main/kotlin/org/goalsonglass/app/BoardScanner.kt) or manual paste. Both answer `scan` on the `goals_on_glass/qr` channel with the text, nothing after a cancel, or the error `denied` or `unavailable`. A TV always answers `unavailable`. It checks for a private numeric IPv4 address, port and key, avoids proxies and refuses redirects. Users select cards before sending. Each distinct uploaded photo is posted once per send to `/asset`. The TV records a mapping from the incoming hash to the hash of its own re-encoded PNG.

The final `POST /board` includes a v1 board and the explicit `applyPlayback` boolean. The TV checks that every uploaded photo was supplied during this session, merges by stable ID and saves the new manifest in one step. Interrupted sends before that step leave the old board in place. The next save or session close prunes unused files. A retry can safely update the same IDs. The browser form continues to post independent additions.

This design assumes a trusted local network. See [the security model](../SECURITY.md).

## Startup and Home

The TV loads the device's Autoplay flag and the selected board before rendering its first interactive screen. With Autoplay enabled and a current card, the root widget shows the player directly with its overlay hidden. Pressing Down or Back switches the root to the dashboard. Manual Play still displays a short control hint.

A transition through hidden or paused can start playback on return if the dashboard is in front. Android can also deliver a new Home or launcher intent to the existing activity. The activity reports this through the device method channel. An active player is never stacked with a second player. An editor or dialog takes precedence over automatic navigation.

The optional [Home setup](startup.md) is isolated in [startup.dart](../lib/ui/startup.dart) and [MainActivity.kt](../android/app/src/main/kotlin/org/goalsonglass/app/MainActivity.kt). A disabled activity alias advertises the Android Home intent only after a TV user confirms the request. The native code asks Android for the Home role, with Home settings as a fallback. Only Android can grant the role. As Home, Android starts the activity in a separate task. A new instance on a TV closes the earlier one, so only one holds the board. The role request must be started for a result, or Android ignores it. If Android declines at once without showing a choice, the app opens Home settings. When neither route opens, the app rolls back a newly enabled alias. Removing the option restores its disabled manifest default. No boot broadcast, overlay, accessibility service or shell command is used.

## Drive publication

The writer is the companion editor. The TV is a reader. There is one published board per account and Google Cloud app. The TV's independently editable local board stays separate. Disconnecting returns to it.

```mermaid
sequenceDiagram
  participant E as Editor
  participant G as Drive
  participant T as TV
  E->>G: Find app-created folder and list tagged files
  E->>G: Upload missing photo objects
  E->>G: Create or replace board.json
  E->>G: Trash obsolete tagged photo objects
  T->>G: Read file list and manifest
  T->>G: Request only photos absent from local cache
  T->>T: Verify new objects, replace manifest, prune cache
```

Drive checks run on startup, foreground resume, manual refresh and every 30 minutes while connected and foregrounded. A slideshow change never triggers a network call. The player keeps its current card ID if possible when a new board arrives. Manual refresh is useful immediately after publishing. Matching [Drive checksums](https://developers.google.com/workspace/drive/api/reference/rest/v3/files) let the editor skip unchanged manifest uploads and readers skip unchanged downloads. Missing local images are still fetched. The player preloads the next image and can start from the cached board during a refresh.

A phone can separately import a [source folder](google-drive.md#refresh-a-photo-folder). A stable opaque card ID derives from the account, folder and file IDs. A local index pairs the source checksum with the normalized image hash. Refreshing preserves manual cards and edits and skips unchanged photos. The phone requests broader read consent only for this action. The TV always uses the app-published board.

## Playback decisions

The player filters by category, time window, end date and action state. Each card uses its own duration if supplied. A flashcard timer reveals the answer halfway through that duration, even when it is the only card. Pausing or leaving the foreground cancels timers. A connected TV stores optional overrides in `playback.json` alongside its cache. Refreshing the published board preserves these overrides. Choosing **Use phone settings** removes them.

The code stages files and renames the manifest in its own directory. It refuses to save a board that it could not read back. Losing connectivity before the manifest changes leaves the old board usable. A failed download may leave unreferenced photos until the next save. Cleanup failures after a successful publish are reported separately. The phone can publish an empty board to clear the remote display. A missing remote manifest is an error and leaves the cache unchanged.

## Limits and tradeoffs

- One active writer. Two simultaneous publishers can conflict. Load the current board before switching editors. This release has no merge or revision-conflict UI.
- The TV cannot scan an arbitrary Drive folder. Each published object must be authorized to the project. A manually copied or renamed object may be ignored. An app-tagged photo is identified by its content-based name, so avoid editing the files in Drive.
- Time windows are evaluated locally at startup, resume, board changes and about once a minute during playback. No background job runs with the TV asleep.
- Uninstalling the app can remove local data. A disconnected or offline TV can keep showing its last cache until a successful refresh or local disconnect.
- The TV remote always edits the local board. For a connected Drive board, make changes on the phone and republish.
- There is no hosted service or background relay. The temporary local HTTP server exists only on the TV upload screen. The encrypted listener for paired phones exists only while the TV app is on screen.
- A paired TV that is off or closed shows a phone's change only after both apps have been open at the same time. An Android phone does not search for a TV whose address changed.
