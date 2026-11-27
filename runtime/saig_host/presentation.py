from __future__ import annotations

import re


BILINGUAL_TRANSLATION_UNAVAILABLE_TEXT = (
    "English:\n"
    "Bilingual display was requested, but the active model did not return "
    "an English section. Please retry with a bilingual-capable model."
)


def normalize_display_text(text: str) -> str:
    """Return safe plain text for the existing text-only desktop UI."""
    value = text.replace("\r\n", "\n").replace("\r", "\n")
    value = re.sub(r"\*\*(.*?)\*\*", r"\1", value, flags=re.DOTALL)
    value = re.sub(r"__(.*?)__", r"\1", value, flags=re.DOTALL)
    value = re.sub(r"`([^`]*)`", r"\1", value)
    value = value.replace("＊", "*")
    lines: list[str] = []
    for raw_line in value.split("\n"):
        line = raw_line.strip()
        line = re.sub(r"^#{1,6}\s*", "", line)
        line = re.sub(r"^[-*+]\s+", "• ", line)
        lines.append(line)
    value = "\n".join(lines)
    value = re.sub(r"\n{3,}", "\n\n", value)
    return value.strip()


def ensure_bilingual_display_text(text: str) -> str:
    value = normalize_display_text(text)
    if re.search(r"(?im)^\s*(?:English|英文)\s*[:：]\s*$", value):
        return value
    return f"{value}\n\n{BILINGUAL_TRANSLATION_UNAVAILABLE_TEXT}".strip()


__all__ = [
    "BILINGUAL_TRANSLATION_UNAVAILABLE_TEXT",
    "ensure_bilingual_display_text",
    "normalize_display_text",
]
