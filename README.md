# pixelplane

A small always-on-top macOS widget that tracks one commercial flight, drawn in a pixel-art style. It shows the origin and destination codes, a dotted route line with a plane sprite positioned by flight progress, departure and arrival times in each airport's local time, and a status chip (on time, delayed, boarding, en route, landed, or cancelled).

## Setup

pixelplane gets flight data from AeroDataBox through RapidAPI.

1. Sign up for a free RapidAPI account at [rapidapi.com](https://rapidapi.com).
2. Subscribe to the [AeroDataBox API listing](https://rapidapi.com/aedbx-aedbx/api/aerodatabox) on the free Basic plan.
3. Copy your RapidAPI key from the listing's dashboard.
4. Create `~/.config/pixelplane/config.json` with:

```json
{
  "apiKey": "your-rapidapi-key"
}
```

Without a key, pixelplane runs in mock mode: it shows a built-in demo flight (DL1178, MCO to ATL) so you can see the widget working before you sign up. A newly added key is picked up automatically within 30 seconds, no restart needed.

The free Basic plan is capped at 600 units a month. pixelplane only polls while a tracked flight is active (from 3 hours before scheduled departure until 30 minutes after estimated or actual arrival), every 5 minutes. Outside that window it fetches once and then goes idle, to stay well under the cap.

## Using it

Right-click the widget for "Track Flight...", "Refresh Now", "Clear Flight", and "Quit". Left-clicking the widget while idle also opens the track dialog. Enter a flight designator (for example DL1234) and a date, then click Track.

Drag the widget by its background to move it. Its position is remembered across launches.

## Build and test

```
swift build -c release
./test.sh
./build.sh
```

`build.sh` builds a release binary, assembles `pixelplane.app`, signs it with the `jhfranco-codesign` identity, and installs it to `~/Applications/pixelplane.app`.

`test.sh` runs the test suite with the extra framework and linker flags Swift Testing needs under Command Line Tools only (no Xcode). See the comment at the top of the script for why those flags are required.
