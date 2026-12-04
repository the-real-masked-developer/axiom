"""Owner-scoped settings API and guarded correction boundary.

Framework-independent WSGI adapter; no listening socket, TLS deployment,
provider verifier, production vault, or live route is provisioned here.
Never use a request-controlled URL, model, cost estimate, or live flag.
"""
from __future__ import annotations

from dataclasses import dataclass
from hashlib import sha256
from hmac import compare_digest
import json
from threading import RLock
from typing import Callable, Protocol
from uuid import UUID

from server.ai_contract import Choice, CorrectionRequest, QuestionKind
from server.budget_guard import BudgetDenied
from server.universal_engine import EngineResult, UniversalAIEngine

PROVIDERS = ("gemini", "openai")
MAX_BODY_BYTES = 64 * 1024


class SettingsRejected(ValueError):
    pass


class CredentialVault(Protocol):
    """Server-owned secret store, isolated to one authenticated owner."""
    def get(self, provider: str) -> str | None: ...
    def set(self, provider: str, secret: str) -> None: ...
    def delete(self, provider: str) -> None: ...


@dataclass(frozen=True)
class TrustedRoute:
    engine: UniversalAIEngine
    route_key: str


def _provider(value: object) -> str:
    if type(value) is not str or value not in PROVIDERS:
        raise SettingsRejected("Unknown provider")
    return value


def _secret(value: object) -> str:
    if (type(value) is not str or not 1 <= len(value) <= 4096
            or any(not 33 <= ord(c) <= 126 for c in value)):
        raise SettingsRejected("Invalid credential")
    return value


def _object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise SettingsRejected("Duplicate field")
        result[key] = value
    return result


class OwnerAISettings:
    """Runtime state is deliberately disabled on restart.

    Verification is bound to the exact stored key. The server supplies a
    non-generating verifier and the independently authorized route policy.
    A metadata check is not a billing or inference capability guarantee.
    """
    def __init__(
        self, vault: CredentialVault, *,
        verifier: Callable[[str, str], bool] | None = None,
        can_dispatch: Callable[[str], bool] | None = None,
        route_factory: Callable[[str, str], TrustedRoute] | None = None,
    ):
        self._vault = vault
        self._verifier = verifier
        self._can_dispatch = can_dispatch
        self._route_factory = route_factory
        self._selected = "gemini"
        self._enabled = False
        self._verified: dict[str, bytes] = {}
        self._lock = RLock()

    def _status(self, provider: str) -> str:
        key = self._vault.get(provider)
        if key is None:
            return "missing"
        fingerprint = self._verified.get(provider)
        return ("verified" if fingerprint is not None
                and compare_digest(fingerprint, sha256(key.encode()).digest())
                else "unverified")

    def _allowed(self) -> bool:
        if (self._status(self._selected) != "verified"
                or self._can_dispatch is None or self._route_factory is None):
            return False
        try:
            return self._can_dispatch(self._selected) is True
        except Exception:
            return False

    def snapshot(self) -> dict:
        with self._lock:
            allowed = self._allowed()
            if not allowed:
                self._enabled = False
            return {"selected": self._selected,
                    "gemini": self._status("gemini"),
                    "openai": self._status("openai"),
                    "enabled": self._enabled, "canActivate": allowed}

    def select(self, provider: str) -> None:
        with self._lock:
            self._selected = _provider(provider)
            self._enabled = False

    def save(self, provider: str, secret: str) -> None:
        with self._lock:
            provider, secret = _provider(provider), _secret(secret)
            if provider == self._selected:
                self._enabled = False
            self._verified.pop(provider, None)
            self._vault.set(provider, secret)

    def remove(self, provider: str) -> None:
        with self._lock:
            provider = _provider(provider)
            if provider == self._selected:
                self._enabled = False
            self._verified.pop(provider, None)
            self._vault.delete(provider)

    def verify(self, provider: str) -> None:
        with self._lock:
            provider = _provider(provider)
            if provider == self._selected:
                self._enabled = False
            self._verified.pop(provider, None)
            key = self._vault.get(provider)
            if key is None or self._verifier is None:
                raise SettingsRejected("Verification unavailable")
            if self._verifier(provider, key) is not True:
                raise SettingsRejected("Verification failed")
            self._verified[provider] = sha256(key.encode()).digest()

    def activate(self, enabled: bool) -> None:
        with self._lock:
            if type(enabled) is not bool:
                raise SettingsRejected("Invalid activation")
            self._enabled = False
            if enabled:
                if not self._allowed():
                    raise SettingsRejected("Dispatch not authorized")
                self._enabled = True

    def correct(self, request: CorrectionRequest) -> EngineResult:
        with self._lock:
            if not self._enabled or not self._allowed():
                self._enabled = False
                raise SettingsRejected("Correction disabled")
            provider = self._selected
            key = self._vault.get(provider)
            factory = self._route_factory
            if key is None or factory is None:
                raise SettingsRejected("Route unavailable")
            route = factory(provider, key)
            if not isinstance(route, TrustedRoute) or not isinstance(route.engine, UniversalAIEngine):
                raise SettingsRejected("Invalid route")
            if route.engine.provider_for(route.route_key) != provider:
                raise SettingsRejected("Provider mismatch")
        # No automatic fallback/retry. Each factory must use the SAME durable
        # owner ledger. One question ID is one live attempt across providers.
        # Credential/selection changes affect future attempts, not in-flight work.
        result = route.engine.correct(route.route_key, request,
                                      attempt_id="question:" + str(request.question_id), live=True)
        if result.provider != provider:
            raise SettingsRejected("Provider mismatch")
        return result


