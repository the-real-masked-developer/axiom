from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Lock
import unittest

from server.budget_guard import BudgetDenied, BudgetGuard, DuplicateRequest
from server.guarded_dispatch import DispatchPolicy, GuardedDispatcher, ProviderReceipt


class FakeProvider:
    def __init__(self, maximum=100, actual=25, *, timeout=False):
        self.maximum = maximum
        self.actual = actual
        self.timeout = timeout
        self.calls = 0
        self.lock = Lock()

    def maximum_cost(self, payload):
        return self.maximum

    def execute_once(self, payload):
        with self.lock:
            self.calls += 1
        if self.timeout:
            raise TimeoutError("Unknown provider outcome")
        return ProviderReceipt(b"fixture response", self.actual)


class DispatchTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "ledger.sqlite"
        self.policy = DispatchPolicy(enabled=True, maximum_request_bytes=32,
                                     maximum_attempt_cost=100)

    def test_default_disabled_even_with_available_budget(self):
        guard = BudgetGuard.provision(self.path, cap=1000)
        provider = FakeProvider()
        with self.assertRaises(BudgetDenied):
            GuardedDispatcher(guard, provider).dispatch("one", b"fixture")
        self.assertEqual(provider.calls, 0)
        self.assertEqual(guard.balance().reserved, 0)

    def test_zero_budget_blocks_before_provider_execution(self):
        guard = BudgetGuard.provision(self.path)
        provider = FakeProvider()
        with self.assertRaises(BudgetDenied):
            GuardedDispatcher(guard, provider, self.policy).dispatch("one", b"fixture")
        self.assertEqual(provider.calls, 0)

    def test_settlement_and_duplicate_block(self):
        guard = BudgetGuard.provision(self.path, cap=1000)
        provider = FakeProvider()
        dispatcher = GuardedDispatcher(guard, provider, self.policy)
        self.assertEqual(dispatcher.dispatch("one", b"fixture"), b"fixture response")
        self.assertEqual(guard.balance().spent, 25)
        self.assertEqual(guard.balance().reserved, 0)
        with self.assertRaises(DuplicateRequest):
            dispatcher.dispatch("one", b"fixture")
        self.assertEqual(provider.calls, 1)

    def test_timeout_keeps_reservation_and_never_retries(self):
        guard = BudgetGuard.provision(self.path, cap=100)
        provider = FakeProvider(timeout=True)
        dispatcher = GuardedDispatcher(guard, provider, self.policy)
        with self.assertRaises(TimeoutError):
            dispatcher.dispatch("one", b"fixture")
        self.assertEqual(guard.balance().reserved, 100)
        with self.assertRaises(DuplicateRequest):
            dispatcher.dispatch("one", b"fixture")
        with self.assertRaises(BudgetDenied):
            dispatcher.dispatch("two", b"fixture")
        self.assertEqual(provider.calls, 1)

    def test_invalid_bounds_never_dispatch(self):
        guard = BudgetGuard.provision(self.path, cap=1000)
        for maximum in (0, -1, 101, True, 0.1):
            provider = FakeProvider(maximum=maximum)
            with self.assertRaises(BudgetDenied):
                GuardedDispatcher(guard, provider, self.policy).dispatch("one", b"fixture")
            self.assertEqual(provider.calls, 0)
        provider = FakeProvider()
        with self.assertRaises(BudgetDenied):
            GuardedDispatcher(guard, provider, self.policy).dispatch("two", b"x" * 33)
        self.assertEqual(provider.calls, 0)

    def test_overrun_is_recorded_and_freezes_future_dispatch(self):
        guard = BudgetGuard.provision(self.path, cap=1000)
        provider = FakeProvider(actual=101)
        dispatcher = GuardedDispatcher(guard, provider, self.policy)
        with self.assertRaises(BudgetDenied):
            dispatcher.dispatch("one", b"fixture")
        self.assertTrue(guard.balance().frozen)
        self.assertEqual(guard.balance().spent, 101)
        with self.assertRaises(BudgetDenied):
            dispatcher.dispatch("two", b"fixture")
        self.assertEqual(provider.calls, 1)

    def test_concurrent_duplicate_attempt_only_executes_once(self):
        guard = BudgetGuard.provision(self.path, cap=1000)
        provider = FakeProvider()
        dispatcher = GuardedDispatcher(guard, provider, self.policy)

        def attempt(_):
            try:
                dispatcher.dispatch("same", b"fixture")
                return True
            except DuplicateRequest:
                return False

        with ThreadPoolExecutor(max_workers=8) as executor:
            outcomes = list(executor.map(attempt, range(16)))
        self.assertEqual(sum(outcomes), 1)
        self.assertEqual(provider.calls, 1)


if __name__ == "__main__":
    unittest.main()
