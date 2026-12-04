import io
import json
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from uuid import uuid4

from server.ai_codecs import GeminiCodec, OpenAICodec
from server.ai_contract import Choice, CorrectionRequest, QuestionKind, json_bytes
from server.budget_guard import BudgetGuard
from server.guarded_dispatch import DispatchPolicy, GuardedDispatcher
from server.owner_ai_settings import OwnerAIApplication, OwnerAISettings, TrustedRoute
from server.provider_http import HTTPSProviderAdapter, MetadataVerifier
from server.universal_engine import ModelRegistry, ModelRoute, ReplayTransport, UniversalAIEngine


class MemoryVault:
    """Test fixture only, not a deployment secret store."""
    def __init__(self):
        self.keys = {}

    def get(self, provider):
        return self.keys.get(provider)

    def set(self, provider, secret):
        self.keys[provider] = secret

    def delete(self, provider):
        self.keys.pop(provider, None)


class FixtureCosts:
    def maximum_cost(self, provider, model, payload):
        return 10

    def verified_cost(self, provider, model, envelope):
        if envelope["usage"] != {"fixture": True}:
            raise ValueError("Unverified usage")
        return 4


class OwnerSettingsTests(unittest.TestCase):
    def setUp(self):
        self.vault = MemoryVault()
        self.token = "synthetic-owner-test-token"
        self.settings = OwnerAISettings(self.vault, verifier=lambda p, k: k.startswith("fixture-"))
        self.app = OwnerAIApplication(self.settings, sha256(self.token.encode()).digest())
        self.root = "/v1/ai/settings"

    def request(self, method, path, body=None, *, auth=True, secure=True):
        raw = json.dumps(body).encode() if body is not None else b""
        environ = {"REQUEST_METHOD": method, "PATH_INFO": path,
                   "wsgi.url_scheme": "https" if secure else "http",
                   "HTTP_AUTHORIZATION": "Bearer " + self.token if auth else "",
                   "CONTENT_TYPE": "application/json", "CONTENT_LENGTH": str(len(raw)),
                   "wsgi.input": io.BytesIO(raw)}
        statuses = []
        response = b"".join(self.app(environ, lambda status, headers: statuses.append(status)))
        self.assertNotIn(b"fixture-secret", response)
        return int(statuses[0].split()[0]), json.loads(response)

    def test_authentication_and_https_required(self):
        self.assertEqual(self.request("PUT", self.root + "/credentials/openai",
                                      {"key": "fixture-secret"}, auth=False)[0], 401)
        self.assertEqual(self.request("GET", self.root, secure=False)[0], 401)
        self.assertIsNone(self.vault.get("openai"))

    def test_separate_keys_and_no_secret_echo(self):
        for provider in ("gemini", "openai"):
            code, state = self.request("PUT", self.root + "/credentials/" + provider,
                                       {"key": "fixture-secret-" + provider})
            self.assertEqual(code, 200)
            self.assertEqual(state[provider], "unverified")
        self.assertEqual(self.vault.get("gemini"), "fixture-secret-gemini")
        self.assertEqual(self.vault.get("openai"), "fixture-secret-openai")
        self.assertEqual(self.request("POST", self.root + "/credentials/gemini/verify")[1]["gemini"],
                         "verified")
        state = self.request("DELETE", self.root + "/credentials/openai")[1]
        self.assertEqual(state["openai"], "missing")
        self.assertEqual(state["gemini"], "verified")

    def test_verification_does_not_authorize_spending(self):
        self.request("PUT", self.root + "/credentials/gemini", {"key": "fixture-secret"})
        self.request("POST", self.root + "/credentials/gemini/verify")
        self.assertEqual(self.request("PUT", self.root + "/activation", {"enabled": "true"})[0], 400)
        self.assertFalse(self.request("GET", self.root)[1]["enabled"])

    def test_replace_invalidates_verification(self):
        self.settings.save("gemini", "fixture-secret-one")
        self.settings.verify("gemini")
        self.settings.save("gemini", "fixture-secret-two")
        self.assertEqual(self.settings.snapshot()["gemini"], "unverified")

    def test_unknown_provider_and_control_characters_rejected(self):
        self.assertEqual(self.request("PUT", self.root + "/provider", {"provider": "unknown"})[0], 400)
        self.assertEqual(self.request("PUT", self.root + "/credentials/openai",
                                      {"key": "fixture-secret\nother"})[0], 400)

    def test_guarded_correction_uses_selected_key_and_never_falls_back(self):
        with TemporaryDirectory() as directory:
            ledger = BudgetGuard.provision(Path(directory) / "ledger.sqlite", cap=20)
            calls = []
            allow = {"gemini": True, "openai": True}
            answer = json.dumps({"status": "proposed", "selectedLabels": ["B"],
                                 "answer": "B", "explanation": "Two is prime."})
            def factory(provider, key):
                model = "fixture-" + provider
                codec = GeminiCodec() if provider == "gemini" else OpenAICodec()
                def transport(request):
                    calls.append((provider, request.get_header("Authorization"),
                                  request.get_header("X-goog-api-key")))
                    envelope = {"status": "completed", "model": model, "usage": {"fixture": True}}
                    if provider == "gemini":
                        envelope["steps"] = [{"type": "model_output", "content": [
                            {"type": "text", "text": answer}]}]
                    else:
                        envelope["output"] = [{"type": "message", "role": "assistant", "status": "completed",
                                               "content": [{"type": "output_text", "text": answer}]}]
                    return json_bytes(envelope)
                adapter = HTTPSProviderAdapter(provider, model, key, FixtureCosts(),
                                               enabled=True, transport=transport)
                dispatcher = GuardedDispatcher(ledger, adapter, DispatchPolicy(enabled=True))
                route = ModelRoute(provider, provider, model, codec, False)
                engine = UniversalAIEngine(ModelRegistry((route,)), ReplayTransport({}),
                                           dispatchers={provider: dispatcher}, external_enabled=True)
                return TrustedRoute(engine, provider)
            self.settings = OwnerAISettings(self.vault, verifier=lambda p, k: True,
                                            can_dispatch=lambda p: allow[p], route_factory=factory)
            self.app = OwnerAIApplication(self.settings, sha256(self.token.encode()).digest())
            for provider in ("gemini", "openai"):
                self.settings.save(provider, "fixture-secret-" + provider)
                self.settings.verify(provider)
            body = {"questionID": str(uuid4()), "originalText": "Which number is prime?",
                    "kind": "singleChoice", "isComplete": True,
                    "choices": [{"label": "A", "text": "4"}, {"label": "B", "text": "2"}]}
            self.settings.activate(True)
            code, result = self.request("POST", "/v1/ai/corrections", body)
            self.assertEqual(code, 200)
            self.assertEqual(result["selectedLabels"], ["B"])
            self.assertEqual(calls, [("gemini", None, "fixture-secret-gemini")])
            self.settings.select("openai")
            self.assertEqual(self.request("POST", "/v1/ai/corrections", body)[0], 400)
            self.settings.activate(True)
            self.assertEqual(self.request("POST", "/v1/ai/corrections", body)[0], 400)
            self.assertEqual(len(calls), 1)
            body["questionID"] = str(uuid4())
            self.assertEqual(self.request("POST", "/v1/ai/corrections", body)[0], 200)
            self.assertEqual(calls[-1], ("openai", "Bearer fixture-secret-openai", None))
            self.assertEqual(ledger.balance().spent, 8)
            allow["openai"] = False
            body["questionID"] = str(uuid4())
            self.assertEqual(self.request("POST", "/v1/ai/corrections", body)[0], 400)
            self.assertEqual(len(calls), 2)

    def test_metadata_check_only_when_explicitly_enabled(self):
        calls = []
        def transport(request):
            calls.append(request)
            return json_bytes({"name": "models/fixture-gemini"})
        disabled = MetadataVerifier({"gemini": "fixture-gemini"}, transport=transport)
        self.assertFalse(disabled("gemini", "fixture-secret"))
        self.assertEqual(calls, [])
        enabled = MetadataVerifier({"gemini": "fixture-gemini"}, enabled=True, transport=transport)
        self.assertTrue(enabled("gemini", "fixture-secret"))
        self.assertEqual(calls[0].get_method(), "GET")
        self.assertEqual(calls[0].full_url, "https://generativelanguage.googleapis.com/v1beta/models/fixture-gemini")


if __name__ == "__main__":
    unittest.main()
