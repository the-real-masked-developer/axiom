"""Server-owned provider selection; no network or credentials.

The preferred development provider is Gemini. Runtime remains mock until
an authorized operator enables a verified integration. Never auto-fallback
to a billable provider.
"""
from dataclasses import dataclass
from enum import Enum


class Provider(str, Enum):
    MOCK = "mock"
    GEMINI = "gemini"
    OPENAI = "openai"


GEMINI_DEVELOPMENT_MODEL = "gemini-3.8-flash"


@dataclass(frozen=True)
class ProviderConfig:
    provider: Provider = Provider.MOCK
    external_enabled: bool = False

    def __post_init__(self):
        if not isinstance(self.provider, Provider) or type(self.external_enabled) is not bool:
            raise ValueError("Invalid provider configuration")
        if self.provider is not Provider.MOCK and not self.external_enabled:
            raise ValueError("External provider not enabled")

    @property
    def model(self) -> str | None:
        if self.provider is Provider.GEMINI:
            return GEMINI_DEVELOPMENT_MODEL
        # OpenAI model remains deliberately unselected until migration.
        return None
