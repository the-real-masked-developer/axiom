import base64
import json
import unittest

from server.gemini_request import build_request, decode_answer, MAX_IMAGE_BYTES
from server.provider_config import Provider, ProviderConfig


class GeminiTests(unittest.TestCase):
    def test_external_provider_requires_explicit_enable(self):
        self.assertEqual(ProviderConfig().provider, Provider.MOCK)
        for provider in (Provider.GEMINI, Provider.OPENAI):
            with self.assertRaises(ValueError):
                ProviderConfig(provider)
        self.assertEqual(ProviderConfig(Provider.GEMINI, True).model, "gemini-3.8-flash")

    def test_request_is_stateless_tool_free_and_bounded(self):
        data = json.loads(build_request("Define a prime number."))
        self.assertEqual(data["model"], "gemini-3.8-flash")
        self.assertFalse(data["store"])
        self.assertNotIn("tools", data)
        self.assertEqual(data["generation_config"]["max_output_tokens"], 2048)
        self.assertEqual(data["response_format"]["mime_type"], "application/json")

    def test_image_encoding_and_size(self):
        image = b"synthetic fixture bytes"
        data = json.loads(build_request("Example", image=image))
        self.assertEqual(base64.b64decode(data["input"][1]["data"]), image)
        with self.assertRaises(ValueError):
            build_request("", image=b"x" * (MAX_IMAGE_BYTES + 1))
        with self.assertRaises(ValueError):
            build_request("")

    def test_rejects_unverified_status_or_inconsistent_answer(self):
        for value in [
            {"status": "corroborated", "answer": "Five", "explanation": "Example"},
            {"status": "insufficientInformation", "answer": "Five", "explanation": "Missing"},
            {"status": "proposed", "answer": "", "explanation": "Example"},
        ]:
            with self.assertRaises(ValueError):
                decode_answer(json.dumps(value))
        valid = {"status": "proposed", "answer": "Five", "explanation": "Two divisors."}
        self.assertEqual(decode_answer(json.dumps(valid)), valid)
