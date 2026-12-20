# Diskli

A disk utility for macOS — [diskli.com](https://diskli.com)

A macOS app that shows what is taking up space on your disk as nested, coloured blocks (a treemap).

- Scan your home folder, the whole Mac, an external drive or any folder
- Double-click a folder to go inside, ⌫ to go back
- Hover to see the path and size; right-click to show in Finder or move to Bin
- Sidebar categories (video, images, audio, installers, documents, code) highlight those files on the map
- Storage bar at the top, like System Settings → Storage

## Build

```bash
./build.sh
```

Builds `Diskli.app` with `swiftc` (no Xcode project needed) and installs it to `~/Applications`.

For folders macOS locks (Mail, Messages, other apps' data), give Diskli Full Disk Access in System Settings → Privacy & Security.
