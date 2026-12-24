<h1 align="center">
  <br>
  <a href="http://theboring.name"><img src="https://framerusercontent.com/images/RFK4vs0kn8pRMuOO58JeyoemXA.png?scale-down-to=256" alt="Boring Notch" width="150"></a>
  <br>
  Boring Notch
  <br>
</h1>


<p align="center">
  <a title="Crowdin" target="_blank" href="https://crowdin.com/project/boring-notch"><img src="https://badges.crowdin.net/boring-notch/localized.svg"></a>
  <img src="https://github.com/TheBoredTeam/boring.notch/actions/workflows/cicd.yml/badge.svg" alt="TheBoringNotch Build & Test" style="margin-right: 10px;" />
  <a href="https://discord.gg/c8JXA7qrPm">
    <img src="https://dcbadge.limes.pink/api/server/https://discord.gg/c8JXA7qrPm?style=flat" alt="Discord Badge" />
  </a>
  <a href="https://www.ko-fi.com/alexander5015">
    <img src="https://srv-cdn.himpfen.io/badges/kofi/kofi-flat.svg" alt="Ko-Fi" />
  </a>
</p>

<p align="center">
  <a href="https://trendshift.io/repositories/14815?utm_source=repository-badge&amp;utm_medium=badge&amp;utm_campaign=badge-repository-14815" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/repositories/14815" alt="TheBoredTeam%2Fboring.notch |    Trendshift" width="250" height="55"/></a>
</p>
<!--Welcome to **Boring.Notch**, the coolest way to make your MacBook's notch the star of the show! Forget about those boring status bars—our notch turns into a dynamic music control center, complete with a snazzy visualizer and all the music controls you need. It's like having a mini concert right at the top of your screen! -->

Say hello to **Boring Notch**, the coolest way to make your MacBook’s notch the star of the show! Say goodbye to boring status bars: with Boring Notch, your notch transforms into a dynamic music control center, complete with a vibrant visualizer and all the essential music controls you need. But that’s just the start! Boring Notch also offers calendar integration, a handy file shelf with sharing support, a complete MacOS OSD replacement and more!

<p align="center">
  <img src="https://github.com/user-attachments/assets/2d5f69c1-6e7b-4bc2-a6f1-bb9e27cf88a8" alt="Demo GIF" />
</p>

