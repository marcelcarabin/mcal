# Mcal

Today's date in the macOS menu bar. A click opens a month calendar with the events of the selected day.

Events come from the macOS calendar store, so calendars added in System Settings > Internet Accounts (Google included) show up without any login inside the app.

## Requirements

- macOS 14 or later.
- Calendar access: macOS asks for permission on first launch. Without it no events are shown.
- Command Line Tools (`swiftc`) to build.

## Usage

- Left-click the date to open or close the month calendar.
- Right-click opens a menu with "Launch at login" and "Quit Mcal".

## Launch at login

On the first launch Mcal registers itself as a login item (`SMAppService`). After that the "Launch at login" menu item, which shows a checkmark when enabled, turns it on or off. It can also be changed in System Settings > General > Login Items.

## Build

```sh
./build.sh                       # builds ~/Applications/Mcal.app
./build.sh /path/to/Mcal.app     # builds to another location
```

`build.sh` signs with the first "Apple Development" identity found in the keychain, and falls back to ad hoc signing if there is none. A stable identity keeps the Calendar permission across rebuilds; with ad hoc signing macOS may ask again after each build.

## License

MIT. See [LICENSE](LICENSE).
