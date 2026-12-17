"""Stands in for the driver app: walks a vehicle along the trip's routes and
emits a `TripUpdate` on every GPS tick, moving the trip through its states.

In production these updates would come from driver devices through an
ingestion service. Nothing downstream (service, bus, GraphQL, iOS) can
tell the difference.
"""
from __future__ import annotations

import asyncio
import time
from dataclasses import dataclass
from typing import Awaitable, Callable, Optional

from .domain import DriverLocation, RouteLeg, Trip, TripStatus, TripUpdate
from .geo import Polyline, decode_polyline

UpdateSink = Callable[[TripUpdate], Awaitable[None]]
Sleep = Callable[[float], Awaitable[None]]


@dataclass(frozen=True)
class SimulationConfig:
    tick_interval_s: float = 0.5        # real seconds between GPS pings
    pickup_speed_mps: float = 6.5       # simulated vehicle speed on the pickup leg
    dropoff_speed_mps: float = 9.0      # simulated vehicle speed on the trip leg
    pickup_time_scale: float = 8.0      # how much faster than real time the demo runs
    dropoff_time_scale: float = 30.0
    arriving_threshold_m: float = 200.0
    wait_at_pickup_s: float = 6.0       # real seconds the driver waits for the PIN
    initial_delay_s: float = 1.0


class TripSimulator:
    def __init__(self, trip: Trip, sink: UpdateSink, config: SimulationConfig = SimulationConfig(),
                 sleep: Sleep = asyncio.sleep, clock: Callable[[], float] = time.time,
                 start_sequence: int = 0, resume_from: Optional[TripUpdate] = None):
        self._trip = trip
        self._sink = sink
        self._cfg = config
        self._sleep = sleep
        self._clock = clock
        self._sequence = start_sequence
        self._resume_from = resume_from
        self._pickup = Polyline(decode_polyline(trip.pickup_route))
        self._dropoff = Polyline(decode_polyline(trip.dropoff_route))

    async def run(self) -> None:
        """Plays the trip from the start, or from `resume_from` after a restart.

        Resuming picks up at the last saved event: the same leg, the same
        distance along the route and the next sequence number, so clients
        see one continuous trip.
        """
        last = self._resume_from
        await self._sleep(self._cfg.initial_delay_s)

        if last is None or last.status in (TripStatus.DRIVER_EN_ROUTE, TripStatus.DRIVER_ARRIVING):
            start_m = last.route_progress_m if last else 0.0
            already_announced = last is not None and last.status is TripStatus.DRIVER_ARRIVING
            await self._drive(self._pickup, RouteLeg.TO_PICKUP, self._cfg.pickup_speed_mps,
                              self._cfg.pickup_time_scale, start_m, already_announced)
            arrived = self._pickup.point_at(self._pickup.length_m)
            await self._emit(TripStatus.DRIVER_ARRIVED, RouteLeg.TO_PICKUP, arrived,
                             self._pickup.length_m, 0.0, 0,
                             f"{self._trip.driver.name} has arrived. Share PIN {self._trip.pin} to start.")

        if last is None or last.status is not TripStatus.ON_TRIP:
            await self._sleep(self._cfg.wait_at_pickup_s)
            start = self._dropoff.point_at(0)
            await self._emit(TripStatus.ON_TRIP, RouteLeg.TO_DROPOFF, start, 0.0, self._dropoff.length_m,
                             self._eta(self._dropoff.length_m, self._cfg.dropoff_speed_mps),
                             "Trip verified. Have a great trip!")
            dropoff_start_m = 0.0
        else:
            dropoff_start_m = last.route_progress_m

        await self._drive(self._dropoff, RouteLeg.TO_DROPOFF, self._cfg.dropoff_speed_mps,
                          self._cfg.dropoff_time_scale, dropoff_start_m)

        end = self._dropoff.point_at(self._dropoff.length_m)
        await self._emit(TripStatus.COMPLETED, RouteLeg.TO_DROPOFF, end,
                         self._dropoff.length_m, 0.0, 0, "You have arrived at your destination.")

    async def _drive(self, route: Polyline, leg: RouteLeg, speed_mps: float, time_scale: float,
                     start_m: float = 0.0, announced_arriving: bool = False) -> None:
        step_m = speed_mps * self._cfg.tick_interval_s * time_scale
        progress = start_m
        while progress < route.length_m:
            remaining = route.length_m - progress
            status = self._status_for(leg, remaining)
            message = None
            if status is TripStatus.DRIVER_ARRIVING and not announced_arriving:
                announced_arriving = True
                message = f"{self._trip.driver.name} is arriving soon in a {self._trip.vehicle.make_model} ({self._trip.vehicle.plate})."
            await self._emit(status, leg, route.point_at(progress), progress, remaining,
                             self._eta(remaining, speed_mps), message)
            await self._sleep(self._cfg.tick_interval_s)
            progress += step_m

    def _status_for(self, leg: RouteLeg, remaining_m: float) -> TripStatus:
        if leg is RouteLeg.TO_DROPOFF:
            return TripStatus.ON_TRIP
        if remaining_m <= self._cfg.arriving_threshold_m:
            return TripStatus.DRIVER_ARRIVING
        return TripStatus.DRIVER_EN_ROUTE

    @staticmethod
    def _eta(remaining_m: float, speed_mps: float) -> int:
        return int(round(remaining_m / speed_mps))

    async def _emit(self, status: TripStatus, leg: RouteLeg, point, progress: float, remaining: float,
                    eta: int, message: Optional[str]) -> None:
        self._sequence += 1
        await self._sink(TripUpdate(
            trip_id=self._trip.id,
            sequence=self._sequence,
            status=status,
            leg=leg,
            driver_location=DriverLocation(point.latitude, point.longitude, point.heading),
            route_progress_m=round(progress, 1),
            remaining_distance_m=round(remaining, 1),
            eta_seconds=eta,
            occurred_at=self._clock(),
            message=message,
        ))
