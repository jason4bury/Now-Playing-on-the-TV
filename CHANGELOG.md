# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Sound on the TV, My music, Music videos, The TV page, If it doesn't work and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.03] - 2026-12-26

### Changed
- A playlist line with a file address the app can't read is still skipped, but it now says so in its log instead of saying nothing.
- Notes in the code now explain the other places where the app ignores a problem on purpose. Nothing else works differently.

## [1.02] - 2026-12-26

### Changed
- A Chromecast that connects but then says nothing is given up on after 15 seconds, with a plain message ("The Chromecast at ... didn't answer within 15 seconds. Check the TV is switched on, then try again.") and Try again, instead of the app waiting for ever. Help says so.

## [1.01] - 2026-12-21

### Added
- Music videos in My music files: **Add videos** and **Add video folder** (MP4, M4V, MOV, MKV and WebM; MPG, AVI and WMV aren't added as the TV's page can't play them). Songs and videos mix in one list, with a note or a film-strip icon in front of each line, and the count says how many of each.
- The TV page plays a music video full screen (black bars where it doesn't fill the screen), with a **MUSIC VIDEO** banner showing the title and artist for the first few seconds, and a Paused sign. The corner clock is hidden over a video.
- **Play the music video when there is one**: a song in the list plays as its music video when the music videos folder has one. Matched by artist and title ("The" and accents ignored, "&" = "and", "feat." and version notes such as "(Remastered 2011)" or "(Official Video)" left out); videos named *Artist - Title*, in artist folders or not; the folder is looked through afresh each time the tick is turned on. Songs with a video show a film strip after their note. If the TV can't play the video, the song itself plays instead.
- Settings: **Music videos folder**, with Browse and Clear (starts blank). Asked for the first time the tick is turned on.
- A music video's artist and title come from its name (*Artist - Title*), and the PC shows a picture from the video.
- The TV's remote: Play/Pause (or OK), Next and Previous presses that the TV passes on to the page play, pause and skip in My music files. Not every TV passes them on.

### Changed
- A music video's sound plays through the same audio player as songs, with the picture in a muted video player kept in step (within a third of a second). On a Chromecast, a video player in DashCast's page shows the picture but its sound isn't heard.
- A video that plays with sound but no picture on the TV (a kind it can't show) is skipped, like one that can't be played at all.
- A music video file with no sound in it at all is spotted after a few seconds: the app says so, and a song playing as its music video plays as the song instead.
- The "couldn't play" message names the song's title rather than its file name.

## [1.00] - 2026-12-13
First release.

### Added
- Reads the song playing on the PC from Windows' media controls (title, artist, album, cover, position and length, playing or paused, and the app playing it), so most music players and browsers work. When several are open, the one playing wins.
- Show on TV: finds Chromecasts on the network (mDNS), remembers the one used last, and opens a full-screen page on it through DashCast (the Quiz Maker approach, including waiting for DashCast to be ready). Stop puts the TV back to its usual screen. Asks first if the TV is showing another app, or seems to be in standby.
- A small web server on the PC (port 8781 or the next free one) for the TV page, what's playing and the cover. The page asks once a second and moves the progress bar between times by itself.
- The TV page: large cover or a drawn record, title, artist, album, progress bar with times, Paused sign, the app it's from, and a background in deep cyan with a hint of the cover's colours. Song changes fade across. A calm clock and date when nothing is playing.
- Ticks: Keep showing the song while it's paused (otherwise the clock after a minute paused), and Clock in the corner.
- Gentle drift of the page every minute, to look after OLED screens.
- Spots the TV being switched off, another app taking over, the network dropping and the TV not reaching the PC (Windows Firewall), with Try again.
- Players' logos sent instead of a cover are spotted (the same picture with songs from different albums) and left out.
- Preview in browser; Settings for the look and a Chromecast's address that isn't found by itself (with a Clear button).
- Sound on the TV, the user's choice: Picture only; This PC's sound (WASAPI loopback capture of whatever the PC plays, sent live to the TV page and played there with Web Audio, about a second behind; optional muting of the PC's speakers while the TV plays it, turned back on at Stop, at close and at the next start after a crash, never unmuting speakers the user muted); or My music files (the TV page plays the files itself from the app's web server, with byte ranges).
- My music files: Add songs, Add folder (the Windows 11 folder picker; folders inside it too), Add playlist (.m3u/.m3u8, relative paths, missing songs counted), Remove, Remove folder, Clear list (files are never deleted); Play/Pause, Previous (back to the start first after a few seconds), Next, Shuffle, double-click to play; each file's own tags and cover (or the folder's cover.jpg/folder.jpg); songs the TV can't play are skipped; the list is remembered. MP3, M4A, AAC, FLAC, Ogg, Opus, WAV and WebM.
- A page open on the PC itself (Preview in browser) never plays the PC's own sound back.
- Light, Dark or the same as Windows; Deep cyan colour (#0E7490); slim rounded scroll bars; Help (F1); About; remembers the window's size and place. Settings in %APPDATA%\Now Playing on the TV.
