from __future__ import annotations

import unittest
from pathlib import Path

from runtime.saig_host.city_services import (
    CityServiceClient,
    infer_city,
    infer_day_offset,
)


class CityServiceTests(unittest.TestCase):
    def setUp(self) -> None:
        self.client = CityServiceClient(
            Path(__file__).resolve().parents[2]
            / "runtime"
            / "data"
            / "local_merchants.json"
        )

    def test_weather_city_and_day_inference(self) -> None:
        self.assertEqual(infer_city("北京明天天气怎么样？"), "北京")
        self.assertEqual(infer_city("今天天气怎么样？"), "武汉")
        self.assertEqual(infer_day_offset("明天要带伞吗？"), 1)
        self.assertEqual(infer_day_offset("今天冷不冷？"), 0)

    def test_riverside_care_avoids_repeating_outerwear_advice(self) -> None:
        care = self.client.care_hint(
            location={
                "display_address": "中国 · 湖北省 · 武汉市 · 江岸区 · 江滩"
            },
            weather={
                "low_c": 8,
                "high_c": 16,
                "precipitation_probability": 0,
                "precipitation_mm": 0,
                "wind_kmh": 12,
            },
            intent="local_places",
        )
        self.assertIn("江边风", care["text"])
        self.assertEqual(care["text"].count("外套"), 1)
        self.assertIn("riverside", care["trigger"])

    def test_care_has_no_default_filler_without_a_real_trigger(self) -> None:
        care = self.client.care_hint(
            location={"display_address": None},
            weather=None,
            intent="general",
        )
        self.assertEqual(care["text"], "")
        self.assertEqual(care["speech_text"], "")
        self.assertEqual(care["trigger"], "")
        self.assertNotIn("不着急", care["text"])

    def test_food_catalog_matches_bbq_intent(self) -> None:
        result = self.client.local_places(
            text="我饿了，想吃烧烤。",
            location=None,
        )
        names = [item["name"] for item in result["items"]]
        self.assertTrue(any("万松园" in name for name in names))
        self.assertTrue(any("水塔" in name for name in names))


if __name__ == "__main__":
    unittest.main()
