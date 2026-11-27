from __future__ import annotations

import json
import re
import shutil
import subprocess
import unittest
from html.parser import HTMLParser
from pathlib import Path


WEB_ROOT = Path(__file__).resolve().parents[1] / "web"
PROJECT_ROOT = WEB_ROOT.parents[1]


class _ButtonParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.button_ids: list[str] = []
        self.button_attrs: list[dict[str, str | None]] = []

    def handle_starttag(
        self,
        tag: str,
        attrs: list[tuple[str, str | None]],
    ) -> None:
        if tag != "button":
            return
        values = dict(attrs)
        self.button_attrs.append(values)
        if values.get("id"):
            self.button_ids.append(str(values["id"]))


class WebUiContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.html = (WEB_ROOT / "index.html").read_text(encoding="utf-8")
        cls.css = (WEB_ROOT / "styles.css").read_text(encoding="utf-8")
        cls.javascript = (WEB_ROOT / "app.js").read_text(encoding="utf-8")

    def test_internal_test_controls_are_not_in_product_ui(self) -> None:
        self.assertIn("styles.css?v=20261127-public-safe-assets", self.html)
        self.assertIn(
            "app.js?v=20261127-public-safe-assets",
            self.html,
        )
        self.assertNotIn('id="judgeButton"', self.html)
        self.assertNotIn("judgeButton", self.javascript)
        self.assertNotIn(".judge-button", self.css)

        mobile_index = (
            WEB_ROOT.parents[1]
            / "mobile"
            / "entry"
            / "src"
            / "main"
            / "ets"
            / "pages"
            / "Index.ets"
        )
        mobile_text = mobile_index.read_text(encoding="utf-8")
        self.assertIn("private languageModeControl", mobile_text)
        self.assertIn("this.languageModeControl()", mobile_text)
        self.assertIn("this.languageMode = 'zh-CN';", mobile_text)
        self.assertNotIn("preferencesStore.get('language_mode'", mobile_text)
        self.assertNotRegex(
            mobile_text,
            r"preferencesStore\.put\(\s*'language_mode'",
        )
        self.assertIn(
            "if (role !== 'assistant') {\n"
            "      this.scrollConversationToBottom();\n"
            "    }",
            mobile_text,
        )
        self.assertNotIn(
            "normalizeAssistantDisplayText(this.streamingRawText);\n"
            "            this.scrollConversationToBottom();",
            mobile_text,
        )
        self.assertNotIn(
            "stream.bubble.textContent = normalizeDisplayText(stream.rawText);\n"
            "    scrollToBottom();",
            self.javascript,
        )
        self.assertNotIn(
            "state.stream = { row, stack, bubble, generationId, rawText: \"\" };\n"
            "  state.generationActive = true;\n"
            "  syncControls();\n"
            "  scrollToBottom();",
            self.javascript,
        )
        for marker in (
            "Button(this.tr('评委'))",
            "试听调整后的声音",
            "previewSpeech",
            "运行本地 40 题金例",
            "运行手机 27 项验收",
            "运行 DeepSeek 实时验收",
        ):
            self.assertNotIn(marker, mobile_text)

    def test_dom_ids_are_unique_and_required_roots_exist(self) -> None:
        ids = re.findall(r'\bid="([^"]+)"', self.html)
        self.assertEqual(len(ids), len(set(ids)))
        for required in (
            "messages",
            "welcomeCard",
            "messageInput",
            "sendButton",
            "stopButton",
            "micButton",
            "newSessionButton",
            "settingsNewSessionButton",
            "settingsClearSessionButton",
            "sessionDataFeedback",
            "settingsDrawer",
            "mediaPreview",
            "webSearchProvider",
            "webSearchKeyInput",
            "webSearchTestButton",
            "webSearchSaveButton",
            "webSearchDisableButton",
            "modelNotice",
            "modelNoticeSettings",
            "capabilitiesButton",
            "capabilitiesBackdrop",
            "capabilitiesDrawer",
            "capabilitiesClose",
            "capabilityCoreStatus",
            "capabilityTimeStatus",
            "capabilityModelStatus",
            "capabilitySearchStatus",
            "capabilityMapStatus",
            "capabilityLocationStatus",
            "capabilityInventory",
        ):
            self.assertEqual(ids.count(required), 1, required)

    def test_no_key_notice_names_deepseek_and_opens_settings(self) -> None:
        self.assertIn("暂未搭载 DeepSeek API Key", self.html)
        self.assertIn("el.modelNotice.hidden = configured", self.javascript)
        self.assertIn("el.modelNoticeSettings.addEventListener", self.javascript)

    def test_single_main_stream_and_settings_drawer_replace_old_side_panels(
        self,
    ) -> None:
        self.assertEqual(self.html.count('id="messages"'), 1)
        self.assertNotIn('class="workspace"', self.html)
        self.assertNotIn('id="delivery"', self.html)
        self.assertNotIn('id="plan"', self.html)
        self.assertNotIn('id="action"', self.html)
        self.assertIn('id="settingsDrawer"', self.html)
        self.assertIn('role="dialog"', self.html)

    def test_static_buttons_have_real_handlers_or_quick_prompt_actions(
        self,
    ) -> None:
        parser = _ButtonParser()
        parser.feed(self.html)
        missing: list[str] = []
        for attrs in parser.button_attrs:
            if attrs.get("data-prompt"):
                continue
            button_id = attrs.get("id")
            if not button_id or f"#{button_id}" not in self.javascript:
                missing.append(str(button_id))
        self.assertEqual(missing, [])
        self.assertIn('document.querySelectorAll("[data-prompt]")', self.javascript)

    def test_button_state_rules_are_explicit_and_exclusive(self) -> None:
        self.assertIn("el.sendButton.hidden = generating", self.javascript)
        self.assertIn("el.stopButton.hidden = !generating", self.javascript)
        self.assertIn("el.stopButton.disabled = state.interruptRequested", self.javascript)
        self.assertIn("el.resumeButton.hidden = !connected || generating || !interrupted", self.javascript)
        self.assertIn("el.mapButton.disabled = !state.currentPosition", self.javascript)
        self.assertIn("state.actionBusy || !state.pendingAction || !connected", self.javascript)
        self.assertIn("position.latitude.toFixed(2)", self.javascript)
        self.assertNotIn("position.latitude.toFixed(5)", self.javascript)
        self.assertIn("el.appFrame.inert = true", self.javascript)
        self.assertIn("removePendingActionCards();", self.javascript)
        self.assertIn(
            "if (shouldClearPendingActionOnError(payload.code)) {",
            self.javascript,
        )
        self.assertIn(
            '["NO_PENDING_ACTION", "ACTION_MISMATCH", "TASK_MISSING"]',
            self.javascript,
        )
        self.assertIn("preserveWelcome", self.javascript)
        self.assertIn("state.noticeKeys", self.javascript)
        self.assertIn("scrollbar-width: none", self.css)
        self.assertNotIn("payload.care_text) showToast", self.javascript)
        self.assertIn("providerAction", self.javascript)
        self.assertNotIn('localStorage.setItem("saig.provider', self.javascript)
        self.assertNotIn(
            'localStorage.setItem("saig.language_mode"',
            self.javascript,
        )
        self.assertIn(
            'localStorage.removeItem("saig.language_mode")',
            self.javascript,
        )
        self.assertIn("webSearchAction", self.javascript)
        self.assertIn("refreshWebSearchStatus", self.javascript)
        self.assertNotIn(
            'localStorage.setItem("saig.web_search',
            self.javascript,
        )

    def test_new_session_and_clear_data_are_separate_actions(self) -> None:
        self.assertIn('id="newSessionButton"', self.html)
        self.assertIn('id="settingsNewSessionButton"', self.html)
        self.assertIn('id="settingsClearSessionButton"', self.html)
        self.assertLess(
            self.html.index('id="settingsDrawer"'),
            self.html.index('id="settingsNewSessionButton"'),
        )
        self.assertLess(
            self.html.index('id="settingsClearSessionButton"'),
            self.html.index("<h3>动作边界</h3>"),
        )
        self.assertIn("async function startNewSession()", self.javascript)
        self.assertIn(
            "async function clearCurrentSessionData()",
            self.javascript,
        )
        self.assertIn('method: "DELETE"', self.javascript)
        self.assertIn(
            "旧会话数据仍保留",
            self.javascript,
        )
        self.assertIn(
            "当前会话数据已清除",
            self.javascript,
        )
        self.assertIn(
            "el.settingsClearSessionButton.addEventListener",
            self.javascript,
        )
        mobile_index = (
            WEB_ROOT.parents[1]
            / "mobile"
            / "entry"
            / "src"
            / "main"
            / "ets"
            / "pages"
            / "Index.ets"
        )
        mobile_text = mobile_index.read_text(encoding="utf-8")
        self.assertIn("private async startNewSession()", mobile_text)
        self.assertIn("private async clearCurrentSessionData()", mobile_text)
        self.assertIn("this.startNewSession();", mobile_text)
        self.assertIn("this.clearCurrentSessionData();", mobile_text)
        self.assertIn(
            "await this.client.deleteCurrentSession();",
            mobile_text,
        )
        self.assertIn(
            "await this.localCore?.resetSession(true);",
            mobile_text,
        )

    def test_host_restart_recovers_stale_browser_session(self) -> None:
        self.assertIn("async function recoverSession()", self.javascript)
        self.assertIn("if (event.code === 4404)", self.javascript)
        self.assertIn("recoverSession();", self.javascript)
        self.assertIn("forgetSessionIdentity();", self.javascript)
        self.assertIn("state.reconnectAttempts > 3", self.javascript)
        self.assertNotIn(
            "if (state.reconnectAttempts >= 5)",
            self.javascript,
        )
        self.assertIn("refreshProviderStatus();", self.javascript)
        self.assertIn("refreshWebSearchStatus();", self.javascript)

    def test_plain_general_reply_skips_delivery_chrome(self) -> None:
        self.assertIn("function isPlainGeneralReply(payload)", self.javascript)
        self.assertIn(
            "const plainGeneral = isPlainGeneralReply(payload);",
            self.javascript,
        )
        self.assertIn("if (!plainGeneral && payload.delivery)", self.javascript)
        self.assertIn("renderRestoredGeneralReply", self.javascript)

    def test_saved_location_metadata_survives_browser_round_trip(self) -> None:
        self.assertIn(
            "displayAddress: payload.location.display_address || \"\"",
            self.javascript,
        )
        self.assertIn(
            "locationPayload.display_address = position.displayAddress;",
            self.javascript,
        )
        self.assertIn(
            "locationPayload.address_source = position.addressSource;",
            self.javascript,
        )
        self.assertIn(
            "locationPayload.address_level = position.addressLevel;",
            self.javascript,
        )

    def test_free_input_failure_actions_and_status_labels_are_visible(
        self,
    ) -> None:
        self.assertIn("function renderCorrectionActions()", self.javascript)
        for label in ("修改上一问", "重新回答", "不是这个意思"):
            self.assertIn(label, self.javascript)
        self.assertIn("function deliveryStatusLabel(delivery)", self.javascript)
        for label in ("需要补充信息", "无法核验", "未执行", "已停止"):
            self.assertIn(label, self.javascript)
        self.assertIn('return "本地降级";', self.javascript)
        self.assertIn("COLLECTING", self.javascript)
        self.assertIn("NEEDS_EVIDENCE", self.javascript)
        mobile_text = (
            WEB_ROOT.parents[1]
            / "mobile"
            / "entry"
            / "src"
            / "main"
            / "ets"
            / "pages"
            / "Index.ets"
        ).read_text(encoding="utf-8")
        for label in ("修改上一问", "重新回答", "不是这个意思"):
            self.assertIn(label, mobile_text)
        self.assertIn("联网搜索 · 已开启", mobile_text)
        self.assertIn("联网搜索 · 已关闭", mobile_text)

    def test_required_local_media_is_packaged_and_referenced(self) -> None:
        media = WEB_ROOT / "media"
        for name in (
            "wuhan_hero_scene.svg",
            "knowledge_yangtze_bridges.jpg",
            "knowledge_jianghan_customs.jpg",
            "knowledge_yellow_crane.jpg",
            "knowledge_east_lake.jpg",
            "knowledge_hubei_museum.jpg",
            "knowledge_community_zhiminli.jpg",
            "knowledge_community_building.jpg",
        ):
            self.assertTrue((media / name).is_file(), name)
        for name in ("assistant_avatar.png", "assistant_avatar_cutout.png"):
            self.assertFalse((media / name).exists(), name)
            self.assertFalse(
                (
                    PROJECT_ROOT
                    / "mobile"
                    / "entry"
                    / "src"
                    / "main"
                    / "resources"
                    / "base"
                    / "media"
                    / name
                ).exists(),
                name,
            )
        web_text = (WEB_ROOT / "index.html").read_text(encoding="utf-8")
        self.assertNotIn("assistant_avatar", web_text)
        for name in (
            "knowledge_yangtze_bridges",
            "knowledge_jianghan_customs",
            "knowledge_yellow_crane",
            "knowledge_east_lake",
            "knowledge_hubei_museum",
            "knowledge_community_zhiminli",
            "knowledge_community_building",
        ):
            self.assertIn(name, self.javascript)

    def test_javascript_has_no_credential_literal_and_parses_with_node(self) -> None:
        self.assertNotRegex(self.javascript, r"\bsk-[A-Za-z0-9_-]{12,}\b")
        node = shutil.which("node")
        if node is None:
            self.skipTest("node is not installed")
        result = subprocess.run(
            [node, "--check", str(WEB_ROOT / "app.js")],
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
        self.assertEqual(
            result.returncode,
            0,
            result.stderr or result.stdout,
        )

    def test_css_contains_desktop_and_mobile_layout_contracts(self) -> None:
        self.assertIn(
            "width: min(2560px, calc(100% - 24px));",
            self.css,
        )
        self.assertNotIn("width: min(1120px", self.css)
        self.assertIn("@media (min-width: 1440px)", self.css)
        self.assertIn("@media (max-width: 720px)", self.css)
        self.assertIn(".conversation-viewport", self.css)
        self.assertIn("overflow-y: auto", self.css)
        self.assertIn(".settings-drawer", self.css)
        self.assertIn(".composer-shell", self.css)

    def test_capability_drawer_exposes_full_stack_and_boundaries(self) -> None:
        self.assertIn('id="capabilitiesButton"', self.html)
        self.assertIn('aria-controls="capabilitiesDrawer"', self.html)
        self.assertIn('id="capabilitiesDrawer"', self.html)
        self.assertIn('role="dialog"', self.html)
        self.assertIn("renderCapabilityStatuses", self.javascript)
        self.assertIn("function openCapabilities", self.javascript)
        self.assertIn("function closeCapabilities", self.javascript)
        self.assertIn('button.closest("#capabilitiesDrawer")', self.javascript)
        self.assertIn(".capability-chain", self.css)
        self.assertIn(".capability-state.is-ready", self.css)
        self.assertIn("currentWuhanTime", self.javascript)
        self.assertIn("state.lastTurnTime = currentWuhanTime();", self.javascript)
        self.assertIn("capabilityTimeStatus", self.javascript)

        for marker in (
            "武汉讲解",
            "社区与赛事",
            "动态路线",
            "天气重排",
            "城市接待",
            "对话与现场",
            "判断、执行与审计",
            "本机数据与工具",
            "输入与现场",
            "本地任务内核",
            "判断与规划",
            "模型适配器",
            "工具与外部数据",
            "审计与交付",
            "后台定位",
            "英文离线语音识别",
            "自动下单/支付/叫车",
            "完整能力清单",
            "每轮实时时间",
            "消息发送时间",
            "仅手机",
            "仅电脑",
        ):
            self.assertIn(marker, self.html)

    def test_message_timestamps_are_separate_lines_on_both_surfaces(self) -> None:
        self.assertIn("function messageTimeLabel", self.javascript)
        self.assertIn("user-message-stack", self.javascript)
        self.assertIn("messageTimeLabel(event?.occurred_at)", self.javascript)
        self.assertIn("messageTimeLabel(delivery.updated_at)", self.javascript)
        self.assertIn(".message-time", self.css)
        self.assertIn(".user-message-stack", self.css)
        self.assertIn(".assistant-stack > .message-time", self.css)

        mobile_text = (
            WEB_ROOT.parents[1]
            / "mobile"
            / "entry"
            / "src"
            / "main"
            / "ets"
            / "pages"
            / "Index.ets"
        ).read_text(encoding="utf-8")
        self.assertIn("formatConversationMessageTime", mobile_text)
        self.assertIn("this.messageTimeText(item.createdAt)", mobile_text)
        self.assertIn("Text(this.messageTimeText(item.createdAt))", mobile_text)

    def test_capability_catalog_is_valid_and_reflected_on_both_surfaces(self) -> None:
        project_root = WEB_ROOT.parents[1]
        catalog = json.loads(
            (project_root / "runtime" / "data" / "capability_catalog_v2.json").read_text(
                encoding="utf-8"
            )
        )
        self.assertEqual(catalog["schema_version"], "2.0")
        allowed = {"ready", "conditional", "disabled"}
        entries = catalog["user_capabilities"] + catalog["toolchain"]
        self.assertEqual(len(catalog["user_capabilities"]), 30)
        self.assertEqual(len(catalog["toolchain"]), 6)
        self.assertEqual(
            {entry["status"] for entry in entries} - allowed,
            set(),
        )

        mobile_text = (
            project_root
            / "mobile"
            / "entry"
            / "src"
            / "main"
            / "ets"
            / "pages"
            / "Index.ets"
        ).read_text(encoding="utf-8")
        user_ids = {entry["id"] for entry in catalog["user_capabilities"]}
        scoped_ids = [
            entry_id
            for ids in catalog["platform_scope"].values()
            for entry_id in ids
        ]
        self.assertEqual(len(scoped_ids), len(set(scoped_ids)))
        self.assertEqual(set(scoped_ids), user_ids)
        for entry in catalog["user_capabilities"]:
            self.assertIn(entry["name_zh"], mobile_text)
            self.assertIn(entry["name_zh"], self.html)
        for entry in catalog["toolchain"]:
            self.assertIn(entry["name_zh"], mobile_text)
            self.assertIn(entry["name_zh"], self.html)
        for marker in catalog["disabled_capabilities"]:
            self.assertIn(marker, mobile_text)
            self.assertIn(marker, self.html)


if __name__ == "__main__":
    unittest.main()
