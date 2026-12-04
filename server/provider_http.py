"""Guarded HTTPS provider transport, disabled unless explicitly provisioned.

The caller supplies a trusted, provider/model-specific cost policy. No prices,
billing entitlement, free quota, model access or live authorization are inferred
from an API key. Use only behind GuardedDispatcher.
"""
from __future__ import annotations

import json
import re
from typing import Protocol
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import (
    HTTPRedirectHandler, ProxyHandler, Request, build_opener,
)

from server.ai_contract import MAX_RESPONSE_BYTES, MAX_OUTPUT_TOKENS
from server.budget_guard import BudgetDenied
from server.guarded_dispatch import ProviderReceipt

MAX_ENVELOPE_BYTES = 2 * 1024 * 1024
ENDPOINTS = {
    "openai": "https://api.openai.com/v1/responses",
    "gemini": "https://generativelanguage.googleapis.com/v1beta/interactions",
}
MODEL_ENDPOINTS = {
    "openai": "https://api.openai.com/v1/models/",
    "gemini": "https://generativelanguage.googleapis.com/v1beta/models/",
}


class ProviderTransportError(RuntimeError):
    pass


class CostPolicy(Protocol):
    def maximum_cost(self, provider: str, model: str, payload: bytes) -> int: ...
    def verified_cost(self, provider: str, model: str, envelope: dict) -> int: ...


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ProviderTransportError("Duplicate response field")
        result[key] = value
    return result


def _json(raw: bytes) -> dict:
    try:
        value = json.loads(raw, object_pairs_hook=_unique)
    except (ValueError, UnicodeError, RecursionError):
        raise ProviderTransportError("Invalid provider JSON") from None
    if type(value) is not dict:
        raise ProviderTransportError("Unexpected provider JSON")
    return value


def _route(provider: str, model: str) -> None:
    if provider not in ENDPOINTS or not isinstance(model, str) or not re.fullmatch(
        r"[A-Za-z0-9._-]{1,128}", model
    ):
        raise ValueError("Invalid trusted provider route")


def _headers(provider: str, key: str) -> dict:
    if not isinstance(key, str) or not 1 <= len(key) <= 4096 or any(
        not 33 <= ord(c) <= 126 for c in key
    ):
        raise ValueError("Invalid credential")
    auth = {"Authorization": "Bearer " + key} if provider == "openai" else {
        "x-goog-api-key": key
    }
    return {"Accept": "application/json", "Content-Type": "application/json", **auth}


def https_once(request: Request) -> bytes:
    """Fixed provider URLs only; default certificate validation, no redirect,
    environment proxy, cache, cookies, retry, or raw exception disclosure."""
    opener = build_opener(ProxyHandler({}), NoRedirect())
    try:
        with opener.open(request, timeout=30) as response:
            if response.status != 200 or response.headers.get_content_type() != "application/json":
                raise ProviderTransportError("Unexpected provider status")
            raw = response.read(MAX_ENVELOPE_BYTES + 1)
    except (HTTPError, URLError, TimeoutError, OSError):
        raise ProviderTransportError("Provider request failed; usage unknown") from None
    if not 0 < len(raw) <= MAX_ENVELOPE_BYTES:
        raise ProviderTransportError("Provider response exceeds limit")
    return raw


class MetadataVerifier:
    """Non-generating model metadata check. Not proof of free inference,
    billing status, exact model capability or entitlement."""
    def __init__(self, models: dict[str, str], *, enabled: bool = False,
                 transport=https_once):
        self._models = dict(models)
        for provider, model in self._models.items():
            _route(provider, model)
        self._enabled = enabled is True
        self._transport = transport

    def __call__(self, provider: str, key: str) -> bool:
        if not self._enabled or provider not in self._models:
            return False
        model = self._models[provider]
        request = Request(MODEL_ENDPOINTS[provider] + quote(model, safe=""),
                          headers=_headers(provider, key), method="GET")
        response = _json(self._transport(request))
        return (response.get("id") == model if provider == "openai"
                else response.get("name") == "models/" + model)


