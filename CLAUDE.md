# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Flutter app (Android + iOS) for truck drivers. When the driver is on the road a weigh/inspection station ("kantar") sits on and is heading toward it, the app posts a notification with a custom horn sound at **10 km and 1 km**. Voice readout (TTS) is optional and off by default. All user-facing text and TTS are in Turkish; keep it that way. Everything a visitor of the public repo reads is in English, because the repo is part of the owner's CV: README, code comments, docstrings, test names, script messages, commit messages and release notes. In the README, update its numbers and screenshots (`docs/screenshots/`) when they change. OpenStreetMap/Overture attribution lives in the README and in `stations.json`; the owner removed it from the app screen.

Product constraints the owner set: keep the app **very simple** (one screen, no extra features); don't distract the driver: nothing on screen except at the two alert points, and only the unavoidable silent Android tracking notification in between. No paid or online APIs at runtime: the "same road?" check is done offline from bundled OSM data.

## Commands

```bash
bash tool/setup.sh                 # generates android/ and ios/ via flutter create (if missing), runs patch_platforms.py, pub get
python3 tool/fetch_stations.py     # rebuilds assets/stations.json from OpenStreetMap (~5 min, ~95 Overpass queries)
python3 tool/fetch_stations.py --cache   # reuse cached Overpass responses in build/overpass_cache
python3 tool/make_sound.py         # regenerates sounds/kantar_korna.wav, then rerun tool/patch_platforms.py
python3 tool/make_icon.py          # redraws the app icon into icons/ (needs Pillow), then rerun tool/patch_platforms.py
flutter analyze
flutter test                                              # all tests
flutter test test/alert_engine_test.dart --plain-name "distance text"   # single test
flutter run                        # Android phone over USB (USB debugging on)
flutter build apk --release
flutter run --release                                     # iPhone: must be Release, a Debug build won't open once unplugged
```

- `android/` and `ios/` are **generated**, not hand-written. Every native change lives in `tool/patch_platforms.py` (idempotent): manifest permissions, TTS `<queries>`, the `BackgroundService` `<service>` override with `foregroundServiceType="location"`, core library desugaring + `compileSdk >= 37` (required by flutter_local_notifications), copying the horn sound into `res/raw` with a `keep.xml`, copying the app and notification icons from `icons/`, iOS usage strings and background modes. Change it there and rerun it; don't edit the manifest/gradle/Info.plist directly.
- iOS native code lives in `tool/ios/AppDelegate.swift`; `patch_platforms.py` copies it to `ios/Runner/` and adds `kantar_korna.wav` to the Xcode project's resources. Everything else in `project.pbxproj` (signing team etc.) belongs to the owner: never regenerate or overwrite `ios/`.
- Android notification sound is bound to the channel and can't be changed after creation: if the sound changes, bump the channel id (`kantar_korna_v1`) in `lib/services/notification_service.dart`.
- Android tints notification icons to a single colour, so notifications use the white silhouette `ic_stat_kantar`, never the launcher icon. `ic_bg_service_small` is the same silhouette overriding the `flutter_background_service` plugin's own icon; it must exist in every density the plugin ships.
- Public Overpass servers are often overloaded; `fetch_stations.py` cycles through several mirrors with backoff.

## Architecture

`lib/ui/home_screen.dart` is the only screen. First launch shows a permission intro (notifications, then "while in use" location); later launches auto-start tracking when permission is already granted and the user hasn't pressed Durdur (`Settings.trackingWanted`).

- **Tracking runs outside the UI.** `services/tracker.dart` (`Tracker`) owns the location stream → `MotionEstimator` → `AlertEngine` → `NotificationService` (+ `SpeechService` if the voice setting is on) and is UI-independent. `services/background.dart` (`BackgroundTracking`) hosts it per platform; the screen only starts/stops it and shows "next station" status events. Each host has its own plugin instances, re-inits notifications/TTS itself and re-reads SharedPreferences with `reload()`.
  - **Android** (`androidTakipMain`): `flutter_background_service` foreground service (`stopWithTask=false`, type `location`, silent ongoing notification on channel `kantar_takip_v1`). Two traps, both of which fail silently while the UI still says tracking is on: (1) the service must be started while the app is resumed, otherwise Android 14+ denies it location; hence `HomeScreen._sync()` starts only when resumed and re-promotes on every resume; (2) geolocator's Google fused client needs an Activity when "Location Accuracy" is off, so `forceLocationManager: true` is required.
  - **iOS** (`iosTakipMain`, started by `TrackingHost` in `AppDelegate.swift`): a second, headless `FlutterEngine`. After a user swipe-kill iOS relaunches the app in the background via significant-location-change + an exit region around the last position (needs "Always" permission); no scene/UI engine exists then, so tracking must never depend on the UI engine. Channels: `kantar/ekran` (UI ↔ native), `kantar/takip` (tracker ↔ native). `UNUserNotificationCenter.delegate` must be set or notifications are swallowed while the app is open. Don't add `dev.flutter.background.refresh` to Info.plist: the plugin would register it twice (two engines) and crash.
