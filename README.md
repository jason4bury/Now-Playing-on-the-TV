<p align="center">
  <img src="assets/Now-Playing-on-the-TV.png" alt="Now Playing on the TV icon" width="128">
</p>

# Now Playing on the TV

Show the song playing on your PC full screen on your TV, through a Chromecast, and play its sound there too if you like, or play your own songs and music videos on the TV.

![Version](https://img.shields.io/badge/version-v1.02-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Now-Playing-on-the-TV)

## ✨ Features

Now Playing on the TV is a PowerShell/WPF tool that puts the song playing on your PC on the big screen: a large cover, the title, the artist and the album, and a bar showing how far through the song it is. It works with any TV that has a Chromecast or Chromecast built in (Google TV and Android TV sets, and many more), and the TV changes by itself when the song does.

- **Works with most players**: it reads Windows' own media controls (the ones the volume pop-up shows), so Spotify, Media Player, iTunes, foobar2000, MusicBee, VLC, YouTube Music in a browser and many more all work. No player plug-ins, no accounts, no paid services.
- **Sound on the TV, your choice**: *Picture only* (the sound stays on the PC), *This PC's sound* (whatever the PC plays comes out of the TV too, about a second behind, from any player or browser, with an option to mute the PC's speakers meanwhile), or *My music files* (the TV plays songs from your own list itself).
- **My music files**: add songs, a whole folder or an .m3u/.m3u8 playlist, then Play, Pause, Previous, Next and Shuffle. The TV shows each file's own title, artist, album and cover (or the folder's cover.jpg/folder.jpg). MP3, M4A, FLAC, Ogg, Opus, WAV and WebM files play; nothing is ever deleted.
- **Music videos**: add videos or a whole folder of them, mixed in with your songs if you like. The TV plays each one full screen, with the title and artist in a banner for the first few seconds. MP4 (H.264/AAC) plays on any Chromecast; WebM and MKV play where the TV can show them. Videos the TV can't play, or plays with no picture, are skipped.
- **Play the music video when there is one**: tick it, point it at your music videos folder (videos named *Artist - Title*, in artist folders or not), and songs in your list play as their music video. Names don't have to match exactly: "The Beatles" finds "Beatles", "&" finds "and", and notes such as "(Remastered 2011)", "(Official Video)" or "feat. Someone" are left out. If the TV can't play a video, the song itself plays instead.
- **The TV's remote** can pause, play and skip your music files and videos, if the TV passes its buttons on to the page (not every TV does).
- **Show on TV** with one click.
 Chromecasts on your network are found by themselves, the one you used last is remembered, and **Stop** puts the TV back to its usual screen. If the TV is showing something else (YouTube, Netflix ...), it asks first.
- **The TV page**: a large cover (or a drawn record when a song has none), title, artist, album, a progress bar with the time gone and the length, a Paused sign, and which app it's coming from. The dark cyan background takes a hint of the cover's colours.
- **Nothing playing**: a calm clock with the date, until you play some music.
- **Keep showing the song while it's paused**, or switch to the clock after a minute. **Clock in the corner** of the TV page if you like.
- **Kind to OLED TVs**: the page moves a few pixels now and then, so nothing stays in exactly one place.
- **Copes when things go wrong**: the TV switched off, something else cast to it or the network dropping are all spotted and shown, with **Try again**. If the TV can't reach the PC (Windows Firewall), it says so, and Help shows how to allow it.
- **Players' logos aren't shown as covers**: some players send their own logo instead of the album cover. Once the same picture has come with songs from different albums, it's known to be a logo and the drawn record is shown instead.
- **Preview in browser** shows the TV page on your PC.
- **Light, dark or the same as Windows**, Help (F1) and About. It remembers the window's size and place.

## 🖼️ Screenshots

![Now Playing on the TV main window](docs/screenshots/main-window.png)

![My music files: songs and music videos in one list, playing on the TV](docs/screenshots/main-window-music-files.png)

![A music video on the TV, with its title banner](docs/screenshots/tv-page-music-video.png)

![What the TV shows](docs/screenshots/tv-page.png)

![A paused song with no cover](docs/screenshots/tv-page-paused.png)

![Nothing playing](docs/screenshots/tv-page-nothing-playing.png)

*The songs and videos in the screenshots are made up.*

## 📋 Requirements

- Windows 10 (version 1809 or later) or Windows 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- A TV with a Chromecast plugged in, or Chromecast built in, on the same network as the PC.

## 📦 Installation

1. Download `Now-Playing-on-the-TV-v1.02.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Now Playing on the TV.cmd** in the unzipped folder. It makes a **Now Playing on the TV** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Now Playing on the TV.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Now Playing on the TV v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Now Playing on the TV.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1 -Colour '#RRGGBB'` draws the icon in the app's colour; it isn't part of the release.

## 🚀 Usage

1. Play some music on the PC. Now Playing on the TV shows the song, its cover and the app it's playing in.
2. Pick your TV in **Show it on** (click **Look again** if you've just switched the TV on).
3. Pick what the TV plays in **Sound on the TV**: *Picture only*, *This PC's sound* or *My music files* (then add some songs or music videos in the list on the right, and tick **Play the music video when there is one** if you have a music videos folder).
4. Click **Show on TV** (or **Play** for your music files). After a few seconds the TV shows the song, and keeps up as the songs change.
5. Click **Stop** when you're done, or just close the app: the TV goes back to its usual screen (and the PC's speakers come back on, if the app muted them).

**Windows Firewall:** the TV gets the page from a small web server in the app (port 8781, or the next free one). The first time, Windows may ask whether Windows PowerShell can use the network: tick **Private networks** and click **Allow**.

**How it reaches the TV:** the Chromecast opens the page with [DashCast](https://github.com/madmod/dashcast), a free receiver app for showing web pages on a Chromecast. Nothing needs installing on the TV.

**How the sound gets there:** with *This PC's sound*, the app listens to what the PC is playing (Windows' own loopback recording, no drivers or add-ons) and sends it to the TV page, which plays it with a small cushion so it doesn't break up: the TV is about a second behind the PC. With *My music files*, the TV page plays the file (song or music video) itself from the app's little web server, so the PC is free for other things. The TV's own volume sets how loud it is.

## ⚙️ Configuration

**Settings** has the look (Light, Dark or the same as Windows), your music videos folder (with Browse and Clear) and the address of a Chromecast that isn't found by itself (some routers block the way Chromecasts are found), with a Clear button. The two TV page ticks are on the main window.

**Where settings live:** the TV you picked, the ticks, the sound choice, your list of music files and videos (where they are, not the files), your music videos folder,
 the window's size and place and any player logos it has spotted are in `%APPDATA%\Now Playing on the TV\settings.json`. They stay on your PC and are never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch them. Nothing is sent anywhere except to your own TV, on your own network.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