def _answer(provider: str, model: str, envelope: dict) -> bytes:
    if envelope.get("status") != "completed" or envelope.get("model") != model:
        raise ProviderTransportError("Incomplete or unexpected model response")
    if type(envelope.get("usage")) is not dict:
        raise ProviderTransportError("Missing usage metadata")
    if provider == "openai":
        outputs = envelope.get("output")
        if type(outputs) is not list:
            raise ProviderTransportError("Missing output")
        messages = [item for item in outputs if type(item) is dict and item.get("type") == "message"]
        if any(type(item) is not dict or item.get("type") not in ("message", "reasoning")
               for item in outputs):
            raise ProviderTransportError("Unexpected output item")
        if len(messages) != 1 or messages[0].get("role") != "assistant" or messages[0].get("status") != "completed":
            raise ProviderTransportError("Unexpected response message")
        blocks = messages[0].get("content")
        expected = "output_text"
    else:
        steps = envelope.get("steps")
        if type(steps) is not list or any(type(step) is not dict or step.get("type") not in (
            "model_output", "thought"
        ) for step in steps):
            raise ProviderTransportError("Unexpected interaction steps")
        outputs = [step for step in steps if step.get("type") == "model_output"]
        if len(outputs) != 1:
            raise ProviderTransportError("Unexpected interaction output")
        blocks = outputs[0].get("content")
        expected = "text"
    if type(blocks) is not list or not blocks or any(
        type(block) is not dict or block.get("type") != expected
        or type(block.get("text")) is not str for block in blocks
    ):
        raise ProviderTransportError("Refusal or invalid answer content")
    raw = "".join(block["text"] for block in blocks).encode("utf-8")
    if not 0 < len(raw) <= MAX_RESPONSE_BYTES:
        raise ProviderTransportError("Answer exceeds limits")
    return raw


class HTTPSProviderAdapter:
    """Adapter for existing provider-neutral GuardedDispatcher.

    No price policy is bundled; caller must provision one independently.
    Unknown outcomes retain the existing budget reservation.
    """
    def __init__(self, provider: str, model: str, key: str, policy: CostPolicy,
                 *, enabled: bool = False, transport=https_once):
        _route(provider, model)
        self._provider, self._model = provider, model
        self._headers = _headers(provider, key)
        self._policy = policy
        self._enabled = enabled is True
        self._transport = transport

    def _validate(self, payload: bytes) -> None:
        if not self._enabled:
            raise BudgetDenied("Provider adapter disabled")
        body = _json(payload)
        if body.get("model") != self._model or body.get("store") is not False:
            raise BudgetDenied("Unexpected provider payload")
        allowed = ({"model", "instructions", "store", "input", "max_output_tokens", "text"}
                   if self._provider == "openai" else
                   {"model", "system_instruction", "input", "store", "generation_config", "response_format"})
        if set(body) != allowed:
            raise BudgetDenied("Unexpected provider fields")
        limit = (body.get("max_output_tokens") if self._provider == "openai"
                 else body.get("generation_config", {}).get("max_output_tokens"))
        if type(limit) is not int or not 0 < limit <= MAX_OUTPUT_TOKENS:
            raise BudgetDenied("Unexpected token limit")

    def maximum_cost(self, payload: bytes) -> int:
        self._validate(payload)
        return self._policy.maximum_cost(self._provider, self._model, payload)

    def execute_once(self, payload: bytes) -> ProviderReceipt:
        self._validate(payload)
        request = Request(ENDPOINTS[self._provider], data=payload,
                          headers=self._headers, method="POST")
        envelope = _json(self._transport(request))
        response = _answer(self._provider, self._model, envelope)
        cost = self._policy.verified_cost(self._provider, self._model, envelope)
        return ProviderReceipt(response, cost)
