# Nabbo

Copy it once. Nab it anytime. A native clipboard manager for Mac (macOS 26 or later).

- One searchable list with every value shown inline. Pinned clips stay at the top.
- Several tags per clip; type `#` to search tags.
- Resize the window from its edges, and move it by its top or bottom bar. Until Nabbo quits, it opens with the same size, place and spot in the list.
- Reorder clips by dragging, or with ⌥↑ and ⌥↓.
- Imports CopyQ clips with their order, tags and pins.
- Keeps 500 clips by default. Pinned and tagged clips don't count and are never removed automatically.
- The history is encrypted, with its key in your login keychain. Nothing leaves your Mac.

Everything you copy is saved, including passwords. Values that look like secrets start out hidden in the list: anything a password manager marks as concealed, known kinds of API keys and tokens, private keys, links with a password or token in them, and single words that look randomly generated. This is a guess, so it misses some, such as ordinary-looking passwords. ⌘R, or clicking the eye icon, reveals a value until the popup closes. ⌘H hides or shows one for good, and Nabbo never overrides that.

| Key | Action |
|---|---|
| ⌃⌘V | Open Nabbo (change it in Settings) |
| ↵ / ⇧↵ | Paste / paste as plain text |
| ⌘1–⌘9 | Paste one of the first nine clips |
| ⌘P, ⌘T | Pin, edit tags |
| ⌘⌫ | Delete the clip. With text in the search, it clears the text instead; right-click a clip to delete it |
| ⌘Z | Restore the last deleted clip, for 5 minutes or until Nabbo quits. If you've changed the search since, it undoes typing first |
| ⌘H, ⌘R | Hide or stop hiding a value, reveal it until the popup closes |

## Build

    scripts/build-app.sh                       # makes dist/Nabbo.app
    swift test
    swift run nabbo-check import               # trial CopyQ import, prints counts only
    swift run nabbo-check snapshot <folder>    # pictures of the UI
