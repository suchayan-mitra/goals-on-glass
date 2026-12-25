# Board format v1

A board is a UTF-8 JSON document up to 1 MiB. The `cards` array determines the normal order. The same parser is used for local files and remote downloads. The [Dart model](../lib/data/board.dart) is the implementation reference.

```json
{
  "version": 1,
  "seconds": 30,
  "shuffle": false,
  "fade": true,
  "cards": [
    {
      "id": "today",
      "text": "What would make today count?",
      "answer": "Finish one small project.",
      "category": "Focus",
      "lettering": "bold",
      "seconds": 10,
      "image": null,
      "palette": "apricot",
      "period": "morning",
      "until": null,
      "fit": false
    }
  ]
}
```

| Field | Meaning |
| --- | --- |
| `version` | 1. Unsupported versions fail validation. |
| `seconds` | One of 3, 4, 5, 10, 15, 30, 60, 120, 300, 600 or 1800. |
| `shuffle` and `fade` | Booleans. Shuffle changes playback order. Fade selects a crossfade or an immediate cut. |
| `cards` | Zero to 150 cards. An empty array is a valid cleared board. |
| `id` | Unique within the board. 1–64 ASCII letters, digits, hyphens or underscores. Keep it stable on edit. |
| `text` | String. A nonblank string is required when no image exists. Use up to 240 characters in authoring tools. The parser rejects more than 600 UTF-16 units. |
| `image` | Null, the sample key `mountain` or `earth`, or the lowercase 64-character SHA-256 digest of the PNG bytes. Arbitrary URLs and file paths are invalid. |
| `palette` | `pine`, `apricot`, `cobalt`, `parchment` or `night`. |
| `period` | `anytime`, `morning` (05:00 to noon), `afternoon` (noon to 17:00) or `evening` (17:00 to 05:00). Start is inclusive and end is exclusive. |
| `until` | Null for no expiry or an inclusive local date in YYYY-MM-DD format. |
| `fit` | True preserves the full photo. False crops centrally to fill. |

Use version 0.4 or later on both devices for 3- or 4-second timing. Earlier readers reject those durations.

## Optional fields added in 0.3

| Location and key | Behavior when present |
| --- | --- |
| Board `category` | Show cards with this exact category. Empty or absent means all categories. |
| Card `category` | Category label. The editor accepts 32 characters. The parser allows up to 64 UTF-16 units. |
| Card `seconds` | Override the board duration using one of the supported intervals. |
| Card `answer` | Reveal the answer halfway through playback. An absent or empty answer leaves an ordinary card. Same length limits as `text`. |
| Card `lettering` | `classic` by default, `bold` or `italic` for both sides. |
| Card `completed` | Absent for an ordinary card, false for an open action, true for a completed action. Completed cards remain in the document and are skipped by the player. |

Earlier v1 boards load with their original defaults. Update both devices before publishing these fields. An older reader can ignore a playback filter or show a completed card, and an older writer can drop unknown fields.

## Image objects

Clients write one PNG per unique hash, named `<hash>.png`. Phone and browser imports target a maximum edge of 1920 pixels. Limit each file to 16 MiB. Identical bytes can be reused by several cards. Only remove an object when its last reference is gone.

## Drive discovery

The visible folder is created as **Goals on Glass**. Discovery uses per-application Drive `appProperties`, with key `gog` and values `root-v1` for the folder, `board-v1` for the single manifest and `photo-v1` for app-managed PNGs. Only non-trashed children of the matched folder are considered. Multiple active folders or multiple manifests stop the sync rather than selecting one arbitrarily. Treat the folder as managed by the publisher.