<!--https://github.com/user-attachments/assets/19b87973-4b3a-4853-b532-7e82d1d6b040-->
---
<!--## Table of Contents
- [Installation](#installation)
- [Usage](#usage)
- [Roadmap](#-roadmap)
- [Building from Source](#building-from-source)
- [Contributing](#-contributing)
- [Join our Discord Server](#join-our-discord-server)
- [Star History](#star-history)
- [Buy us a coffee!](#buy-us-a-coffee)
- [Acknowledgments](#-acknowledgments)-->

## Installation

**System Requirements:**
- macOS **14 Sonoma** or later
- Apple Silicon or Intel Mac

---

### Option 1: Download and Install Manually

<a href="https://github.com/TheBoredTeam/boring.notch/releases/latest/download/Boring%20Notch.dmg" target="_self"><img width="200" src="https://github.com/user-attachments/assets/e3179be1-8416-4b8a-b417-743e1ecc67d6" alt="Download for macOS" /></a>

1. Open the downloaded `Boring Notch.dmg` file.
2. Drag **Boring Notch** onto the **Applications** folder in the installer window.
3. Wait for the copy to finish.
4. Eject the Boring Notch disk image in Finder.
5. Open **Boring Notch** from your **Applications** folder.

The installed app stays available after you eject the disk image. Opening the app inside the installer does not install it.

> [!IMPORTANT]
> Release builds are not notarized with Apple (macOS will warn you that Boring Notch is from an unidentified developer on first launch). This is expected behavior.
>
> You'll need to bypass this before the app will open. You only need to do this once. Use one of the methods below.

---

#### Recommended: Terminal (Always Works)

This is the quickest and easiest method. It only requires a single command and works consistently for all users. System Settings can sometimes fail and won't work for non-admin users.

After moving Boring Notch to your Applications folder, run:

```bash
xattr -dr com.apple.quarantine "/Applications/Boring Notch.app"
```

Then open the app normally.

---

#### Alternative: System Settings

> [!NOTE]
> This method doesn't work for all users. If this doesn't work, use the Terminal method above.

1. Try to open the app — you'll see a security warning.
2. Click **OK** to dismiss it.
3. Open **System Settings** > **Privacy & Security**.
4. Scroll to the bottom and click **Open Anyway** next to the Boring Notch warning.
5. Confirm if prompted.

---

### Option 2: Install via Homebrew

You can also install using [Homebrew](https://brew.sh). The Homebrew installation automatically bypasses the macOS security warning described above.

```bash
brew install --cask TheBoredTeam/boring-notch/boring-notch
```

## Usage

- Launch the app, and voilà—your notch is now the coolest part of your screen.
- Hover over the notch to see it expand and reveal all its secrets.
- Use the controls to manage your music like a rockstar.
- Click the star in your menu bar to customize your notch to your heart's content.

## ✨ What's new in this fork

Most of these are switches under **Settings → Features**: a short recommended set is on by default and the rest are opt-in. The full list is in [CHANGELOG.md](CHANGELOG.md).

- **Layout and search**: reorder modules and tabs, save presets, search files, clipboard, lyrics and commands in one place, and pin anything.
- **Feel**: haptics, sound packs and fluid motion, each with a Try button. Reduce motion, reduce transparency and increase contrast apply to the notch only.
- **Music**: eight more visualizer styles, cross-fade between tracks, video and podcast skip buttons with time left, and lyrics you can download ahead of time.
- **Files and clipboard**: action chips for copied phone numbers, addresses, parcels and dates; compress images and strip location; Quick Look on downloads.
- **Extras** (Settings → Extras): Low Power Mode toggle, night dimming, eye-break reminders, QR codes, a message to your own iPhone, a screen that dims when you walk away and brightens as you return, and an Apple Watch remote.
- **Diagnostics**: shows which permissions and helpers are missing and links to the right System Settings pane.

### Limits worth knowing

- **Low Power Mode** can only be changed by an administrator, so macOS asks for your password each time.
- **Night mode** uses a schedule or Dark Mode. Apps cannot read the Mac's ambient light sensor.
- **Walk-away dimming** uses the built-in camera, and only while you haven't touched the Mac for 15 seconds, so its green light shows then. It never changes your brightness setting (a layer is drawn on top, so automatic brightness keeps working) and any key press or mouse move clears it at once.
- **QR reading** works on an image you copied (take a screenshot to the clipboard with ⌃⌘⇧4) because reading the live screen would need Screen Recording permission.
- **Video awareness** adds skip buttons and time left. macOS does not share chapters or skip-intro markers.
- **Lyrics download** covers the first 500 songs of your Apple Music library.
- **Message to yourself** sends through the Messages app, so macOS asks once to let the helper control it.

### Apple Watch app

The Watch app is the `BoringNotchWatch` target. Turn on **Settings → Extras → Apple Watch** on the Mac, which shows the Mac's address and a pairing code. In Xcode, pick your own signing team for the `BoringNotchWatch` target and run it on your watch, then type the address and code into it once. The watch must be on the same Wi-Fi as the Mac. It shows what is playing and has play/pause, next and previous.

It talks to the Mac over plain HTTP on the local network, because watchOS does not allow Bonjour or raw sockets for this kind of app. The Mac answers only requests that carry the pairing code, and five wrong codes lock pairing for five minutes. Only what's playing and those three controls are exposed.

### Edit the notch

Tap the pencil in the open notch (beside the gear) and it changes to **Done**. While it is on:

- **Home tab**: widgets wiggle; each has a remove badge and a size button (small, medium, large), and you drag them to reorder.
- **Tools tab**: every button can be removed, made wide, or dragged to a new place.
- **Tabs**: drag to reorder, remove with the badge.
- **+**: opens the *Customize the notch* window with everything you can put on the notch: widgets and Tools buttons (adding one shrinks the others if there isn't room), the Tools tab, and the tab bar.

Presets in Settings → Layout save and restore the whole arrangement.

### My PC (Windows companion)

Pairs the Mac with a small Windows program (`companion/windows`, Python) over your local network. **Setup is in [companion/windows/README.md](companion/windows/README.md)**; then pair in Settings → My PC with the six-digit code the PC shows. Once paired:

- **Screen**: see each other's screen in a window (H.264, hardware encoded, up to 60 fps) with the other machine's sound. Quality is Auto, Sharp, Balanced or Fast.
- **Control**: mouse and keyboard both ways (Ctrl on the PC is Cmd on the Mac); lock, sleep, restart or shut down the other machine.
- **Clipboard**: copied text and pictures both ways, with a history on each side.
- **Files**: drop files on the notch's **Send to PC** zone, or use the item menu on the shelf. Files from the PC wait on the shelf and are never saved until you drag them out or choose **Save to…**.
- **In the notch**: the **My PC** button in the Tools tab opens a card with all of this, and it can be a Home widget.
- **Updates**: the Mac app carries the companion's files and updates the PC over the link; a bad update rolls itself back.

Everything travels over one TLS connection on port 48800. The Mac pins the PC's certificate at pairing and proves itself with a token kept in the Keychain. Pause sharing, control, clipboard, sound, files and updates each have a switch.

- Control is on once paired, so only pair machines you trust on a network you trust.
- A sleeping or powered-off PC can't be woken (no Wake-on-LAN).
- Over Wi-Fi the sound is held back about 110 ms (and the picture by the same amount) so it stays smooth; the "Smooth sound" slider changes that.

## 📋 Roadmap
- [x] Playback live activity 🎧
- [x] Calendar integration 📆
- [x] Reminders integration ☑️
- [x] Mirror 📷
- [x] Charging indicator and current percentage 🔋
- [x] Customizable gesture control 👆🏻
- [x] Shelf functionality with AirDrop 📚
- [x] Notch sizing customization, finetuning on different display sizes 🖥️
- [x] System OSD replacements (volume, brightness, backlight) 🎚️💡⌨️
- [ ] Bluetooth Live Activity (connect/disconnect for bluetooth devices) 
- [ ] Weather integration ⛅️
- [x] Customizable Layout options 🛠️
- [ ] Lock Screen Widgets 🔒
- [ ] Extension system 🧩
- [ ] Notifications (under consideration) 🔔
<!-- - [ ] Clipboard history manager 📌 `Extension` -->
<!-- - [ ] Download indicator of different browsers (Safari, Chromium browsers, Firefox) 🌍 `Extension`-->
<!-- - [ ] Customizable function buttons 🎛️ -->
<!-- - [ ] App switcher 🪄 -->

<!-- ## 🧩 Extensions
> [!NOTE]
> We’re hard at work on some awesome extensions! Stay tuned, and we’ll keep you updated as soon as they’re released. -->

## Building from Source

### Prerequisites

- **macOS 15.6 or later**
- **Xcode 26 or later**

### Installation

1. **Clone the Repository**:
   ```bash
   git clone https://github.com/TheBoredTeam/boring.notch.git
   cd boring.notch
   ```

2. **Open the Project in Xcode**:
   ```bash
   open boringNotch.xcodeproj
   ```

3. **Build and Run**:
    - Click the "Run" button or press `Cmd + R`. Watch the magic unfold!

## 🤝 Contributing

We’re all about good vibes and awesome contributions! Read [CONTRIBUTING.md](CONTRIBUTING.md) to learn how you can join the fun!

## Join our Discord Server

<a href="https://discord.gg/GvYcYpAKTu" target="_blank"><img src="https://iili.io/28m3GHv.png" alt="Join The Boring Server!" style="height: 60px !important;width: 217px !important;" ></a>

## Star History
<!-- BROKEN: GitHub now restricts the stargazer API for privacy reasons
<a href="https://www.star-history.com/#TheBoredTeam/boring.notch&Timeline">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=TheBoredTeam/boring.notch&type=Timeline&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=TheBoredTeam/boring.notch&type=Timeline" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=TheBoredTeam/boring.notch&type=Timeline" />
 </picture>
</a>
-->
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/TheBoredTeam/org-star-chart-updater/main/projects/boring.notch/chart-dark.svg">
   <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/TheBoredTeam/org-star-chart-updater/main/projects/boring.notch/chart-light.svg">
   <img src="https://raw.githubusercontent.com/TheBoredTeam/org-star-chart-updater/main/projects/boring.notch/chart-light.svg" alt="TheBoredTeam/boring.notch GitHub star history">
 </picture>

## Support us on Ko-fi!
<!-- <a href="https://www.buymeacoffee.com/jfxh67wvfxq" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-red.png" alt="Buy Me A Coffee" style="height: 60px !important;width: 217px !important;" ></a> -->
<a href="https://www.ko-fi.com/alexander5015" target="_blank"><img src="https://github.com/user-attachments/assets//a76175ef-7e93-475a-8b67-4922ba5964c2" alt="Support us on Ko-fi" style="height: 70px !important;width: 346px !important;" ></a>

## 🎉 Acknowledgments

We would like to express our gratitude to the authors and maintainers of the open-source projects that made this possible. 

## Notable Projects
- **[MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter)** –  An open-source project that allowed us to use the Now Playing source in macOS 15.4+
- **[NotchDrop](https://github.com/Lakr233/NotchDrop)** – An open-source project that has been instrumental in developing the first version of the "Shelf" feature in Boring Notch.

For a full list of licenses and attributions, please see the [Third-Party Licenses](./THIRD_PARTY_LICENSES) file.

### Icon credits: [@maxtron95](https://github.com/maxtron95)
### Website credits: [@himanshhhhuv](https://github.com/himanshhhhuv)

- **SwiftUI**: For making us look like coding wizards.
- **You**: For being awesome and checking out **boring.notch**!

