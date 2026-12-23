# DisplayOnDemand

**Your USB-C monitor becomes a display only when you ask.** DisplayOnDemand is a small macOS menu bar app: plug in a monitor and it just charges your Mac, until you turn the display on.

**[Download DisplayOnDemand for macOS](https://github.com/ekremyk2/DisplayOnDemand/releases/latest/download/DisplayOnDemand.zip)** · [All releases](https://github.com/ekremyk2/DisplayOnDemand/releases)

## Why

A USB-C monitor sends power and picture over one cable. If you share that monitor with another computer, plugging in your Mac to charge also adds a second screen: windows move to it, and the pointer can wander off to a screen you can't see.

macOS has no setting for "charge from this monitor, but don't use it". DisplayOnDemand adds one.

## How it works

1. Plug in a USB-C monitor. It starts as **power only**. The picture may flash briefly first.
2. A popup asks whether to **Keep Power Only** or **Use as Display**.
3. Change your mind at any time from the menu bar icon:
   - **Power Only**: the Mac charges, and macOS acts as if the monitor isn't there.
   - **Monitor + Power**: a normal display that also charges.

Every new plug-in starts as power only again.

The app also keeps you from getting stuck:

- Your Mac's built-in screen is never touched.
- It never turns off the only active screen. With the lid closed, the monitor stays on.
- Quitting turns the monitor back on as a normal display.
- HDMI ports are ignored.

## Install

You need an Apple silicon Mac with macOS 14 or later.

1. Download and unzip [DisplayOnDemand.zip](https://github.com/ekremyk2/DisplayOnDemand/releases/latest/download/DisplayOnDemand.zip).
2. Move **DisplayOnDemand.app** to your Applications folder and open it.
3. The app is signed but not yet notarized by Apple, so macOS blocks it the first time. Go to **System Settings > Privacy & Security**, scroll down and choose **Open Anyway**.
4. To have it running whenever you plug in, turn on **Launch at Login** in its menu.

## Good to know

- **If the app is force-quit** in power only mode, the monitor stays off. Open the app again to get it back.
- **The monitor may not switch to your other computer by itself.** The video link stays connected in power only mode, so you may need the monitor's input button.
- **Tested on one setup so far:** macOS 27.2, an M3 Pro MacBook Pro and a Dell S2722QC. Reports from other Macs and monitors are welcome in [Issues](https://github.com/ekremyk2/DisplayOnDemand/issues).

## Privacy

DisplayOnDemand makes no network connections and collects nothing.

## Build from source

You need Xcode or its command line tools.

```bash
git clone https://github.com/ekremyk2/DisplayOnDemand.git
cd DisplayOnDemand
SIGN_ID=- ./build.sh
```

`SIGN_ID=-` signs the app for your own Mac only. Without it, the script uses the Developer ID certificate in your keychain. The script creates `DisplayOnDemand.app` and `DisplayOnDemand.zip`, and runs a short self-test.

## Under the hood

All the code is in [main.swift](main.swift), with no dependencies.

- **Turning the picture off:** macOS has no public call for this, so the app uses a private one, `SLSConfigureDisplayEnabled`. A macOS update could break it, and it rules out the App Store.
- **Spotting USB-C monitors:** the hardware registry lists each video link with its port type, and still does while the picture is off. Each cable connection has its own ID, which is how the app recognizes a new plug-in.

## License

[MIT](LICENSE)