def _correction_request(body: dict) -> CorrectionRequest:
    if set(body) != {"questionID", "originalText", "kind", "isComplete", "choices"}:
        raise SettingsRejected("Invalid correction fields")
    if type(body["questionID"]) is not str or type(body["kind"]) is not str:
        raise SettingsRejected("Invalid identity")
    if type(body["choices"]) is not list:
        raise SettingsRejected("Invalid choices")
    choices = []
    for choice in body["choices"]:
        if type(choice) is not dict or set(choice) != {"label", "text"}:
            raise SettingsRejected("Invalid choice")
        choices.append(Choice(choice["label"], choice["text"]))
    return CorrectionRequest(UUID(body["questionID"]), body["originalText"],
                             QuestionKind(body["kind"]), body["isComplete"],
                             tuple(choices))


class OwnerAIApplication:
    """WSGI application for one separately authenticated owner.

    Token digest is provisioned outside Git; use a random high-entropy token.
    Requires trusted HTTPS termination, request/rate limits and a secret vault
    before deployment. All error bodies are generic and omit provider secrets.
    """
    def __init__(self, settings: OwnerAISettings, token_digest: bytes):
        if type(token_digest) is not bytes or len(token_digest) != 32:
            raise ValueError("Invalid owner token digest")
        self._settings = settings
        self._digest = token_digest

    def _authenticated(self, environ) -> bool:
        if environ.get("wsgi.url_scheme") != "https":
            return False
        value = environ.get("HTTP_AUTHORIZATION", "")
        if type(value) is not str or not value.startswith("Bearer ") or len(value) > 4103:
            return False
        token = value[7:]
        if not token or any(not 33 <= ord(c) <= 126 for c in token):
            return False
        return compare_digest(sha256(token.encode()).digest(), self._digest)

    @staticmethod
    def _body(environ) -> dict:
        if environ.get("CONTENT_TYPE", "").split(";", 1)[0] != "application/json":
            raise SettingsRejected("Invalid content type")
        length = int(environ.get("CONTENT_LENGTH") or "0")
        if not 0 < length <= MAX_BODY_BYTES:
            raise SettingsRejected("Invalid body length")
        raw = environ["wsgi.input"].read(length)
        if len(raw) != length:
            raise SettingsRejected("Truncated body")
        value = json.loads(raw, object_pairs_hook=_object)
        if type(value) is not dict:
            raise SettingsRejected("Invalid body")
        return value

    def _dispatch(self, environ) -> dict:
        method = environ.get("REQUEST_METHOD")
        path = environ.get("PATH_INFO")
        settings = self._settings
        root = "/v1/ai/settings"
        if path == root and method == "GET":
            pass
        elif path == root + "/provider" and method == "PUT":
            body = self._body(environ)
            if set(body) != {"provider"}:
                raise SettingsRejected("Invalid selection")
            settings.select(body["provider"])
        elif path == root + "/activation" and method == "PUT":
            body = self._body(environ)
            if set(body) != {"enabled"} or body["enabled"] not in ("true", "false"):
                raise SettingsRejected("Invalid activation")
            settings.activate(body["enabled"] == "true")
        elif path == "/v1/ai/corrections" and method == "POST":
            result = settings.correct(_correction_request(self._body(environ)))
            return result.correction.to_wire()
        elif isinstance(path, str) and path.startswith(root + "/credentials/"):
            parts = path[len(root + "/credentials/"):].split("/")
            provider = _provider(parts[0])
            if len(parts) == 1 and method == "PUT":
                body = self._body(environ)
                if set(body) != {"key"}:
                    raise SettingsRejected("Invalid credential fields")
                settings.save(provider, body["key"])
            elif len(parts) == 1 and method == "DELETE":
                settings.remove(provider)
            elif len(parts) == 2 and parts[1] == "verify" and method == "POST":
                settings.verify(provider)
            else:
                raise SettingsRejected("Unknown action")
        else:
            raise SettingsRejected("Unknown action")
        return settings.snapshot()

    def __call__(self, environ, start_response):
        if not self._authenticated(environ):
            status, value = "401 Unauthorized", {"error": "unauthorized"}
        else:
            try:
                status, value = "200 OK", self._dispatch(environ)
            except (SettingsRejected, ValueError, TypeError, RecursionError, BudgetDenied):
                status, value = "400 Bad Request", {"error": "operation_rejected"}
            except Exception:
                status, value = "503 Service Unavailable", {"error": "operation_unavailable"}
        data = json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode()
        start_response(status, [("Content-Type", "application/json"),
                                ("Content-Length", str(len(data))),
                                ("Cache-Control", "no-store")])
        return [data]
