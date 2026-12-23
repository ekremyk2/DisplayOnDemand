# DisplaySwap

A small macOS menu bar app for USB-C monitors that also charge your Mac. Each time you plug one in, it starts as **power only**, and a popup asks whether to use it as a display too. You can switch at any time from the menu bar.

- HDMI monitors are ignored.
- It never turns off the only active screen.
- Quitting turns the monitor back on as a normal display. After a force-quit, open the app again to get it back.

## Build

Needs an Apple silicon Mac, macOS 14 or later, and Xcode or its command line tools. Tested only on macOS 27.2 with an M3 Pro and a Dell S2722QC.

```bash
./build.sh
```

This creates `DisplaySwap.app`, signed with the Developer ID certificate in your keychain. To use another certificate, set `SIGN_ID` to its name. Without one, `SIGN_ID=- ./build.sh` signs for your own Mac only.

## Limits

macOS has no public way to turn off a single display, so this uses a private call (`SLSConfigureDisplayEnabled`). A macOS update could break it, and it can't go on the App Store.