- **`services/motion.dart`**: platforms report a missing/unverified speed or heading as `0.0`, so 0 does not mean "stopped"; both are then derived from displacement. Without this no alert ever fires on such devices. A device heading that contradicts the actual displacement by more than 45° (≥ 50 m within 5 s) is ignored; the Android emulator's `geo fix` reports such wrong headings and it delayed the 1 km alert.
- **`services/alert_engine.dart`** is the core logic and is deliberately platform-free (numbers in, `AlertEvent`s out). `test/` covers it with synthetic cases and by driving every approach path in the real `assets/stations.json`. Rules it enforces:
  - thresholds `[1000, 10000]`; each fires once per station. A threshold first reached late (app opened, or driver joins the road, inside 10 km) fires once at the current distance;
  - stations **with road data** (`Station.paths`): alert only if within 50 m of an approach path *and* heading within 60° of that path segment's direction. Distance is remaining distance along the path;
  - stations **without road data**: fall back to straight-line distance plus "ahead" = bearing within ±70° of heading (checked when ≥400 m away);
  - no new alerts below 4 m/s (~14 km/h) or with unknown heading (negative);
  - a station is marked passed when straight-line distance starts increasing within 1 km (for road stations: only while off the approach path). State for stations beyond 15 km is reset.
- **`models/station.dart`**: `RoadPath` holds an approach polyline ordered far→station plus precomputed remaining distance per vertex and a bounding box used to skip non-nearby paths cheaply.
- **`services/station_repository.dart`**: loads only the bundled `assets/stations.json`. The app must still start if the asset is empty or broken.
- **`services/settings.dart`**: SharedPreferences for the voice toggle, "intro seen" flag and "tracking wanted" flag.

### Testing a drive for real

Unit tests can't catch the platform traps above; after touching tracking, simulate a drive with the app in the background *and* swiped away:
- iOS simulator: `xcrun simctl location <udid> start --speed=200 --interval=1 lat,lon lat,lon …` using points of a station's `road.paths`. The simulator moves slower than `--speed` when the points are close together (on the Karamürsel path the two alerts come ~72 s apart), so watch long enough before calling an alert missing.
- Android emulator: loop `adb emu geo fix <lon> <lat> 800 10 60`; check `adb shell dumpsys activity services com.kantaruyari.kantar_uyari` shows `isForeground=true … types=0x00000008`.

Verified this way on simulator/emulator (Dec 2026); not yet on a physical phone (OEM battery killers, real iOS relaunch delay).

### Station data pipeline

`tool/fetch_stations.py` runs two Overpass queries (weighbridge tags; official-sounding names, with Turkish İ/ı/ğ spelled out because Overpass's case-insensitive match doesn't fold them) and classifies each object as `kdi` (official inspection station) or `kantar` (unnamed weighbridge right beside a motorway/trunk road, not visibly private; shown as "doğrulanmamış"). Matching on the bare word "kantar" is what once filled the list with streets, pharmacies and bus stops; `test/stations_data_test.dart` guards against it. Two hand-reviewed files adjust the result:
- `data/ek_istasyonlar.csv`: stations found in Overture Maps places (one-off DuckDB query on names, Dec 2026), each checked against satellite imagery. These win over OSM records within 700 m in the same direction and give them their names. `yon=iki` adds the opposite carriageway; `tur=kantar` marks it unverified.
- `data/elenen_osm.csv`: OSM weighbridges that imagery shows inside a port, truck park, silo etc.

Don't copy Google Maps/Places data into either file: its terms forbid storing it. There are officially 104 stations; no public list with coordinates exists. Another legitimate source is public KGM tender notices, which name stations by road and mevki; find the spot on satellite imagery (truck queue, rumble strips, concrete apron on one side) and add it to the CSV: Karamürsel Tepeköy was found this way (Dec 2026). Known gaps: Yazıhan (Malatya), the two Diyarbakır stations opened in 2025, Ömerli 2 (Istanbul), and from tenders Kayseri–Niğde (805-05, km 48+300, both sides), Kütahya–Bozüyük, Karaömerler (Konya), Görgü (Malatya–Adıyaman).

`tool/station_roads.py` then fetches the major-road network around each candidate and finds the approach path: the nearest main road (side roads and links are penalised), then a Dijkstra search **upstream** (against traffic) for the most natural 13 km route (same ref/class, straight on; turns, links and doubling back are expensive). Refs are normalised first ("D-100" = "D100" = "D100-06"), and a route that comes back past the station is forbidden: without both, the search U-turned onto the opposite carriageway, so the wrong direction was alerted and the right one wasn't. A oneway road yields one path, a two-way road two. Candidates without a road are dropped, and the script refuses to write if any road query failed. It prints every station whose path is shorter than 10 km; that list should be empty.
