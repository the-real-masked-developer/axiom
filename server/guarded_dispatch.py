"""Provider-independent dispatch boundary, tested only with fake adapters.

No network adapter, credentials, HTTP endpoint or live pricing is provided.
A future authenticated service must supply trusted provider-specific pricing
and usage reconciliation before enabling dispatch.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Protocol

from server.budget_guard import BudgetDenied, BudgetGuard, MAX_AMOUNT


@dataclass(frozen=True)
class DispatchPolicy:
    enabled: bool = False
    maximum_request_bytes: int = 64 * 1024
    maximum_attempt_cost: int = 100_000

    def __post_init__(self) -> None:
        if type(self.enabled) is not bool:
            raise ValueError("Invalid dispatch flag")
        if type(self.maximum_request_bytes) is not int or not (
            0 < self.maximum_request_bytes <= 8 * 1024 * 1024
        ):
            raise ValueError("Invalid request size limit")
        if type(self.maximum_attempt_cost) is not int or not (
            0 < self.maximum_attempt_cost <= MAX_AMOUNT
        ):
            raise ValueError("Invalid attempt cost limit")


@dataclass(frozen=True)
class ProviderReceipt:
    response: bytes
    verified_cost: int


class ProviderAdapter(Protocol):
    def maximum_cost(self, payload: bytes) -> int:
        """Trusted conservative bound, no billable action."""

    def execute_once(self, payload: bytes) -> ProviderReceipt:
        """Exactly one attempt, no internal retry; raise on unknown usage."""


class GuardedDispatcher:
    """Reserve before dispatch, never refund on ambiguous failure.

    The adapter and policy are server-owned, not request-controlled.
    Payload is already authenticated/authorized by the future service.
    """

    def __init__(
        self, ledger: BudgetGuard, adapter: ProviderAdapter,
        policy: DispatchPolicy = DispatchPolicy(),
    ):
        self._ledger = ledger
        self._adapter = adapter
        self._policy = policy

    def dispatch(self, attempt_id: str, payload: bytes) -> bytes:
        if not self._policy.enabled:
            raise BudgetDenied("Provider dispatch disabled")
        if type(payload) is not bytes or not (
            0 < len(payload) <= self._policy.maximum_request_bytes
        ):
            raise BudgetDenied("Request exceeds allowed bounds")

        maximum = self._adapter.maximum_cost(payload)
        if type(maximum) is not int or not (
            0 < maximum <= self._policy.maximum_attempt_cost
        ):
            raise BudgetDenied("No acceptable conservative cost bound")

        # An error here means no provider call. The reservation is committed
        # before the adapter is invoked, including across concurrent workers.
        self._ledger.reserve(attempt_id, maximum)
        # Any exception from the adapter keeps the reservation outstanding.
        receipt = self._adapter.execute_once(payload)
        if not isinstance(receipt, ProviderReceipt):
            raise BudgetDenied("Unrecognized provider receipt")
        balance = self._ledger.settle(attempt_id, receipt.verified_cost)
        if balance.frozen:
            raise BudgetDenied("Budget frozen after provider usage reconciliation")
        if type(receipt.response) is not bytes:
            raise BudgetDenied("Invalid provider response")
        return receipt.response
