<img src="icons/kantar_ikon.png" width="96" alt="App icon: a truck sounding its horn">

# Kantar Uyarı: weigh station alerts for truck drivers

A Flutter app (Android + iOS) that warns truck drivers in Türkiye before they reach a roadside inspection
station (*kantar*). When the driver is on the station's road **and heading toward it**, the app posts a
notification with a truck horn sound at **10 km** and again at **1 km**.

**Why it exists:** trucks are required to stop at these stations, and drivers who miss one can face astronomical fines.
The app was built to prevent that by reminding them in time to pull in.

It is built to stay out of the way: one screen, no map, no account, and no other pop-ups between the two alerts.
It keeps working when the phone is locked or the app is closed, and it needs **no internet connection** on the road.

<p align="center">
  <img src="docs/screenshots/intro.png" width="240" alt="First launch: explains the two permissions the app needs">
  <img src="docs/screenshots/tracking.png" width="240" alt="Tracking on, showing the next station and the distance to it">
  <img src="docs/screenshots/alert-10km.png" width="240" alt="Horn notification: station 10 km ahead">
</p>

The user interface is in Turkish, because its users are.

## Highlights

- **Direction-aware, offline road matching.** A plain radius check would also alert drivers on parallel roads and on the
  opposite carriageway. Instead, every station ships with its precomputed 13 km approach path. An alert fires only if the
  driver is within 50 m of that path and moving along it, and the distance is measured along the road.
- **Tracking that survives a closed app.** On Android it runs in a location foreground service. On iOS it runs in a second,
  headless Flutter engine; if the user swipes the app away, iOS relaunches it in the background through
  significant-location changes and a region exit.
- **Own data pipeline.** Python scripts merge OpenStreetMap and Overture Maps records, filter out private weighbridges, and
  find each approach path with a Dijkstra search that runs *against* traffic on the road graph.
- **Tested against real data.** The alert logic is plain Dart with no platform code. The tests drive all 67 approach paths
  in the bundled data set and check that both alerts fire at the right distance and that stations on the opposite
  carriageway stay silent.
- **Handles imperfect GPS.** Phones may report a missing speed or heading as `0`, or a heading that contradicts the actual
  movement. In both cases the app relies on the real displacement.

## How it works

```mermaid
flowchart TB
  subgraph build["Build time (Python)"]
    OSM[OpenStreetMap] --> P[Filter and merge]
    OV[Overture Maps] --> P
    P --> R[Trace 13 km approach paths]
    R --> J[(stations.json)]
  end
  subgraph phone["On the phone (Dart)"]
    G[GPS] --> M[Motion estimator]
    M --> E[Alert engine]
    E --> N[Horn notification]
    E -.optional.-> T[Voice readout]
  end
  J --> E
```

| Path | Role |
|---|---|
| `lib/services/alert_engine.dart` | Decides when to alert; platform-free |
| `lib/services/motion.dart` | Cleans up speed and heading |
| `lib/services/tracker.dart` | Connects GPS, alert engine and notifications |
| `lib/services/background.dart` | Hosts the tracker outside the UI on both platforms |
| `tool/ios/AppDelegate.swift` | Headless engine and background relaunch on iOS |
| `tool/fetch_stations.py`, `tool/station_roads.py` | Data pipeline |
| `tool/make_icon.py`, `tool/make_sound.py` | Generate the app icon and the horn sound |
| `tool/patch_platforms.py` | Applies the native Android/iOS configuration |

## Getting started

Requires the Flutter SDK (developed with 3.50).

```bash
flutter pub get
flutter test
flutter run            # Android phone or a simulator
flutter run --release  # iPhone; choose your own team in Xcode under Signing & Capabilities
```

To rebuild the station data (only the Python standard library is needed):

```bash
python3 tool/fetch_stations.py           # fresh data from OpenStreetMap, takes a few minutes
python3 tool/fetch_stations.py --cache   # reuse earlier responses
```

To add a missing station, append a row to `data/ek_istasyonlar.csv` and run the script again with `--cache`. The coordinates
must be on the station's own side of the road; `yon=iki` also adds the opposite carriageway.

### On the phone

- **iPhone:** allow notifications, and set location to **Always** with **Precise Location** on. The horn is silent when the
  phone is muted or in a Focus mode. After the app is swiped away, iOS can take a few minutes to relaunch it.
- **Android:** some manufacturers stop background services. If alerts don't arrive, set the app's battery usage to
  **Unrestricted**.

## Status and limits

- The data set has **60 inspection stations** and **7 unverified weighbridges** (December 2026). There are officially 104
  stations and no public list with coordinates, so some are missing. The app cannot warn about a station it doesn't know.
- Full drives, including with the app closed, were tested on the iOS simulator and the Android emulator. Testing on real
  roads is the next step.
- At the Şanlıurfa motorway interchange both directions share a road, so the opposite station may alert too.
- The app is an aid. It does not replace road signs or the driver's own responsibility.

## Data sources

- Station and road data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the
  [Open Database License](https://opendatacommons.org/licenses/odbl/1-0/).
- Additional stations from [Overture Maps Foundation](https://overturemaps.org) places data, under
  [CDLA-Permissive-2.0](https://cdla.dev/permissive-2-0/), checked one by one against satellite imagery.
