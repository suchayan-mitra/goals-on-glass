# Product and visual design

Goals on Glass is for a screen you glance at while doing something else. The primary view is a single photo or thought. Controls leave the picture after four seconds and reappear on interaction.

## A TV-first experience

![TV controls and photo preview](television.png)

The first focus target starts a demo with two photographs and two text cards. A bright apricot focus fill follows the remote. The most common actions stay next to a 16∶9 preview. The phone browser has one purpose, adding pictures or a short message. A temporary upload session gives no access to the rest of the collection.

**Autoplay** is opt-in because an unattended screen can show private material. It starts directly on the first eligible card and hides player controls until interaction. **Manage** stays available for changing the local board. In Drive mode the phone is the editor, which avoids competing writes when the TV comes back online.

**TV startup** explains the effect of changing Home. It requires an explicit confirmation before offering this app as a launcher, and gives the user a way to undo that choice. See [startup and recovery](startup.md).

## The optional companion

<p><img src="phone.png" width="42%" alt="Phone board with four cards, thumbnails and reorder handles"> <img src="edit.png" width="42%" alt="Card editor with five colors, time window and end date"></p>

The editor uses the same rendering code as the TV. A gallery import keeps the full photograph by default. A crop can be chosen per card. One field doubles as the caption on a photo or the body of a text card. End dates and time windows are independent of slide speed. A flashcard uses one duration for both sides. A completed action stays editable and leaves rotation. The category filter selects the cards to play.

The send screen opens with nothing selected. A card’s answer travels with its front. Applying the phone’s defaults to the TV takes a separate choice. This matters when a phone contains several categories and the TV sits in a shared room.

## Playback

![Full-screen photograph with a short caption](slideshow.png)

- **Type** uses DM Sans for controls and DM Serif Display for the cards. The layout measures the available bounds to fit text. One short sentence is usually more legible than a paragraph.
- **Color** pairs deep green `#113F39`, warm paper `#FAF8F2` and apricot `#FFAD66`. Text cards also offer cobalt, parchment and night. Photo captions have a shaded background.
- **Motion** uses an optional 650 ms crossfade. With fading off, each card replaces the previous one immediately.
- **Sound** is off until someone chooses music, because a screen in a shared room should not surprise anyone. Music fades in and out with the slideshow and never plays without it.
- **Control** works through the directional pad, OK, Back and mobile touch. An empty schedule explains why nothing is playing.
- **Accessibility checks** should include remote focus, font scaling, overflow at 320 logical pixels, long unbroken words, different scripts, and real viewing distance. Card typography uses its own fit calculation. This preview has not had a formal accessibility audit.

The screenshots come from the Flutter widget harness using the shipped artwork and fonts. See [Contributing](../CONTRIBUTING.md) for the capture command.
