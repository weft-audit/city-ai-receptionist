from __future__ import annotations

import unittest

from runtime.saig_host.presentation import normalize_display_text


class PresentationTests(unittest.TestCase):
    def test_display_text_removes_plain_text_markdown_markers(self) -> None:
        self.assertEqual(
            normalize_display_text(
                "## 安排\n\n**上午**去江汉关\n- 下午去江滩\n`导航`"
            ),
            "安排\n\n上午去江汉关\n• 下午去江滩\n导航",
        )

    def test_display_text_keeps_safe_line_breaks(self) -> None:
        self.assertEqual(
            normalize_display_text("第一段\n\n第二段\n\n\n第三段"),
            "第一段\n\n第二段\n\n第三段",
        )


if __name__ == "__main__":
    unittest.main()
