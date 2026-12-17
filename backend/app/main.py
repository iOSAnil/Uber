"""HTTP/WebSocket entry point.

    POST /graphql            queries and mutations
    WS   /graphql            subscriptions (graphql-transport-ws protocol)
    GET  /health             liveness
"""
from __future__ import annotations

import logging
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI
from strawberry.fastapi import GraphQLRouter
from strawberry.subscriptions import GRAPHQL_TRANSPORT_WS_PROTOCOL

from .domain import TripUpdate
from .events import InMemoryEventBus
from .repository import TripRepository
from .schema import schema
from .service import TripService
from .simulation import SimulationConfig

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")


def create_app(db_path: str = os.getenv("RIDE_DB", "ride.db"),
               sim_config: SimulationConfig = SimulationConfig()) -> FastAPI:
    service = TripService(TripRepository(db_path), InMemoryEventBus[TripUpdate](), sim_config)

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        await service.resume_active_trips()
        yield
        await service.shutdown()

    async def context_getter():
        return {"trip_service": service}

    app = FastAPI(title="Ride Tracking API", lifespan=lifespan)
    app.include_router(
        GraphQLRouter(schema, context_getter=context_getter,
                      subscription_protocols=[GRAPHQL_TRANSPORT_WS_PROTOCOL]),
        prefix="/graphql",
    )

    @app.get("/health")
    def health():
        return {"ok": True}

    app.state.trip_service = service
    return app


app = create_app()
