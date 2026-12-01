import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from uuid import uuid4

from server.ai_codecs import GeminiCodec, OpenAICodec
from server.ai_contract import AIContractError, Choice, CorrectionRequest, QuestionKind
from server.budget_guard import BudgetDenied, BudgetGuard, DuplicateRequest
from server.guarded_dispatch import DispatchPolicy, GuardedDispatcher, ProviderReceipt
from server.universal_engine import (
    ModelRegistry, ModelRoute, ReplayTransport, RouteUnavailable, UniversalAIEngine,
    fixture_key,
)


ANSWER = b'{"status":"proposed","selectedLabels":["B"],"answer":"Five","explanation":"Two divisors."}'


class FakeAdapter:
    def __init__(self, *, fail=False):
        self.calls = 0
        self.fail = fail

    def maximum_cost(self, payload):
        return 100

    def execute_once(self, payload):
        self.calls += 1
        if self.fail:
            raise TimeoutError("Unknown outcome")
        return ProviderReceipt(ANSWER, 25)


class UniversalTests(unittest.TestCase):
    def setUp(self):
        self.request = CorrectionRequest(
            uuid4(), "Choose a prime number.", QuestionKind.SINGLE, True,
            (Choice("A", "Four"), Choice("B", "Five")),
        )
        self.registry = ModelRegistry((
            ModelRoute("gemini-dev", "gemini", "gemini-3.8-flash", GeminiCodec(), True),
            ModelRoute("openai-test", "openai", "fixture-model", OpenAICodec(), True),
            ModelRoute("text-only", "fixture", "text-model", OpenAICodec(), False),
        ))
        planner = UniversalAIEngine(self.registry, ReplayTransport({}))
        self.fixtures = {
            fixture_key(planner.prepare(key, self.request)): ANSWER
            for key in ("gemini-dev", "openai-test")
        }

    def engine(self):
        return UniversalAIEngine(self.registry, ReplayTransport(self.fixtures))

    def test_switch_providers_without_changing_correction_contract(self):
        engine = self.engine()
        first = engine.correct("gemini-dev", self.request, attempt_id="one")
        second = engine.correct("openai-test", self.request, attempt_id="two")
        self.assertEqual(first.correction.to_wire(), second.correction.to_wire())
        self.assertEqual(first.provider, "gemini")
        self.assertEqual(second.provider, "openai")
        self.assertEqual(first.mode, "replay")

    def test_multimodal_payload_formats_share_schema(self):
        request = CorrectionRequest(
            self.request.question_id, self.request.original_text, self.request.kind,
            True, self.request.choices, b"fixture", "image/png",
        )
        engine = self.engine()
        gemini = json.loads(engine.prepare("gemini-dev", request).body)
        openai = json.loads(engine.prepare("openai-test", request).body)
        self.assertEqual(gemini["response_format"]["schema"], openai["text"]["format"]["schema"])
        self.assertEqual(gemini["input"][1]["type"], "image")
        self.assertTrue(openai["input"][0]["content"][1]["image_url"].startswith("data:image/png;"))
        self.assertFalse(gemini["store"])
        self.assertFalse(openai["store"])
        self.assertNotIn("tools", gemini)
        self.assertNotIn("tools", openai)
        with self.assertRaises(RouteUnavailable):
            engine.prepare("text-only", request)

    def test_unknown_route_missing_fixture_and_live_disabled_fail_closed(self):
        engine = self.engine()
        with self.assertRaises(RouteUnavailable):
            engine.correct("missing", self.request, attempt_id="one")
        with self.assertRaises(RouteUnavailable):
            engine.correct("text-only", self.request, attempt_id="one")
        with self.assertRaises(RouteUnavailable):
            engine.correct("gemini-dev", self.request, attempt_id="one", live=True)

    def test_incomplete_question_returns_no_answer_without_fixture(self):
        request = CorrectionRequest(uuid4(), "Part of a question", QuestionKind.UNKNOWN, False)
        result = self.engine().correct("gemini-dev", request, attempt_id="one")
        self.assertEqual(result.mode, "local")
        self.assertEqual(result.correction.status, "insufficientInformation")
        self.assertEqual(result.correction.answer, "")

    def test_rejects_bad_labels_fabricated_verification_and_duplicate_json_fields(self):
        key = fixture_key(self.engine().prepare("gemini-dev", self.request))
        for value in (ANSWER.replace(b'"B"', b'"C"'),
                      ANSWER.replace(b'"proposed"', b'"corroborated"'),
                      ANSWER.replace(b'"B"', b'"A","B"'),
                      ANSWER.replace(b'"answer":', b'"answer":"x","answer":')):
            engine = UniversalAIEngine(self.registry, ReplayTransport({key: value}))
            with self.assertRaises(AIContractError):
                engine.correct("gemini-dev", self.request, attempt_id="one")

    def test_guarded_external_route_blocks_zero_budget(self):
        with TemporaryDirectory() as directory:
            guard = BudgetGuard.provision(Path(directory) / "ledger.sqlite")
            adapter = FakeAdapter()
            dispatcher = GuardedDispatcher(guard, adapter, DispatchPolicy(enabled=True))
            engine = UniversalAIEngine(self.registry, ReplayTransport({}),
                                       dispatchers={"gemini-dev": dispatcher}, external_enabled=True)
            with self.assertRaises(BudgetDenied):
                engine.correct("gemini-dev", self.request, attempt_id="one", live=True)
            self.assertEqual(adapter.calls, 0)

    def test_timeout_does_not_fallback_and_same_attempt_blocked_across_models(self):
        with TemporaryDirectory() as directory:
            guard = BudgetGuard.provision(Path(directory) / "ledger.sqlite", cap=1000)
            failing, other = FakeAdapter(fail=True), FakeAdapter()
            policy = DispatchPolicy(enabled=True)
            engine = UniversalAIEngine(
                self.registry, ReplayTransport(self.fixtures), external_enabled=True,
                dispatchers={
                    "gemini-dev": GuardedDispatcher(guard, failing, policy),
                    "openai-test": GuardedDispatcher(guard, other, policy),
                },
            )
            with self.assertRaises(TimeoutError):
                engine.correct("gemini-dev", self.request, attempt_id="one", live=True)
            self.assertEqual(other.calls, 0)
            self.assertEqual(guard.balance().reserved, 100)
            with self.assertRaises(DuplicateRequest):
                engine.correct("openai-test", self.request, attempt_id="one", live=True)
            self.assertEqual(other.calls, 0)

    def test_registry_supports_additional_provider_without_engine_changes(self):
        route = ModelRoute("future", "future-provider", "fixture", OpenAICodec(), True)
        registry = ModelRegistry((route,))
        planner = UniversalAIEngine(registry, ReplayTransport({}))
        key = fixture_key(planner.prepare("future", self.request))
        engine = UniversalAIEngine(registry, ReplayTransport({key: ANSWER}))
        self.assertEqual(engine.correct("future", self.request, attempt_id="one").provider,
                         "future-provider")
        with self.assertRaises(ValueError):
            ModelRegistry((route, route))
