"""Domain model. Plain dataclasses, independent of GraphQL and of storage."""
from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum
from typing import Optional

from .geo import LatLng


class TripStatus(str, Enum):
    DRIVER_EN_ROUTE = "DRIVER_EN_ROUTE"
    DRIVER_ARRIVING = "DRIVER_ARRIVING"
    DRIVER_ARRIVED = "DRIVER_ARRIVED"
    ON_TRIP = "ON_TRIP"
    COMPLETED = "COMPLETED"
    CANCELLED = "CANCELLED"

    @property
    def is_terminal(self) -> bool:
        return self in (TripStatus.COMPLETED, TripStatus.CANCELLED)


class RouteLeg(str, Enum):
    TO_PICKUP = "TO_PICKUP"
    TO_DROPOFF = "TO_DROPOFF"


@dataclass(frozen=True)
class Place:
    name: str
    address: str
    location: LatLng


@dataclass(frozen=True)
class Driver:
    id: str
    name: str
    rating: float
    total_trips: int
    phone_masked: str


@dataclass(frozen=True)
class Vehicle:
    plate: str
    make_model: str
    color: str
    category: str  # e.g. "AUTO", "SEDAN"


@dataclass
class Trip:
    id: str
    pin: str
    status: TripStatus
    payment_method: str
    pickup: Place
    dropoff: Place
    driver: Driver
    vehicle: Vehicle
    pickup_route: str  # encoded polyline
    dropoff_route: str  # encoded polyline
    created_at: float


@dataclass(frozen=True)
class DriverLocation:
    latitude: float
    longitude: float
    heading: float


@dataclass(frozen=True)
class TripUpdate:
    """One event on a trip's live stream.

    `sequence` increases monotonically per trip so clients can discard
    stale or duplicated events (e.g. after a reconnect replays a snapshot).
    """

    trip_id: str
    sequence: int
    status: TripStatus
    leg: RouteLeg
    driver_location: DriverLocation
    route_progress_m: float  # distance already covered on the current leg
    remaining_distance_m: float
    eta_seconds: int
    occurred_at: float
    message: Optional[str] = field(default=None)
