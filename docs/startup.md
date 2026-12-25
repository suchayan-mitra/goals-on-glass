# Turn a TV into a dedicated board

**Autoplay** decides what Goals on Glass shows when opened. **Home** decides what Android opens. **Screensaver** lets Android show local photos while the TV is idle on supported devices. Each works independently.

## Show photos while the TV is idle

1. Save pictures with **Add from phone**. The system screensaver uses the local TV board. Anyone near the idle TV can see its eligible photos, including any words already printed in those photos.
2. Choose **TV startup → Screensaver settings**. If Android lists **Goals on Glass**, select it and use the system preview if available.
3. Press Home and leave the TV idle. Android controls the wait, remote dismissal and energy saving. A video or a running slideshow can keep the TV awake. To undo the choice, return to the same settings and pick the previous screensaver.

The saver reads saved photo files without a network connection. It follows category, time windows, expiry, fit, shuffle and card duration. Captions are hidden. Text-only cards, flashcards, actions, sample art and the separate Drive cache are excluded. With no eligible local photo, the saver exits. For the complete board including text and answers, open **Play**.

Some [TCL Google TV](https://support.tcl.com/en_US/change-the-screensaver-on-google-tv) versions offer only Google's Ambient Mode sources. If the system does not list the app, use **Play** or **Autoplay**. For a photos-only alternative, choose a [Google Photos album](https://support.google.com/googletv/answer/10070821?hl=en) in Ambient Mode. The app never copies photos into Google Photos. Its [Android screensaver service](https://developer.android.com/reference/android/service/dreams/DreamService) cannot change your selected saver or Home app.

## 1. Open directly into the slideshow

1. Add a photo or a text card. For the first test, set it to **Any time** and give it no end date.
2. On the TV menu, select **Autoplay off** once. The label changes to **Autoplay on**. This setting belongs to this TV and survives app restarts.
3. Open Goals on Glass again. The first active card appears full screen with no menu or playback strip. The system may briefly show a launch screen.
4. Press **Down** or **Back** for the TV menu. Select **Autoplay on** to turn it off again.

The same behavior applies when the system brings a backgrounded menu back to the foreground. An existing player continues where it left off. A paused slideshow stays paused. An open editor, settings or confirmation dialog stays in front so your work is safe.

If there is no eligible card at launch the menu remains available. When the board has scheduled cards, the app checks again about once per minute while waiting on the menu. It can also start after a successful Drive refresh. Keep one always-active card on a dedicated display.

## 2. Decide what happens at power-on

| What the TV does | What to expect |
| --- | --- |
| Wakes with the same app in front | A running slideshow resumes. This is the simplest daily setup. |
| Opens a configurable startup app | Select Goals on Glass in the manufacturer's settings, then enable Autoplay. |
| Opens Android Home and allows changing it | Try the optional Home setup below on a dedicated TV or box. |
| Always opens the manufacturer's launcher | Use the app tile. A box with configurable startup on the last HDMI input is another option. |

### Optional Home setup

Changing Home affects everyone who uses this device. Keep the standard launcher on a shared living-room TV if people depend on its apps and recommendations.

1. Enable **Autoplay**, then open **TV startup**. The app checks the Android Home controls. If no chooser is offered, the normal app and remote controls still work.
2. Select **Choose Home app** and read the confirmation. **Cancel** leaves the device unchanged. **Continue** makes Goals on Glass available to Android's Home chooser.
3. If Android allows it, choose Goals on Glass as your default. Return to **TV startup** to check the reported state. Some manufacturers expose a settings screen but still restrict the actual selection.
4. Press **Home** to test. Then test standby and a full restart separately, when convenient. Check that you can reach the menu with **Down**. A device may require profile selection or unlock before Home starts.

![TV startup dialog on a device that offers a Home choice](startup.png)

### Return to the normal launcher

Press **Down** or **Back** during playback. In **TV startup**, select **Remove Home option**, then press **Home**. Select your previous launcher if Android asks. You can also open **Android settings** from that screen or use the remote's Settings button and choose the original Home app under default apps where available. Removing this option leaves the board and Autoplay setting intact.

If you dismiss the Android chooser after pressing Continue, the app may remain listed as an option. After repeated refusals Android stops asking, and the app opens Home settings instead. Use **Remove Home option** to hide it. No system launcher needs to be disabled or uninstalled.

## TCL Google TV

[TCL's documented power-on menu](https://support.tcl.com/google-tv-power-on-options) is under **Settings → System → Power & Energy → Power On Behavior**. It offers Google TV Home or the last input. The last input means a source such as HDMI. It does not select a particular installed app.

For the built-in TV app, leave the TV set to start Home and check the Home options above. For an external box that can launch your board, use the TV's last-input option with that HDMI source. Check that the box itself starts the app after a power loss.

## How Android handles startup

Goals on Glass uses Android's [Home role](https://developer.android.com/reference/android/app/role/RoleManager#ROLE_HOME) or [Home settings](https://developer.android.com/reference/android/provider/Settings#ACTION_HOME_SETTINGS). The launcher option is disabled in a fresh install. The app does not listen for boot, require an overlay or run a background monitor. Android [limits launches from the background](https://developer.android.com/guide/components/activities/background-starts). A managed deployment can use [dedicated-device policies](https://developer.android.com/work/dpc/dedicated-devices/cookbook) if the hardware supports them.

Playback can request that the screen stay awake while a card is visible. The app cannot turn on a powered-off display. Leave panel protection and manufacturer safety settings in place.
