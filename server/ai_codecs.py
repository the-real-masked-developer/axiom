"""Offline wire-format adapters. No HTTP, credentials or provider calls."""
from __future__ import annotations

import base64
from dataclasses import dataclass
from typing import Protocol

from server.ai_contract import (
    CorrectionRequest, INSTRUCTION, MAX_OUTPUT_TOKENS, answer_schema, json_bytes
)


@dataclass(frozen=True)
class PreparedRequest:
    endpoint: str
    model: str
    body: bytes


class RequestCodec(Protocol):
    def prepare(self, model: str, request: CorrectionRequest) -> PreparedRequest: ...


class GeminiCodec:
    def prepare(self, model: str, request: CorrectionRequest) -> PreparedRequest:
        content = [{"type": "text", "text": request.document_text()}]
        if request.image is not None:
            content.append({
                "type": "image", "mime_type": request.mime_type,
                "data": base64.b64encode(request.image).decode("ascii"),
            })
        return PreparedRequest(
            "https://generativelanguage.googleapis.com/v1beta/interactions", model,
            json_bytes({
                "model": model, "system_instruction": INSTRUCTION,
                "input": content, "store": False,
                "generation_config": {"max_output_tokens": MAX_OUTPUT_TOKENS},
                "response_format": {
                    "type": "text", "mime_type": "application/json",
                    "schema": answer_schema(),
                },
            }),
        )


class OpenAICodec:
    def prepare(self, model: str, request: CorrectionRequest) -> PreparedRequest:
        content = [{"type": "input_text", "text": request.document_text()}]
        if request.image is not None:
            image = base64.b64encode(request.image).decode("ascii")
            content.append({
                "type": "input_image", "detail": "high",
                "image_url": f"data:{request.mime_type};base64,{image}",
            })
        return PreparedRequest(
            "https://api.openai.com/v1/responses", model,
            json_bytes({
                "model": model, "instructions": INSTRUCTION, "store": False,
                "input": [{"role": "user", "content": content}],
                "max_output_tokens": MAX_OUTPUT_TOKENS,
                "text": {"format": {
                    "type": "json_schema", "name": "axiom_correction_v1",
                    "strict": True, "schema": answer_schema(),
                }},
            }),
        )
