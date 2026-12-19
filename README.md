# Lineup

A straight-line walking app for iPhone, for GeoWizard-style missions. Set a start and a bearing (or an end point). Lineup shows how far you are off the line, keeps tracking with the screen locked, alerts you when you drift, grades your run by maximum deviation and exports a GPX.

## Features

- Line from a start point plus a bearing and length, or a start point plus an end point (tap the map or use your location)
- Map with the line, 25 m and 100 m corridors, and your track
- Live distance off the line (left/right), a turn hint from the compass, distance done and left
- Max deviation, grade (Platinum < 25 m, Gold < 50 m, Silver < 75 m, Bronze < 100 m) and % of time within 25 m
- Background tracking with the screen locked
- Alerts: haptic and sound when the app is open, a notification when the screen is locked
- Battery saver and a GPS accuracy filter (poor fixes are recorded but not scored)
- Session saved on the phone, so a crash doesn't lose your track
- GPX export, e.g. for Linesman

## Building

Each push to `main` builds an unsigned `Lineup.ipa` with GitHub Actions (see `.github/workflows/build.yml`). The Xcode project is generated from `project.yml` with XcodeGen.

## Installing on an iPhone without a Mac

1. Open the latest run in the **Actions** tab and download the **Lineup-ipa** artifact. Unzip it to get `Lineup.ipa`.
2. On Windows, install iTunes and iCloud from Apple's website, then install [Sideloadly](https://sideloadly.io).
3. Plug in the iPhone and tap **Trust** on the phone. Drag `Lineup.ipa` into Sideloadly, enter your Apple ID and press **Start**.
4. On the iPhone, turn on Settings → Privacy & Security → **Developer Mode** and restart.
5. Go to Settings → General → VPN & Device Management and trust your Apple ID.
6. Open Lineup, allow location, then set it to **Always** (Settings → Lineup → Location) so it tracks with the screen locked. Allow notifications.

With a free Apple ID the app stops working after 7 days. Re-sign it with Sideloadly to keep using it.
