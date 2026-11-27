from __future__ import annotations

import unittest

from runtime.saig_host.speech import (
    MAX_SPEECH_CHARS,
    project_speech_text,
)


class SpeechProjectionTests(unittest.TestCase):
    def test_route_speech_is_short_and_actionable(self) -> None:
        text = project_speech_text(
            "route",
            "很长的屏幕路线正文。" * 40,
            {
                "estimated_total_minutes": 90,
                "stops": [{"name": "江汉关"}, {"name": "江汉路"}],
            },
        )
        self.assertEqual(text, "约90分钟，先走江汉关。")
        self.assertIn("90", text)
        self.assertIn("江汉关", text)

    def test_general_speech_removes_markdown_and_urls(self) -> None:
        text = project_speech_text(
            "general",
            "**结论：先去江边。** 详情见 https://example.com。"
            "然后再看老街。第三句不应进入默认口播。",
        )
        self.assertEqual(text, "结论：先去江边。然后再看老街。")

    def test_speech_projector_hard_limits_long_sentences(self) -> None:
        text = project_speech_text("general", "这是很长的解释，" * 30)
        self.assertLessEqual(len(text), MAX_SPEECH_CHARS)

    def test_specialized_intents_do_not_read_full_display_text(self) -> None:
        community = project_speech_text("community", "完整社区说明。" * 50)
        spu = project_speech_text("spu_saig", "完整 SPU 说明。" * 50)
        self.assertEqual(community, "数命社区在智民里和光谷，重点是订单和交付。")
        self.assertEqual(spu, "SPU 重在判断、AI 和承担结果。")

    def test_wuhan_speech_is_a_short_conversational_invitation(self) -> None:
        text = project_speech_text(
            "wuhan",
            "武汉位于长江与汉水交汇处，由武昌、汉口、汉阳三镇共同构成城市空间。",
        )
        self.assertEqual(text, "武汉先看两江三镇和汉口老街。")
        self.assertNotIn("辨识度", text)
        self.assertNotIn("百科", text)

    def test_identity_speech_is_natural(self) -> None:
        text = project_speech_text("identity", "这段正文不应被直接朗读。" * 20)
        self.assertEqual(text, "我是你的城市 AI 接待员。")

    def test_generic_speech_uses_at_most_two_complete_sentences(self) -> None:
        text = project_speech_text(
            "general",
            "先去江汉关。再走到黎黄陂路。最后去江滩。",
        )
        self.assertEqual(text, "先去江汉关。再走到黎黄陂路。")
        self.assertNotIn("最后去江滩", text)

    def test_english_speech_keeps_two_complete_sentences(self) -> None:
        text = project_speech_text(
            "general",
            "Stay near the river. Check the metro after arrival. "
            "Do not walk too far.",
            language_mode="en",
        )
        self.assertEqual(
            text,
            "Stay near the river. Check the metro after arrival.",
        )
        self.assertLessEqual(len(text), 120)

    def test_plan_followup_uses_requested_stop(self) -> None:
        text = project_speech_text(
            "plan_followup",
            "刚才候选路线的第 2 站是“江汉关”，建议停留约 15 分钟。",
            {
                "estimated_total_minutes": 90,
                "stops": [{"name": "江汉关"}, {"name": "江汉路"}],
            },
        )
        self.assertEqual(text, "第2站是江汉关。")


if __name__ == "__main__":
    unittest.main()
