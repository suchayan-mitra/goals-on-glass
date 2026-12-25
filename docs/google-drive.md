# Optional Google Drive sync

Use this path if you want to publish a full board to a TV from another location. For a local board, you can skip this entire guide and use the [QR transfer](getting-started.md).

## Account and access

People using a configured build authorize their own Google account. Their photos and board live in that account. Developers building their own distribution supply OAuth configuration. This repository includes no Google credentials.

The normal phone publisher and the TV request [`drive.file`](https://developers.google.com/workspace/drive/api/guides/api-specific-auth). It can manage files the app created or the user authorized. The [Google TV device authorization flow](https://developers.google.com/identity/protocols/oauth2/limited-input-device) supports this scope. It does not support general Drive read access. Dropping random files into a folder does not automatically authorize them. The publisher creates the individual photos and a manifest.

## Refresh a photo folder

For a folder you already organize in **My Drive**, use a configured phone editor. This optional import requests the restricted [`drive.readonly` scope](https://developers.google.com/workspace/drive/api/guides/api-specific-auth). It grants read access to all Drive files. The editor uses it to inspect the linked folder and read the supported photos directly inside it. The TV never asks for that permission. You can skip this grant and continue adding photos with the phone picker.

1. Drag pictures into a private My Drive folder. Copy its folder link without changing sharing permissions. Choose a source folder separate from the app-managed output.
2. Tap **Google Drive → Refresh photo folder**. Paste the link and review the additional permission. The phone lists JPEG, PNG and WebP files directly inside that folder. Subfolders, shortcuts and shared drives are outside this workflow. Files must be 16 MiB or less. The board holds up to 150 cards.
3. Review counts for additions, updates and removals before approving. The phone keeps captions, timing and categories when an existing source image changes. Removing an image from the folder removes its linked card on the next approved refresh. Original files stay in place. A linked photo removed just from the board returns on refresh if it is still in the source folder.
4. Review the local board. Select **Send to TV** for a local transfer or **Google Drive → Publish** for the full Drive board. The next refresh suggests the last folder for that account. Repeat the refresh after editing the folder. No phone service runs in the background.

The editor remembers the last folder ID and a local checksum index. The published manifest contains opaque IDs and normalized photos. It omits the source link, original file names and account address. Signing out clears the remembered link for that account. To withdraw the grant, revoke the app connection in Google Account settings.

## Configure a development project

1. Create a Google Cloud project for the app and enable the [Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com). Configure consent branding, the External audience and the Drive file scope. If offering folder refresh, also configure the restricted `drive.readonly` scope and review [Google’s verification requirements](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) before public distribution. For Testing, add the same test account you will use on both devices. [Testing refresh tokens can expire after seven days](https://developers.google.com/identity/protocols/oauth2#expiration).
2. In that **same project**, create a **TVs and Limited Input devices** OAuth client. Use its client ID and Google-issued device client value for the TV. Keep this configuration out of Git.
3. For an Android editor, register an Android OAuth client for `org.goalsonglass.app` and the SHA-1 of the build signing certificate. Register a Web application OAuth client in the same project. Use its **ID only** for `ANDROID_WEB_CLIENT_ID`. No web client secret belongs in the app. See the [Android sign-in package](https://pub.dev/packages/google_sign_in_android).
4. For an iOS editor, register an iOS OAuth client for the actual bundle ID. Use the ID in the JSON below. Create `ios/Flutter/Google.xcconfig` containing `GOOGLE_IOS_SCHEME = com.googleusercontent.apps.YOUR_IOS_ID_PREFIX`. Match the reversed client ID exactly. Both build configurations include this local file. See the [iOS sign-in package](https://pub.dev/packages/google_sign_in_ios).
5. Supply only the keys needed for each target. Leave unused fields out. The Android APK can include phone and TV configuration together. Make sure the client registrations represent the same app under [Google's cross-client model](https://developers.google.com/identity/protocols/oauth2/cross-client-identity).

Create the ignored file `oauth.local.json` at the project root. Replace all sample values before building.

```json
{
  "TV_CLIENT_ID": "DEVICE_ID.apps.googleusercontent.com",
  "TV_CLIENT_SECRET": "DEVICE_CLIENT_VALUE",
  "ANDROID_WEB_CLIENT_ID": "WEB_ID.apps.googleusercontent.com",
  "IOS_CLIENT_ID": "IOS_ID.apps.googleusercontent.com"
}
```

```sh
flutter run --dart-define-from-file=oauth.local.json
flutter build apk --debug --dart-define-from-file=oauth.local.json
```

**Build flags are recoverable from compiled apps.** The device flow requires a client value. Treat this as a development integration, never put a web client secret or a user's refresh token in the build, and review client distribution with Google before shipping a public Drive build. The included CI builds the default local version. The [release checklist](releasing.md) lists the remaining review gates.

## Pair and test

1. Open the configured phone editor. Build your board. Tap **Google Drive**, choose a Google account, review the target address and tap **Publish**. This replaces that account's current board and moves obsolete app photos to Drive trash. Use **Load published board** first if switching phones.
2. On the TV, select **Connect Drive**. Visit the address displayed by Google on another device, enter the device code and choose the same Google account. Never share this code with another person.
3. Wait for the TV to confirm the card count. Start playback. Add or remove a card on the phone, publish again and press **Up** in the player. Only newly needed image data should transfer.
4. Test with the TV offline. The saved board should continue playing. Return online and refresh. Check that a published empty board clears the display.
5. Select **Disconnect** on the TV to clear the TV token and Drive cache and return to your separate TV board. Signing out on the phone retains its draft. You can also [revoke Google account access](https://myaccount.google.com/connections).

If the TV reports no board, verify account, OAuth project and that the editor published successfully. A copied folder or a folder created by another application will not have the required metadata. For an expired grant, disconnect and pair again.
