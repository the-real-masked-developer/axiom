"""Offline transactional spend ledger. No provider client or network access.

Amounts are integer USD microdollars. Only a trusted server component may
calculate a conservative reservation or settle verified provider usage.
Never expose these operations as unauthenticated client endpoints.
"""
from __future__ import annotations

from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
import os
import sqlite3
from typing import Iterator


class BudgetError(RuntimeError):
    pass


class BudgetDenied(BudgetError):
    pass


class DuplicateRequest(BudgetDenied):
    pass


MAX_AMOUNT = 10**12


def _amount(value: int, *, positive: bool = False) -> int:
    if type(value) is not int or not (int(positive) <= value <= MAX_AMOUNT):
        raise ValueError("Invalid microdollar amount")
    return value


def _request_id(value: str) -> str:
    if not isinstance(value, str) or not value.strip() or len(value) > 128:
        raise ValueError("Invalid request identifier")
    return value


@dataclass(frozen=True)
class Balance:
    cap: int
    spent: int
    reserved: int
    frozen: bool

    @property
    def available(self) -> int:
        return 0 if self.frozen else max(0, self.cap - self.spent - self.reserved)


class BudgetGuard:
    """Single-ledger, multi-worker reservation with fail-closed persistence.

    A successful reserve authorizes at most ONE provider attempt. Duplicate
    IDs are rejected, not treated as new authorization. An unknown outcome
    stays reserved until reconciled; there is no timeout-based refund.
    """

    def __init__(self, path: Path):
        self.path = Path(path).resolve()

    @classmethod
    def provision(cls, path: Path, *, cap: int = 0) -> BudgetGuard:
        """Explicit one-time initialization; never overwrite an existing ledger."""
        _amount(cap)
        path = Path(path).resolve()
        path.parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        os.close(fd)
        guard = cls(path)
        with guard._transaction() as db:
            db.execute("""
                CREATE TABLE policy (
                    id INTEGER PRIMARY KEY CHECK(id = 1),
                    cap INTEGER NOT NULL CHECK(cap >= 0),
                    frozen INTEGER NOT NULL CHECK(frozen IN (0, 1))
                )
            """)
            db.execute("""
                CREATE TABLE requests (
                    id TEXT PRIMARY KEY,
                    reserved INTEGER NOT NULL CHECK(reserved > 0),
                    actual INTEGER CHECK(actual >= 0)
                )
            """)
            db.execute("INSERT INTO policy VALUES (1, ?, 0)", (cap,))
        return guard

    @contextmanager
    def _transaction(self) -> Iterator[sqlite3.Connection]:
        # mode=rw refuses a missing ledger; no silent fresh budget after loss.
        db = sqlite3.connect(
            self.path.as_uri() + "?mode=rw",
            uri=True, isolation_level=None, timeout=10,
        )
        try:
            db.execute("PRAGMA synchronous=FULL")
            db.execute("BEGIN IMMEDIATE")
            yield db
            db.execute("COMMIT")
        except BaseException:
            if db.in_transaction:
                db.execute("ROLLBACK")
            raise
        finally:
            db.close()

    @staticmethod
    def _balance(db: sqlite3.Connection) -> Balance:
        row = db.execute("SELECT cap, frozen FROM policy WHERE id=1").fetchone()
        if row is None:
            raise BudgetError("Ledger policy missing")
        cap, frozen = row
        _amount(cap)
        if frozen not in (0, 1):
            raise BudgetError("Ledger policy invalid")
        spent, held = db.execute("""
            SELECT COALESCE(SUM(actual), 0),
                   COALESCE(SUM(CASE WHEN actual IS NULL THEN reserved ELSE 0 END), 0)
            FROM requests
        """).fetchone()
        if spent < 0 or held < 0:
            raise BudgetError("Ledger balance invalid")
        return Balance(cap, spent, held, bool(frozen))

    def balance(self) -> Balance:
        with self._transaction() as db:
            return self._balance(db)

    def reserve(self, request_id: str, maximum_cost: int) -> None:
        _request_id(request_id)
        _amount(maximum_cost, positive=True)
        with self._transaction() as db:
            balance = self._balance(db)
            if db.execute("SELECT 1 FROM requests WHERE id=?", (request_id,)).fetchone():
                raise DuplicateRequest("Attempt already recorded; do not dispatch again")
            if balance.frozen or maximum_cost > balance.available:
                raise BudgetDenied("Budget unavailable")
            db.execute("INSERT INTO requests VALUES (?, ?, NULL)", (request_id, maximum_cost))

    def settle(self, request_id: str, verified_actual_cost: int) -> Balance:
        """Settle only verified usage (including confirmed zero cost).
        Unknown transport errors and timeouts must NOT be settled as zero.
        An observed overrun is recorded and permanently freezes this ledger.
        """
        _request_id(request_id)
        _amount(verified_actual_cost)
        with self._transaction() as db:
            self._balance(db)
            row = db.execute("SELECT reserved, actual FROM requests WHERE id=?", (request_id,)).fetchone()
            if row is None:
                raise BudgetError("Unknown attempt")
            reserved, actual = row
            if actual is not None:
                if actual != verified_actual_cost:
                    raise BudgetError("Conflicting settlement")
                return self._balance(db)
            db.execute("UPDATE requests SET actual=? WHERE id=?", (verified_actual_cost, request_id))
            if verified_actual_cost > reserved:
                db.execute("UPDATE policy SET frozen=1 WHERE id=1")
            return self._balance(db)
