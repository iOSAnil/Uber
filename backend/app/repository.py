"""SQLite persistence for trips and the driver location history.

The repository is the only module that knows SQL. Swapping SQLite for
Postgres/PostGIS means rewriting this file and nothing else.
"""
from __future__ import annotations

import sqlite3
import threading
from typing import List, Optional

from .domain import (
    Driver,
    DriverLocation,
    Place,
    RouteLeg,
    Trip,
    TripStatus,
    TripUpdate,
    Vehicle,
)

SCHEMA = """
CREATE TABLE IF NOT EXISTS drivers (
    id            TEXT PRIMARY KEY,
    name          TEXT NOT NULL,
    rating        REAL NOT NULL,
    total_trips   INTEGER NOT NULL,
    phone_masked  TEXT NOT NULL,
    vehicle_plate TEXT NOT NULL,
    vehicle_model TEXT NOT NULL,
    vehicle_color TEXT NOT NULL,
    vehicle_category TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS trips (
    id             TEXT PRIMARY KEY,
    driver_id      TEXT NOT NULL REFERENCES drivers(id),
    pin            TEXT NOT NULL,
    status         TEXT NOT NULL,
    payment_method TEXT NOT NULL,
    pickup_name    TEXT NOT NULL,
    pickup_address TEXT NOT NULL,
    pickup_lat     REAL NOT NULL,
    pickup_lng     REAL NOT NULL,
    dropoff_name    TEXT NOT NULL,
    dropoff_address TEXT NOT NULL,
    dropoff_lat     REAL NOT NULL,
    dropoff_lng     REAL NOT NULL,
    pickup_route   TEXT NOT NULL,
    dropoff_route  TEXT NOT NULL,
    created_at     REAL NOT NULL
);

-- Append-only event log: the latest row per trip is the current state,
-- and the full history supports replay, analytics and dispute resolution.
CREATE TABLE IF NOT EXISTS trip_events (
    trip_id     TEXT NOT NULL REFERENCES trips(id),
    sequence    INTEGER NOT NULL,
    status      TEXT NOT NULL,
    leg         TEXT NOT NULL,
    lat         REAL NOT NULL,
    lng         REAL NOT NULL,
    heading     REAL NOT NULL,
    progress_m  REAL NOT NULL,
    remaining_m REAL NOT NULL,
    eta_seconds INTEGER NOT NULL,
    message     TEXT,
    occurred_at REAL NOT NULL,
    PRIMARY KEY (trip_id, sequence)
);
"""


class TripRepository:
    def __init__(self, path: str = ":memory:"):
        self._conn = sqlite3.connect(path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._lock = threading.Lock()
        with self._lock:
            self._conn.executescript(SCHEMA)

    # -- drivers ------------------------------------------------------------
    def upsert_driver(self, driver: Driver, vehicle: Vehicle) -> None:
        with self._lock, self._conn:
            self._conn.execute(
                "INSERT OR REPLACE INTO drivers VALUES (?,?,?,?,?,?,?,?,?)",
                (driver.id, driver.name, driver.rating, driver.total_trips, driver.phone_masked,
                 vehicle.plate, vehicle.make_model, vehicle.color, vehicle.category),
            )

    # -- trips --------------------------------------------------------------
    def insert_trip(self, trip: Trip) -> None:
        with self._lock, self._conn:
            self._conn.execute(
                "INSERT INTO trips VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (trip.id, trip.driver.id, trip.pin, trip.status.value, trip.payment_method,
                 trip.pickup.name, trip.pickup.address, *trip.pickup.location,
                 trip.dropoff.name, trip.dropoff.address, *trip.dropoff.location,
                 trip.pickup_route, trip.dropoff_route, trip.created_at),
            )

    def update_status(self, trip_id: str, status: TripStatus) -> None:
        with self._lock, self._conn:
            self._conn.execute("UPDATE trips SET status=? WHERE id=?", (status.value, trip_id))

    def get_trip(self, trip_id: str) -> Optional[Trip]:
        with self._lock:
            row = self._conn.execute(
                "SELECT t.*, d.name AS d_name, d.rating, d.total_trips, d.phone_masked, "
                "d.vehicle_plate, d.vehicle_model, d.vehicle_color, d.vehicle_category "
                "FROM trips t JOIN drivers d ON d.id = t.driver_id WHERE t.id=?",
                (trip_id,),
            ).fetchone()
        if row is None:
            return None
        return Trip(
            id=row["id"],
            pin=row["pin"],
            status=TripStatus(row["status"]),
            payment_method=row["payment_method"],
            pickup=Place(row["pickup_name"], row["pickup_address"], (row["pickup_lat"], row["pickup_lng"])),
            dropoff=Place(row["dropoff_name"], row["dropoff_address"], (row["dropoff_lat"], row["dropoff_lng"])),
            driver=Driver(row["driver_id"], row["d_name"], row["rating"], row["total_trips"], row["phone_masked"]),
            vehicle=Vehicle(row["vehicle_plate"], row["vehicle_model"], row["vehicle_color"], row["vehicle_category"]),
            pickup_route=row["pickup_route"],
            dropoff_route=row["dropoff_route"],
            created_at=row["created_at"],
        )

    def active_trip_ids(self) -> List[str]:
        """Trips that were still running when the process last stopped."""
        with self._lock:
            rows = self._conn.execute(
                "SELECT id FROM trips WHERE status NOT IN (?, ?) ORDER BY created_at",
                (TripStatus.COMPLETED.value, TripStatus.CANCELLED.value),
            ).fetchall()
        return [row["id"] for row in rows]

    # -- events -------------------------------------------------------------
    def append_event(self, u: TripUpdate) -> None:
        loc = u.driver_location
        with self._lock, self._conn:
            self._conn.execute(
                "INSERT INTO trip_events VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                (u.trip_id, u.sequence, u.status.value, u.leg.value, loc.latitude, loc.longitude,
                 loc.heading, u.route_progress_m, u.remaining_distance_m, u.eta_seconds,
                 u.message, u.occurred_at),
            )

    def latest_event(self, trip_id: str) -> Optional[TripUpdate]:
        with self._lock:
            row = self._conn.execute(
                "SELECT * FROM trip_events WHERE trip_id=? ORDER BY sequence DESC LIMIT 1",
                (trip_id,),
            ).fetchone()
        if row is None:
            return None
        return TripUpdate(
            trip_id=row["trip_id"],
            sequence=row["sequence"],
            status=TripStatus(row["status"]),
            leg=RouteLeg(row["leg"]),
            driver_location=DriverLocation(row["lat"], row["lng"], row["heading"]),
            route_progress_m=row["progress_m"],
            remaining_distance_m=row["remaining_m"],
            eta_seconds=row["eta_seconds"],
            occurred_at=row["occurred_at"],
            message=row["message"],
        )

    def event_count(self, trip_id: str) -> int:
        with self._lock:
            return self._conn.execute(
                "SELECT COUNT(*) FROM trip_events WHERE trip_id=?", (trip_id,)
            ).fetchone()[0]
