# CoreWidgets

A useful Mac notch, a launcher and a desk pet. Free, with every feature unlocked.

**Download:** [ckesid.gr/corewidgets](https://ckesid.gr/corewidgets/) · or with Homebrew:

```sh
brew install --cask xsaliva/tap/corewidgets
```

macOS 14 Sonoma or later, Apple silicon and Intel. No account, no ads, no tracking.

## What it does

- **Notch:** the song that's playing, with artwork and controls, plus volume and brightness, right in the MacBook notch.
- **Launcher (⌥ Space):** apps, files, quick sums, Shortcuts, a color picker and clipboard history.
- **Desk:** live music players, widgets for sound, battery, storage, network, CPU, GPU, calendar and weather, focus rounds and Pocket for files and links.
- **Desk pet:** six pixel pets with names, moods and accessories that walk along your Dock.
- **New in 3.0.7:** short messages about CoreWidgets, such as a new vote: once in the notch, then in the dashboard until closed. At most one a month, and they can be turned off.
- **Fixed in 3.0.6:** the app could close by itself when a Bluetooth device connected with headphone notices on.
- **New in 3.0.5:** vote for the next feature inside the app or write your own idea, a countdown with a Join button on the closed notch before online meetings, and seasonal outfits for the desk pet.
- **New in 3.0.4:** notices drop below the notch as a small island (headphones with a battery ring, charging and low battery, volume and brightness as a bar, downloads, timers), a notch background (black, a color, Liquid Glass or your own blurred picture), and Month and Days Left tiles.
- **New in 3.0.3:** ask Claude from the notch (with your own Claude Code, no key), timers and Pomodoro with the countdown on the closed notch, weather for a city you choose, Reminders, headphone battery notices, a camera mirror and AirDrop from Pocket.

Updates follow what users ask for. Ideas and bug reports are welcome in [Issues](../../issues).

## Building

1. Open `CoreWidgets.xcodeproj` in Xcode 16 or later.
2. In each target's *Signing & Capabilities*, choose your own team. The App Group id is derived from the team (`$(DEVELOPMENT_TEAM).gr.ckesidis.core`), so it follows automatically.
3. Run the `CoreWidgets` scheme.

The only dependency is [Sparkle](https://sparkle-project.org) (Swift Package Manager) for updates.
`scripts/release.sh` builds, signs, notarizes and packages the ckesid.gr release; it needs your own Developer ID, notarization key (`ASC_ENV`) and Sparkle key (`SPARKLE_KEY`), none of which are in this repository.

## Layout

- `CKESID CORE/App` — the app: notch, launcher, desk, settings
- `CKESID CORE/Shared` — code shared with the widgets and the Live Music helper
- `CKESID CORE Widget` — the WidgetKit extension
- `CKESID CORETests` — unit tests

## License

[GPL-3.0](LICENSE). You may use, study, change and share CoreWidgets. If you distribute a changed version, you must share its source under the same license.
The name "CoreWidgets" and its icon belong to Christos Kesidis; please use a different name and icon for your own builds.

Made in Crete by [Christos Kesidis](https://ckesid.gr).
