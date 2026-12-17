"""GraphQL API. A thin mapping layer from domain objects to GraphQL types;
no business logic lives here."""
from __future__ import annotations

from datetime import datetime, timezone
from enum import Enum
from typing import AsyncGenerator, List, Optional

import strawberry
from strawberry.types import Info

from . import domain
from .service import TripService

TripStatus = strawberry.enum(domain.TripStatus, description="Lifecycle of a trip.")
RouteLeg = strawberry.enum(domain.RouteLeg, description="Which part of the journey the driver is on.")


@strawberry.type
class Coordinate:
    latitude: float
    longitude: float


@strawberry.type
class Place:
    name: str
    address: str
    coordinate: Coordinate


@strawberry.type
class Driver:
    id: strawberry.ID
    name: str
    rating: float
    total_trips: int
    phone_masked: str


@strawberry.type
class Vehicle:
    plate: str
    make_model: str
    color: str
    category: str


@strawberry.type
class DriverLocation:
    latitude: float
    longitude: float
    heading: float = strawberry.field(description="Degrees clockwise from true north.")


@strawberry.type
class TripUpdate:
    trip_id: strawberry.ID
    sequence: int = strawberry.field(description="Monotonic per trip; drop updates with a lower value.")
    status: TripStatus
    leg: RouteLeg
    driver_location: DriverLocation
    route_progress_meters: float = strawberry.field(description="Distance covered on the current leg's route.")
    remaining_distance_meters: float
    eta_seconds: int
    occurred_at: datetime
    message: Optional[str]


@strawberry.type
class Trip:
    id: strawberry.ID
    pin: str
    status: TripStatus
    payment_method: str
    pickup: Place
    dropoff: Place
    driver: Driver
    vehicle: Vehicle
    pickup_route: str = strawberry.field(description="Google encoded polyline (precision 5), driver → pickup.")
    dropoff_route: str = strawberry.field(description="Google encoded polyline (precision 5), pickup → drop-off.")
    latest_update: Optional[TripUpdate]


# -- mappers -----------------------------------------------------------------

def _place(p: domain.Place) -> Place:
    return Place(name=p.name, address=p.address,
                 coordinate=Coordinate(latitude=p.location[0], longitude=p.location[1]))


def to_update(u: domain.TripUpdate) -> TripUpdate:
    loc = u.driver_location
    return TripUpdate(
        trip_id=strawberry.ID(u.trip_id), sequence=u.sequence, status=u.status, leg=u.leg,
        driver_location=DriverLocation(latitude=loc.latitude, longitude=loc.longitude, heading=loc.heading),
        route_progress_meters=u.route_progress_m, remaining_distance_meters=u.remaining_distance_m,
        eta_seconds=u.eta_seconds,
        occurred_at=datetime.fromtimestamp(u.occurred_at, tz=timezone.utc),
        message=u.message,
    )


def to_trip(t: domain.Trip, latest: Optional[domain.TripUpdate]) -> Trip:
    return Trip(
        id=strawberry.ID(t.id), pin=t.pin, status=t.status, payment_method=t.payment_method,
        pickup=_place(t.pickup), dropoff=_place(t.dropoff),
        driver=Driver(id=strawberry.ID(t.driver.id), name=t.driver.name, rating=t.driver.rating,
                      total_trips=t.driver.total_trips, phone_masked=t.driver.phone_masked),
        vehicle=Vehicle(plate=t.vehicle.plate, make_model=t.vehicle.make_model,
                        color=t.vehicle.color, category=t.vehicle.category),
        pickup_route=t.pickup_route, dropoff_route=t.dropoff_route,
        latest_update=to_update(latest) if latest else None,
    )


def _service(info: Info) -> TripService:
    return info.context["trip_service"]


# -- operations --------------------------------------------------------------

@strawberry.type
class Query:
    @strawberry.field
    def trip(self, info: Info, id: strawberry.ID) -> Optional[Trip]:
        svc = _service(info)
        trip = svc.get_trip(id)
        return to_trip(trip, svc.latest_update(id)) if trip else None


@strawberry.type
class Mutation:
    @strawberry.mutation(description="Creates a trip with a matched driver and starts streaming its progress.")
    async def start_demo_trip(self, info: Info) -> Trip:
        svc = _service(info)
        trip = await svc.start_demo_trip()
        return to_trip(trip, svc.latest_update(trip.id))

    @strawberry.mutation
    async def cancel_trip(self, info: Info, id: strawberry.ID) -> Optional[Trip]:
        svc = _service(info)
        trip = await svc.cancel_trip(id)
        return to_trip(trip, svc.latest_update(id)) if trip else None


@strawberry.type
class Subscription:
    @strawberry.subscription(description="Current state first, then every change until the trip ends.")
    async def trip_updates(self, info: Info, trip_id: strawberry.ID) -> AsyncGenerator[TripUpdate, None]:
        async for update in _service(info).updates(trip_id):
            yield to_update(update)


schema = strawberry.Schema(query=Query, mutation=Mutation, subscription=Subscription)
