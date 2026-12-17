# RideTracker: live trip tracking demo

A ride-hailing "your driver is on the way" screen: a driver's vehicle moves along
real roads on Apple Maps toward the pickup, the bottom sheet follows the trip
through its phases, and every change is pushed from a GraphQL backend over a
WebSocket.

| Phase | Headline | Map |
|---|---|---|
| Driver en route | Pick-up in 5 min | Vehicle, remaining route, "Pick-up spot" |
| Driver arriving (< 200 m) | RAVI is arriving now | Same, plus a "Your driver is arriving" banner |
| Driver arrived | RAVI has arrived | Zoomed in on the pickup, PIN shown |
| On trip | Drop-off at 5:04 PM | Full route to "Destination" |
| Completed / cancelled | You've arrived | "Start another demo trip" |

**Stack:** iOS 17+, SwiftUI, Combine and MapKit. The backend uses Python 3.9+,
Strawberry GraphQL, FastAPI and SQLite.

---

## Running it

### 1. Backend

```bash
cd backend
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000
```

- GraphQL endpoint: `http://localhost:8000/graphql`. Opening it in a browser
  gives the GraphiQL explorer.
- The database file defaults to `backend/ride.db`. Set `RIDE_DB` to use a
  different path.

### 2. iOS app

Open `ios/RideTracker.xcodeproj` in Xcode and run the **RideTracker** scheme on
any iPhone simulator. The simulator shares the Mac's network, so `localhost`
reaches the backend. To point the app at another host, set `RIDE_API_URL` in
the scheme's environment variables, or change `RideAPIURL` in
`ios/Config/Info.plist`.

Each launch books a new demo trip. A full trip lasts about two minutes:
roughly 45 s to the pickup, 6 s waiting at the pickup, then about a minute to
the drop-off.

### 3. Tests

```bash
cd backend && .venv/bin/python -m pytest          # 10 tests
cd ios/Packages/RideTrackingKit && swift test     # 22 tests
```

---

## Architecture

```
┌──────────────── iOS app ────────────────┐        ┌────────────── Backend ──────────────┐
│ SwiftUI views (Map, markers, sheet)     │        │ GraphQL API (Strawberry + FastAPI)  │
│          ▲ @Published state             │  HTTP  │   Query  trip                       │
│ TripTrackingViewModel (Combine, 30 fps) │ ─────▶ │   Mutation startDemoTrip/cancelTrip │
│          ▲ TripServicing protocol       │        │   Subscription tripUpdates  ──┐     │
│ GraphQLTripService                      │   WS   │ TripService: save, then publish│    │
│   ├ GraphQLHTTPClient                   │ ◀════▶ │   ├ SQLite (trips, trip_events)│    │
│   └ GraphQLWebSocketClient              │        │   ├ TripSimulator (fake GPS)   │    │
│     (graphql-transport-ws)              │        │   └ EventBus (topic per trip) ─┘    │
└─────────────────────────────────────────┘        └─────────────────────────────────────┘
```

### How one update travels

1. **The simulator** stands in for the driver's phone. Every 0.5 s it moves the
   vehicle along the route and works out the status and ETA.
2. **TripService** first appends the update to the `trip_events` table, then
   publishes it on the event bus.
3. **The `tripUpdates` subscription** sends the latest saved state first, then
   every new update, and completes when the trip ends.
4. **The WebSocket client** receives the update as a `graphql-transport-ws`
   `next` message.
5. **The view model** ignores any update whose `sequence` is not higher than
   the last one it applied. It then gives the new distance along the route to
   the interpolator.
6. **A 30 fps frame ticker** places the marker at the interpolated distance
   along the route and trims the route line at the same point.

---

## Design decisions

### Backend

- **Layers, each with one job.** `schema.py` only maps between GraphQL and the
  domain. `service.py` holds the trip logic. `repository.py` is the only file
  that contains SQL. `simulation.py` produces the updates. `geo.py` holds the
  pure route maths. Moving to Postgres or PostGIS would only change the
  repository.
- **An append-only event log.** Every update is a row in `trip_events`. The
  newest row is the trip's current state, and the history supports replays,
  analytics and dispute handling.
- **Save, then publish.** Anyone who connects (or reconnects) gets a
  consistent current state from storage. Then live deltas follow.
- **No gaps between snapshot and live updates.** The subscription subscribes to
  the bus *before* it reads the snapshot. Duplicates that this can cause are
  dropped by `sequence`, both on the server and on the client.
- **Restart recovery.** On startup, `resume_active_trips()` restarts the
  simulation of every unfinished trip from its last saved event: the same leg,
  the same distance along the route and the next sequence number. Reconnecting
  clients see one continuous trip.
- **Slow subscribers can't block the bus.** Each subscriber has a bounded
  queue. When it is full, the oldest update is dropped, because for location
  data only the newest point matters.
- **Compact routes.** Routes are sent as Google encoded polylines (precision 5),
  about 8× smaller than JSON coordinate arrays. The seed routes in
  `backend/app/data/routes.json` follow real roads in Electronic City,
  Bengaluru, and were fetched once from OSRM.

### iOS

- **Logic lives in a Swift package.** `RideTrackingKit` holds the models, route
  maths, GraphQL networking and the view model. It does not import SwiftUI or
  MapKit, so `swift test` runs on macOS without a simulator. The app target
  contains only views and the composition root (`AppEnvironment`).
