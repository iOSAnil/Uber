import asyncio

import pytest
from fastapi.testclient import TestClient

from app.domain import TripStatus
from app.events import InMemoryEventBus
from app.geo import Polyline, decode_polyline, encode_polyline, haversine_m
from app.main import create_app
from app.repository import TripRepository
from app.service import TripService
from app.simulation import SimulationConfig

FAST = SimulationConfig(tick_interval_s=0.001, pickup_time_scale=2000, dropoff_time_scale=5000,
                        wait_at_pickup_s=0.001, initial_delay_s=0.0)


# -- geo ----------------------------------------------------------------------

def test_polyline_round_trip_preserves_points_to_5_decimals():
    pts = [(12.84906, 77.65551), (12.84908, 77.65532), (12.9260, 77.6790)]
    assert decode_polyline(encode_polyline(pts)) == pts


def test_known_google_polyline_vector():
    # Example from Google's polyline algorithm documentation.
    pts = [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)]
    assert encode_polyline(pts) == "_p~iF~ps|U_ulLnnqC_mqNvxq`@"


def test_point_at_clamps_and_interpolates():
    line = Polyline([(0.0, 0.0), (0.0, 0.01)])
    assert line.point_at(-5).longitude == 0.0
    assert line.point_at(1e9).longitude == pytest.approx(0.01)
    mid = line.point_at(line.length_m / 2)
    assert mid.longitude == pytest.approx(0.005)
    assert mid.heading == pytest.approx(90.0, abs=0.01)  # due east


def test_haversine_one_degree_latitude():
    assert haversine_m((0, 0), (1, 0)) == pytest.approx(111_195, rel=1e-3)


# -- service ------------------------------------------------------------------

@pytest.mark.asyncio
async def test_trip_runs_through_full_lifecycle_in_order():
    svc = TripService(TripRepository(), InMemoryEventBus(), FAST)
    trip = await svc.start_demo_trip()

    seen = []
    async for update in svc.updates(trip.id):
        seen.append(update)

    statuses = [u.status for u in seen]
    # Status only ever moves forward.
    order = list(TripStatus)
    assert [order.index(s) for s in statuses] == sorted(order.index(s) for s in statuses)
    assert {TripStatus.DRIVER_EN_ROUTE, TripStatus.DRIVER_ARRIVING, TripStatus.DRIVER_ARRIVED,
            TripStatus.ON_TRIP, TripStatus.COMPLETED} <= set(statuses)
    sequences = [u.sequence for u in seen]
    assert sequences == sorted(set(sequences))
    assert svc.get_trip(trip.id).status is TripStatus.COMPLETED


@pytest.mark.asyncio
async def test_late_subscriber_gets_snapshot_first():
    svc = TripService(TripRepository(), InMemoryEventBus(), FAST)
    trip = await svc.start_demo_trip()
    await asyncio.sleep(0.05)  # simulation has moved on
    stream = svc.updates(trip.id)
    first = await stream.__anext__()
    assert first.sequence >= 1
    await stream.aclose()


@pytest.mark.asyncio
async def test_cancel_emits_terminal_event():
    slow = SimulationConfig(tick_interval_s=10, initial_delay_s=10)
    svc = TripService(TripRepository(), InMemoryEventBus(), slow)
    trip = await svc.start_demo_trip()
    await svc.cancel_trip(trip.id)
    assert svc.latest_update(trip.id).status is TripStatus.CANCELLED
    updates = [u async for u in svc.updates(trip.id)]
    assert [u.status for u in updates] == [TripStatus.CANCELLED]


@pytest.mark.asyncio
@pytest.mark.parametrize("stop_in", [TripStatus.DRIVER_EN_ROUTE, TripStatus.ON_TRIP])
async def test_trip_resumes_after_restart_without_going_backwards(stop_in):
    repo = TripRepository()  # shared, like a database file that survives a restart
    slow = SimulationConfig(tick_interval_s=0.001, pickup_time_scale=2000, dropoff_time_scale=2000,
                            wait_at_pickup_s=0.001, initial_delay_s=0.0)
    first = TripService(repo, InMemoryEventBus(), slow)
    trip = await first.start_demo_trip()
    async for update in first.updates(trip.id):
        if update.status is stop_in and update.route_progress_m > 0:
            break
    await first.shutdown()  # the process dies mid-leg
    before = repo.latest_event(trip.id)
    assert before.status is stop_in

    second = TripService(repo, InMemoryEventBus(), FAST)
    assert await second.resume_active_trips() == [trip.id]
    updates = [u async for u in second.updates(trip.id)]

    assert updates[0].sequence == before.sequence  # snapshot of where we left off
    resumed = updates[1:]
    assert resumed[0].sequence == before.sequence + 1
    assert resumed[-1].status is TripStatus.COMPLETED
    same_leg = [u for u in resumed if u.leg is before.leg and u.status is before.status]
    assert all(u.route_progress_m >= before.route_progress_m for u in same_leg)
    assert await second.resume_active_trips() == []  # finished trips are not resumed


# -- GraphQL over HTTP + WebSocket -------------------------------------------

def test_graphql_mutation_and_subscription_end_to_end():
    app = create_app(db_path=":memory:", sim_config=FAST)
    with TestClient(app) as client:
        res = client.post("/graphql", json={"query": "mutation { startDemoTrip { id pin status pickupRoute driver { name } } }"})
        body = res.json()
        assert "errors" not in body, body
        trip = body["data"]["startDemoTrip"]
        assert trip["status"] == "DRIVER_EN_ROUTE" and len(trip["pin"]) == 4
        assert len(decode_polyline(trip["pickupRoute"])) > 10

        with client.websocket_connect("/graphql", subprotocols=["graphql-transport-ws"]) as ws:
            ws.send_json({"type": "connection_init"})
            assert ws.receive_json()["type"] == "connection_ack"
            ws.send_json({"id": "1", "type": "subscribe", "payload": {
                "query": "subscription($id: ID!) { tripUpdates(tripId: $id) { sequence status etaSeconds driverLocation { latitude longitude heading } } }",
                "variables": {"id": trip["id"]},
            }})
            statuses = []
            while True:
                msg = ws.receive_json()
                if msg["type"] == "complete":
                    break
                assert msg["type"] == "next", msg
                statuses.append(msg["payload"]["data"]["tripUpdates"]["status"])
            assert statuses[-1] == "COMPLETED"
