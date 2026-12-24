<img src="docs/icon.png" width="96" alt="The Unprompted app icon: a dim # and an orange typing indicator on a dark page.">

# Unprompted

Unprompted is a native macOS Markdown writer by [Natively Human](https://nativelyhuman.com/thesis) for getting your own thoughts down with nothing else on screen. It is one bare window with no toolbar, no sidebar and no AI.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/unprompted-light.png">
  <img alt="A note in Unprompted: a heading, a paragraph, a numbered list with checkboxes and a quote, in IBM Plex Mono on a dark page." src="docs/unprompted-dark.png">
</picture>

## Why it exists

Large language models have become very good at imitating the ways people communicate: writing, reading and speaking. Most writing tools now put a model inside the page, where it offers to start your sentence, finish it or rewrite it. Unprompted is a place to write where that offer never appears. It has no assistant, no suggestions, no autocomplete and no network code, so every word in a note is one you thought of and typed.

The name carries both halves of that idea: nothing in the app prompts you, and you are not writing a prompt for a machine.

We believe every person is made in God's image for work, rest and relationships. We also believe God has allowed humanity to experience large language models and that, like any other tool, we will be held responsible for how we steward their impact in the world.

Natively Human builds AI systems for businesses, and our view is that AI should carry repetitive, machine-paced work so that people get their time back for judgment, for other people and for the work only they can do. Working out what you think is part of that human work, so the tool we use for it has no machine in it. The line we work from is this: "We were all created humans, so we build AI that serves humanity, not the other way around."

The app itself was written with AI coding tools. That is the kind of mechanical work we think machines should carry, and it is why the code can be given away while the page stays yours.

## Where it comes from

Unprompted is modeled on [Omawrite](https://github.com/omacom-io/omawrite), the Markdown writing app that ships with [Omarchy](https://omarchy.org). Omawrite is built with Qt Quick and C++ for Linux, and its own description is "a dead-simple Markdown writing app". We wanted the same thing on a Mac.

Unprompted keeps these parts of Omawrite:

- The window holds a page and very little else.
- The writing font is IBM Plex Mono.
- The page follows the system's light or dark mode.
- Notes save themselves a moment after you stop typing.
- A change made to the file somewhere else is never silently overwritten.

No Omawrite code is used. Unprompted is a separate program written in Swift and AppKit, and it has no dependencies beyond macOS.

## Our own take

Three choices differ from Omawrite on purpose.

| | Omawrite | Unprompted |
| --- | --- | --- |
| Platform | Linux (Omarchy), Qt Quick and C++ | macOS 14 or later, Swift and AppKit |
| File names | A draft is not saved until you choose a name for it | The note names itself `2026-12-23 1432 First line.md` and is renamed when the first line changes |
| Scope | Includes printing, copy as HTML, a font picker and translations | Leaves all four out |

The file name is the biggest difference. Omawrite never picks a name for you, which is the right call for a document editor. Unprompted is for thoughts that do not have a name yet, so it saves from the first word and lets the first line become the name.

Unprompted also adds a few things of its own:

- **⌃⌥⇧W** from anywhere goes to full screen on the last note and hides every other app.
- **⌃1** goes to the last note, **⌃2** lists recent notes to pick with the arrow keys and Return, **⌃N** starts a new note and **⌃J** opens today's journal.
- The journal is one note per day, named `2026-12-23 Journal.md`, and **⌘J** opens it too.
- Typewriter scrolling keeps the line being written in the vertical middle of the window.
- In lists, wrapped lines hang under their text, Tab indents one full step and numbers renumber themselves.
- Typing `'` or `"` over a selection wraps it in that character.
- Pasting a web address over selected words links them as `[words](address)`, and every link in a note opens with a click.
- A link shows only its words until the cursor is on it, and a `[[note]]` link opens that note.
- The typing indicator is drawn by the app, so it grows with the text size.

## Using it

- **⌃⌥⇧W** opens Unprompted from anywhere. The app has to be running for the hotkey to work.
- Notes are plain `.md` files in `~/Documents/Unprompted`. **⌘,** chooses another folder, such as one inside an Obsidian vault.
- A blank note shows the main shortcuts and the notes folder in faded text until you type the first character.
- **⌘/** lists every shortcut.
- **⌘=** and **⌘-** change the text size.

The hotkey can be changed with `defaults write com.nativelyhuman.unprompted hotKeyCode -int <keycode>` and `hotKeyModifiers -int <carbon mask>`.

## Updates

An installed copy keeps itself current. Once an hour it reads the latest release here on GitHub, and when there is a later build it downloads it, checks its SHA-256, its Developer ID signature and Apple's notarization, and swaps itself while it sits in the background with nothing unsaved, so an update never interrupts writing. It only does this for a copy in an Applications folder. To turn it off:

```sh
defaults write com.nativelyhuman.unprompted autoUpdate -bool false
```

Every push to `main` is published as a release by `scripts/release.sh` (tests, build, signature, notarization), which the `scripts/hooks/pre-push` hook runs after the push lands (`git config core.hooksPath scripts/hooks`).

## Build

Building needs the Swift toolchain that comes with Xcode or the Command Line Tools.

```sh
./build.sh            # build/Unprompted.app, signed with a Developer ID if one is in the keychain
./build.sh install    # also copies it to /Applications
swift test            # naming and Markdown-editing logic
build/Unprompted.app/Contents/MacOS/Unprompted -notesDir /tmp/scratch --snapshot selftest x   # drives the real app, no window
build/Unprompted.app/Contents/MacOS/Unprompted --snapshot update x   # runs the updater on this copy against the live release
```

## License

Unprompted is released under the [MIT License](LICENSE). Omawrite is also MIT licensed and is copyright its own authors. IBM Plex Mono is bundled under the SIL Open Font License (`Resources/Fonts/OFL.txt`) and is copyright IBM Corp.
