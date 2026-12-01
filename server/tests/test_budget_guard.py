from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
import sqlite3
import unittest

from server.budget_guard import BudgetDenied, BudgetError, BudgetGuard, DuplicateRequest


class BudgetTests(unittest.TestCase):
    def setUp(self):
        self.directory = TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name) / "ledger.sqlite"

    def test_default_is_disabled_and_missing_database_fails_closed(self):
        with self.assertRaises(sqlite3.OperationalError):
            BudgetGuard(self.path).reserve("missing", 1)
        guard = BudgetGuard.provision(self.path)
        with self.assertRaises(BudgetDenied):
            guard.reserve("disabled", 1)

    def test_reservation_and_settlement_persist_across_restart(self):
        guard = BudgetGuard.provision(self.path, cap=4_000_000)
        guard.reserve("one", 1_000_000)
        reopened = BudgetGuard(self.path)
        self.assertEqual(reopened.balance().available, 3_000_000)
        with self.assertRaises(DuplicateRequest):
            reopened.reserve("one", 1_000_000)
        settled = reopened.settle("one", 250_000)
        self.assertEqual(settled.available, 3_750_000)
        self.assertEqual(reopened.settle("one", 250_000), settled)
        with self.assertRaises(BudgetError):
            reopened.settle("one", 0)

    def test_parallel_requests_cannot_oversubscribe(self):
        BudgetGuard.provision(self.path, cap=4_000_000)

        def attempt(i):
            try:
                BudgetGuard(self.path).reserve(str(i), 1_000_000)
                return True
            except BudgetDenied:
                return False

        with ThreadPoolExecutor(max_workers=12) as executor:
            outcomes = list(executor.map(attempt, range(24)))
        self.assertEqual(sum(outcomes), 4)
        self.assertEqual(BudgetGuard(self.path).balance().available, 0)

    def test_unknown_attempt_remains_reserved_and_overrun_freezes(self):
        guard = BudgetGuard.provision(self.path, cap=4_000_000)
        guard.reserve("unknown", 1_000_000)
        guard.reserve("overrun", 200_000)
        balance = guard.settle("overrun", 250_000)
        self.assertTrue(balance.frozen)
        self.assertEqual(balance.reserved, 1_000_000)
        self.assertEqual(balance.spent, 250_000)
        with self.assertRaises(BudgetDenied):
            BudgetGuard(self.path).reserve("new", 1)

    def test_existing_ledger_cannot_be_reinitialized(self):
        guard = BudgetGuard.provision(self.path, cap=100)
        guard.reserve("one", 100)
        with self.assertRaises(FileExistsError):
            BudgetGuard.provision(self.path, cap=10_000)
        self.assertEqual(guard.balance().available, 0)

    def test_invalid_amount_and_unknown_settlement_rejected(self):
        guard = BudgetGuard.provision(self.path, cap=100)
        for value in (0, -1, True, 0.1, 10**13):
            with self.assertRaises(ValueError):
                guard.reserve("bad", value)
        with self.assertRaises(BudgetError):
            guard.settle("missing", 0)
        self.assertEqual(guard.balance().available, 100)


if __name__ == "__main__":
    unittest.main()