- **Dependencies are injected through protocols.** The view model depends on
  `TripServicing`. The WebSocket client depends on `WebSocketTaskFactory`.
  Tests use fakes for both, including a scripted socket that tests the
  reconnect logic.
- **A hand-written `graphql-transport-ws` client, with no third-party
  dependencies.** It:
  - connects on the first subscription and disconnects after the last one;
  - waits for `connection_ack`, with a timeout;
  - answers server pings and sends keep-alive pings of its own;
  - after a dropped connection, retries with exponential backoff and jitter
    (0.5 s growing to a 5 s cap), then re-subscribes everything still active;
  - keeps all of its mutable state on one serial queue, and uses a generation
    counter to ignore callbacks from sockets it has already closed.
- **The marker moves by distance along the route, not by raw lat/lng.**
  `ProgressInterpolator` tweens between updates over the time gap between
  them, so the marker never jumps. It also never moves backwards. The
  trade-off is that the marker trails reality by one update, about 0.5 s.
  `RouteGeometry` uses precomputed cumulative distances and a binary search, so
  each frame costs O(log n).
- **Data flows one way.** Server updates go to `apply(_:)`, which updates the
  interpolator. Frame ticks go to `renderFrame`, which updates the
  `@Published` state that SwiftUI draws. Views only call intent methods
  (`start`, `cancelTrip`, `restart`, `dismissBanner`).
- **All user-facing text is pure.** `TripPresenter` builds the headlines and
  banner text from state, with the locale and time zone passed in, so all of
  it is unit-tested.
- **The camera frames the route in the visible part of the map.**
  `CameraFraming` builds the map rect from the screen size and the space
  covered by the sheet, so the route always sits above the sheet. The camera
  refits when the status changes and every 6 updates, which zooms it in as the
  driver approaches. It stops following when the user drags the map, and a
  re-center button appears.
- **Native sheet.** The bottom sheet uses `.presentationDetents` with the map
  left interactive behind it, so scrolling and drag-to-expand behave like the
  system sheet.

---

## Project layout

```
backend/
  app/
    main.py          FastAPI app, GraphQL router, startup resume
    schema.py        GraphQL types and operations
    service.py       Trip logic: start, cancel, resume, snapshot-then-stream
    simulation.py    Fake driver: moves along routes, emits updates
    events.py        EventBus interface + in-memory implementation
    repository.py    SQLite schema and queries
    domain.py        Dataclasses and enums
    geo.py           Distance, bearing, polyline walking, polyline codec
    data/routes.json Seed routes (real roads)
  tests/test_backend.py
ios/
  RideTracker.xcodeproj
  Config/Info.plist                API URL, local-network ATS exception
  RideTracker/
    App/                           @main, AppEnvironment (composition root)
    DesignSystem/Theme.swift       Colours, spacing, card + control styles
    Features/TripTracking/
      TripTrackingScreen.swift     Map + controls + banner + sheet
      TripMapView.swift            Map content, CameraFraming
      TripSheetView.swift          Sheet content per trip phase
      Components/                  Markers, cards, banner
  Packages/RideTrackingKit/
    Sources/RideTrackingCore/
      Domain/        Models
      Geometry/      RouteGeometry, PolylineCodec
      Networking/    GraphQL types, HTTP client, WS protocol + client
      Services/      TripServicing + GraphQL implementation, operations
      Features/      TripTrackingViewModel, ProgressInterpolator, TripPresenter
    Tests/RideTrackingCoreTests/
```

---

## GraphQL API

```graphql
type Query        { trip(id: ID!): Trip }
type Mutation     { startDemoTrip: Trip!   cancelTrip(id: ID!): Trip }
type Subscription { tripUpdates(tripId: ID!): TripUpdate! }

type TripUpdate {
  tripId: ID!  sequence: Int!  status: TripStatus!  leg: RouteLeg!
  driverLocation: DriverLocation!        # latitude, longitude, heading
  routeProgressMeters: Float!  remainingDistanceMeters: Float!
  etaSeconds: Int!  occurredAt: DateTime!  message: String
}
```

`Trip` also includes the PIN, pickup and drop-off places, driver, vehicle,
payment method, both encoded routes and `latestUpdate`. Example query in
GraphiQL:

```graphql
mutation { startDemoTrip { id pin driver { name } vehicle { plate } } }
```

---

## Toward production

These are deliberately left out of the demo:

- **Real location data.** Driver apps would publish GPS fixes to an ingestion
  service that does map-matching and ETA prediction, replacing
  `TripSimulator`.
- **More than one server.** `EventBus` would be backed by Redis pub/sub, NATS or
  Kafka, so any API node can serve any subscriber. Postgres/PostGIS would
  replace SQLite.
- **Security.** Authentication would be passed in `connection_init` and checked
  per trip, so only the rider and the driver can subscribe to a trip.
  Production traffic would use HTTPS and WSS only.
- **App lifecycle.** The app would close the socket when it goes to the
  background, use Live Activities or push notifications for "arriving", and
  resubscribe when it comes back to the foreground.
- **Production SQLite access.** The demo calls SQLite synchronously behind a
  lock. A production version would use an async driver.
