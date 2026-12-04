"""Explicit server-side model routing, with offline replay by default.

No network adapter exists here. External adapters must use the existing
GuardedDispatcher, provide a verified cost bound and return extracted
structured answer bytes (not a raw provider envelope). No fallback or retries.
"""
from __future__ import annotations

from dataclasses import dataclass
from hashlib import sha256
from types import MappingProxyType
from typing import Mapping

from server.ai_codecs import PreparedRequest, RequestCodec
from server.ai_contract import (
    AIContractError, CorrectionRequest, CorrectionResult, decode_result,
)
from server.guarded_dispatch import GuardedDispatcher


class RouteUnavailable(RuntimeError):
    pass


@dataclass(frozen=True)
class ModelRoute:
    key: str
    provider: str
    model: str
    codec: RequestCodec
    supports_images: bool

    def __post_init__(self):
        if any(type(v) is not str or not v.strip() or len(v) > 128
               for v in (self.key, self.provider, self.model)):
            raise ValueError("Invalid route")
        if type(self.supports_images) is not bool:
            raise ValueError("Invalid capabilities")


class ModelRegistry:
    def __init__(self, routes: tuple[ModelRoute, ...]):
        registry = {route.key: route for route in routes}
        if len(registry) != len(routes):
            raise ValueError("Duplicate model route")
        self._routes = MappingProxyType(registry)

    def get(self, key: str) -> ModelRoute:
        try:
            return self._routes[key]
        except KeyError as error:
            raise RouteUnavailable("Model route is not registered") from error


def fixture_key(request: PreparedRequest) -> str:
    # Include endpoint as well as payload so fixtures cannot cross providers.
    return sha256(request.endpoint.encode("utf-8") + b"\0" + request.body).hexdigest()


class ReplayTransport:
    def __init__(self, fixtures: Mapping[str, bytes]):
        self._fixtures = MappingProxyType(dict(fixtures))

    def replay(self, request: PreparedRequest) -> bytes:
        try:
            return self._fixtures[fixture_key(request)]
        except KeyError as error:
            raise RouteUnavailable("No matching offline fixture") from error


@dataclass(frozen=True)
class EngineResult:
    correction: CorrectionResult
    provider: str
    model: str
    mode: str


class UniversalAIEngine:
    """Immutable route selection per operation; no automatic provider migration."""
    def __init__(
        self, registry: ModelRegistry, replay: ReplayTransport,
        *, dispatchers: Mapping[str, GuardedDispatcher] | None = None,
        external_enabled: bool = False,
    ):
        if type(external_enabled) is not bool:
            raise ValueError("Invalid external policy")
        if dispatchers and not external_enabled:
            raise ValueError("External routes disabled")
        self._registry = registry
        self._replay = replay
        self._dispatchers = MappingProxyType(dict(dispatchers or {}))
        self._external_enabled = external_enabled
        for key, dispatcher in self._dispatchers.items():
            registry.get(key)
            if not isinstance(dispatcher, GuardedDispatcher):
                raise TypeError("External route requires GuardedDispatcher")

    def provider_for(self, route_key: str) -> str:
        return self._registry.get(route_key).provider

    def prepare(self, route_key: str, request: CorrectionRequest) -> PreparedRequest:
        route = self._registry.get(route_key)
        if request.image is not None and not route.supports_images:
            raise RouteUnavailable("Selected model cannot process images")
        prepared = route.codec.prepare(route.model, request)
        if prepared.model != route.model:
            raise AIContractError("Codec changed selected model")
        return prepared

    def correct(
        self, route_key: str, request: CorrectionRequest, *,
        attempt_id: str, live: bool = False,
    ) -> EngineResult:
        route = self._registry.get(route_key)
        if type(live) is not bool:
            raise ValueError("Invalid live flag")
        if live and (not self._external_enabled or route_key not in self._dispatchers):
            raise RouteUnavailable("External route is disabled")
        if not request.is_complete:
            return EngineResult(
                CorrectionResult(request.question_id, "insufficientInformation", (), "",
                                 "Question incomplete; source verification required."),
                route.provider, route.model, "local",
            )
        prepared = self.prepare(route_key, request)
        if live:
            raw = self._dispatchers[route_key].dispatch(attempt_id, prepared.body)
        else:
            raw = self._replay.replay(prepared)
        return EngineResult(decode_result(raw, request), route.provider, route.model,
                            "external" if live else "replay")
