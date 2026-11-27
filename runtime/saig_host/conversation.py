from __future__ import annotations

from dataclasses import dataclass, field


@dataclass
class ConversationMemory:
    max_messages: int = 8
    max_chars: int = 6000
    _messages: list[dict[str, str]] = field(default_factory=list)

    def snapshot(self) -> list[dict[str, str]]:
        return [dict(message) for message in self._messages]

    def append_exchange(self, user_text: str, assistant_text: str) -> None:
        self._messages.extend(
            (
                {"role": "user", "text": user_text},
                {"role": "assistant", "text": assistant_text},
            )
        )
        self._trim()

    def restore(self, messages: list[dict[str, str]] | None) -> None:
        self._messages = [
            {
                "role": str(message.get("role", "")),
                "text": str(message.get("text", "")),
            }
            for message in (messages or [])
            if message.get("role") in {"user", "assistant"} and message.get("text")
        ]
        self._trim()

    def reset(self) -> None:
        self._messages = []

    def stats(self) -> dict[str, int]:
        return {
            "message_count": len(self._messages),
            "char_count": sum(len(message["text"]) for message in self._messages),
        }

    def _trim(self) -> None:
        while len(self._messages) > self.max_messages:
            self._messages.pop(0)
        while (
            len(self._messages) > 1
            and sum(len(message["text"]) for message in self._messages)
            > self.max_chars
        ):
            self._messages.pop(0)
        if self._messages and len(self._messages[0]["text"]) > self.max_chars:
            self._messages[0]["text"] = self._messages[0]["text"][
                -self.max_chars :
            ]
