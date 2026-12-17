"""Publish/subscribe bus that decouples the trip simulator (producer) from
GraphQL subscriptions (consumers).

`InMemoryEventBus` is enough for a single process. In production, the same
interface would be backed by Redis pub/sub, NATS or Kafka so any API node can
serve any subscriber.
"""
from __future__ import annotations

import asyncio
from abc import ABC, abstractmethod
from collections import defaultdict
from contextlib import asynccontextmanager
from typing import AsyncIterator, DefaultDict, Generic, Set, TypeVar

T = TypeVar("T")


class EventBus(ABC, Generic[T]):
    @abstractmethod
    async def publish(self, topic: str, event: T) -> None: ...

    @abstractmethod
    def subscribe(self, topic: str) -> "AsyncIterator[asyncio.Queue[T]]": ...


class InMemoryEventBus(EventBus[T]):
    def __init__(self, max_queue: int = 256):
        self._subscribers: DefaultDict[str, Set["asyncio.Queue[T]"]] = defaultdict(set)
        self._max_queue = max_queue

    async def publish(self, topic: str, event: T) -> None:
        for queue in list(self._subscribers.get(topic, ())):
            if queue.full():
                # Slow consumer: drop its oldest event. Location streams are
                # "latest wins", so dropping stale points is the right trade-off.
                queue.get_nowait()
            queue.put_nowait(event)

    @asynccontextmanager
    async def subscribe(self, topic: str):
        queue: "asyncio.Queue[T]" = asyncio.Queue(maxsize=self._max_queue)
        self._subscribers[topic].add(queue)
        try:
            yield queue
        finally:
            self._subscribers[topic].discard(queue)
            if not self._subscribers[topic]:
                del self._subscribers[topic]

    def subscriber_count(self, topic: str) -> int:
        return len(self._subscribers.get(topic, ()))
