"""Application service: the single entry point the GraphQL layer talks to.

It owns the write path (persist, then publish) and the read path for live
streams (snapshot first, then deltas), so the transport layer stays thin.
"""
from __future__ import annotations

import asyncio
import json
import logging
import random
import time
import uuid
from pathlib import Path
from typing import AsyncGenerator, Dict, List, Optional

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
from .events import EventBus
from .geo import Polyline, encode_polyline
from .repository import TripRepository
from .simulation import SimulationConfig, TripSimulator

log = logging.getLogger(__name__)

ROUTES_FILE = Path(__file__).parent / "data" / "routes.json"

DEMO_DRIVER = Driver(id="drv_001", name="Ravi Kumar", rating=4.87, total_trips=1670,
                     phone_masked="+91 ••••• ••274")
DEMO_VEHICLE = Vehicle(plate="KA01AQ0274", make_model="Bajaj RE", color="Green", category="AUTO")


def _topic(trip_id: str) -> str:
    return f"trip:{trip_id}"


class TripService:
    def __init__(self, repo: TripRepository, bus: EventBus[TripUpdate],
                 sim_config: SimulationConfig = SimulationConfig()):
        self._repo = repo
        self._bus = bus
        self._sim_config = sim_config
        self._tasks: Dict[str, "asyncio.Task[None]"] = {}
        self._repo.upsert_driver(DEMO_DRIVER, DEMO_VEHICLE)

    # -- commands -----------------------------------------------------------
    async def start_demo_trip(self) -> Trip:
        routes = json.loads(ROUTES_FILE.read_text())
        pickup_pts = [tuple(p) for p in routes["pickup"]]
        dropoff_pts = [tuple(p) for p in routes["trip"]]
        trip = Trip(
            id=f"trip_{uuid.uuid4().hex[:12]}",
            pin=f"{random.randint(0, 9999):04d}",
            status=TripStatus.DRIVER_EN_ROUTE,
            payment_method="Cash",
            pickup=Place("Infosys Avenue", "Electronic City Phase 1, Bengaluru", pickup_pts[-1]),
            dropoff=Place("Tech Park – Block B10", "Bellandur, Bengaluru", dropoff_pts[-1]),
            driver=DEMO_DRIVER,
            vehicle=DEMO_VEHICLE,
            pickup_route=encode_polyline(pickup_pts),
            dropoff_route=encode_polyline(dropoff_pts),
            created_at=time.time(),
        )
        self._repo.insert_trip(trip)
        # Seed an initial event so a subscriber always receives a snapshot.
        start = Polyline(pickup_pts)
        first = start.point_at(0)
        await self._record(TripUpdate(
            trip_id=trip.id, sequence=1, status=trip.status, leg=RouteLeg.TO_PICKUP,
            driver_location=DriverLocation(first.latitude, first.longitude, first.heading),
            route_progress_m=0.0, remaining_distance_m=round(start.length_m, 1),
            eta_seconds=int(start.length_m / self._sim_config.pickup_speed_mps),
            occurred_at=time.time(),
        ))
        simulator = TripSimulator(trip, self._record, self._sim_config, start_sequence=1)
        self._tasks[trip.id] = asyncio.create_task(self._run(trip.id, simulator))
        log.info("Started demo trip %s", trip.id)
        return trip

    async def resume_active_trips(self) -> List[str]:
        """Restarts the simulation of every unfinished trip after a server restart.

        Without this, a trip saved in the database would stay frozen forever and
        reconnecting clients would watch a car that never moves.
        """
        resumed = []
        for trip_id in self._repo.active_trip_ids():
            trip = self._repo.get_trip(trip_id)
            last = self._repo.latest_event(trip_id)
            if trip is None or last is None or trip_id in self._tasks:
                continue
            simulator = TripSimulator(trip, self._record, self._sim_config,
                                      start_sequence=last.sequence, resume_from=last)
            self._tasks[trip_id] = asyncio.create_task(self._run(trip_id, simulator))
            resumed.append(trip_id)
        if resumed:
            log.info("Resumed %d active trip(s): %s", len(resumed), ", ".join(resumed))
        return resumed

    async def cancel_trip(self, trip_id: str) -> Optional[Trip]:
        trip = self._repo.get_trip(trip_id)
        if trip is None or trip.status.is_terminal:
            return trip
        task = self._tasks.pop(trip_id, None)
        if task:
            task.cancel()
        last = self._repo.latest_event(trip_id)
        if last:
            await self._record(TripUpdate(
                trip_id=trip_id, sequence=last.sequence + 1, status=TripStatus.CANCELLED,
                leg=last.leg, driver_location=last.driver_location,
                route_progress_m=last.route_progress_m, remaining_distance_m=last.remaining_distance_m,
                eta_seconds=0, occurred_at=time.time(), message="Trip cancelled.",
            ))
        return self._repo.get_trip(trip_id)

    # -- queries ------------------------------------------------------------
    def get_trip(self, trip_id: str) -> Optional[Trip]:
        return self._repo.get_trip(trip_id)

    def latest_update(self, trip_id: str) -> Optional[TripUpdate]:
        return self._repo.latest_event(trip_id)

    async def updates(self, trip_id: str) -> AsyncGenerator[TripUpdate, None]:
        """Snapshot-then-stream. We subscribe *before* reading the snapshot so
        no event can fall in the gap; the client dedupes using `sequence`."""
        async with self._bus.subscribe(_topic(trip_id)) as queue:
            snapshot = self._repo.latest_event(trip_id)
            last_sent = 0
            if snapshot:
                last_sent = snapshot.sequence
                yield snapshot
                if snapshot.status.is_terminal:
                    return
            while True:
                update = await queue.get()
                if update.sequence <= last_sent:
                    continue
                last_sent = update.sequence
                yield update
                if update.status.is_terminal:
                    return

    # -- internals ----------------------------------------------------------
    async def _record(self, update: TripUpdate) -> None:
        self._repo.append_event(update)
        self._repo.update_status(update.trip_id, update.status)
        await self._bus.publish(_topic(update.trip_id), update)

    async def _run(self, trip_id: str, simulator: TripSimulator) -> None:
        try:
            await simulator.run()
        except asyncio.CancelledError:
            log.info("Simulation for %s cancelled", trip_id)
        except Exception:  # pragma: no cover - defensive logging
            log.exception("Simulation for %s crashed", trip_id)
        finally:
            self._tasks.pop(trip_id, None)

    async def shutdown(self) -> None:
        for task in list(self._tasks.values()):
            task.cancel()
        await asyncio.gather(*self._tasks.values(), return_exceptions=True)
