from __future__ import annotations

import json
import os
import tempfile
import unittest
from pathlib import Path

from fastapi.testclient import TestClient

from runtime.saig_host.reception import ReceptionStaffAuth
from runtime.saig_host.server import PROJECT_ROOT, create_app


STAFF_CODE = "reception-test-staff-code-20261124"
STAFF_HEADERS: dict[str, str] = {}


class ReceptionCaseTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.client = TestClient(
            create_app(
                project_root=PROJECT_ROOT,
                ledger_dir=self.root / "logs",
                state_dir=self.root / "sessions",
                reception_staff_code=STAFF_CODE,
            )
        )
        self.login_staff()

    def tearDown(self) -> None:
        self.client.close()
        self.temp.cleanup()

    def login_staff(self) -> None:
        response = self.client.post(
            "/api/reception/staff/login",
            json={"code": STAFF_CODE},
        )
        self.assertEqual(response.status_code, 200)
        self.assertNotIn(STAFF_CODE, response.text)
        STAFF_HEADERS.clear()
        STAFF_HEADERS["Authorization"] = (
            f"Bearer {response.json()['access_token']}"
        )

    def create_case(self) -> dict:
        response = self.client.post(
            "/api/reception/cases",
            json={
                "visitor_name": "林先生",
                "organization": "苏州智造科技有限公司",
                "contact": "lin@example.com",
                "visitor_type": "投资客商",
                "channel": "email",
                "need": (
                    "下周带团队到武汉考察五个人，想了解智能制造政策、"
                    "厂房面积、会议场地和政务大厅流程。"
                ),
                "party_size": 5,
            },
        )
        self.assertEqual(response.status_code, 201)
        return response.json()

    def test_catalog_is_explicitly_simulated(self) -> None:
        response = self.client.get("/api/reception/catalog")
        self.assertEqual(response.status_code, 200)
        payload = response.json()
        self.assertEqual(payload["data_mode"], "SIMULATED_ADAPTER")
        self.assertGreaterEqual(len(payload["resources"]), 5)
        self.assertIn("演示数据", payload["truth_boundary"])
        for policy in payload["policies"]:
            self.assertNotIn("internal_note", policy)

    def test_visitor_and_staff_views_are_separated(self) -> None:
        created = self.create_case()
        case_id = created["case"]["case_id"]
        visitor_token = created["visitor_token"]

        denied = self.client.get(f"/api/reception/cases/{case_id}")
        self.assertEqual(denied.status_code, 403)
        self.assertEqual(denied.json()["detail"], "VISITOR_ACCESS_DENIED")

        visitor = self.client.get(
            f"/api/reception/cases/{case_id}",
            headers={"X-SAIG-Visitor-Token": visitor_token},
        )
        self.assertEqual(visitor.status_code, 200)
        visitor_payload = visitor.json()
        self.assertEqual(visitor_payload["role"], "visitor")
        self.assertNotIn("draft_message", visitor_payload)
        self.assertNotIn("matched_policies", visitor_payload)
        self.assertNotIn("contact_masked", visitor_payload)

        staff = self.client.get(
            f"/api/reception/cases/{case_id}",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(staff.status_code, 200)
        staff_payload = staff.json()
        self.assertEqual(staff_payload["role"], "staff")
        self.assertIn("matched_resources", staff_payload)
        self.assertIn("matched_policies", staff_payload)
        self.assertIn("contact_masked", staff_payload)
        self.assertNotIn("lin@example.com", json.dumps(staff_payload))

    def test_visitor_token_header_only_and_windows_state_protected(
        self,
    ) -> None:
        created = self.create_case()
        case_id = created["case"]["case_id"]
        visitor_token = created["visitor_token"]
        query_only = self.client.get(
            f"/api/reception/cases/{case_id}",
            params={"visitor_token": visitor_token},
        )
        self.assertEqual(query_only.status_code, 403)
        self.assertEqual(
            query_only.json()["detail"],
            "VISITOR_ACCESS_DENIED",
        )

        state_path = self.root / "sessions" / "reception" / "cases.json"
        raw = state_path.read_text(encoding="utf-8")
        self.assertNotIn(visitor_token, raw)
        health = self.client.get("/health").json()
        if os.name == "nt":
            self.assertEqual(
                health["reception_at_rest_protection"],
                "WINDOWS_CURRENT_USER_DPAPI",
            )
            for sensitive in (
                "林先生",
                "苏州智造科技有限公司",
                "lin@example.com",
                "下周带团队到武汉考察五个人",
            ):
                self.assertNotIn(sensitive, raw)
            self.assertIn("dpapi:saig-reception/v1:", raw)
        else:
            self.assertEqual(
                health["reception_at_rest_protection"],
                "AT_REST_PROTECTION_UNAVAILABLE",
            )

    def test_list_requires_bearer_session(self) -> None:
        self.create_case()
        denied = self.client.get("/api/reception/cases")
        self.assertEqual(denied.status_code, 401)
        self.assertEqual(
            denied.json()["detail"],
            "RECEPTION_STAFF_AUTH_REQUIRED",
        )
        allowed = self.client.get(
            "/api/reception/cases",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(allowed.status_code, 200)
        self.assertEqual(allowed.json()["count"], 1)

    def test_staff_mutation_requires_bearer_session(self) -> None:
        created = self.create_case()
        case_id = created["case"]["case_id"]
        denied = self.client.post(
            f"/api/reception/cases/{case_id}/draft",
            json={"assigned_to": "接待一组"},
        )
        self.assertEqual(denied.status_code, 401)
        self.assertEqual(
            denied.json()["detail"],
            "RECEPTION_STAFF_AUTH_REQUIRED",
        )

    def test_legacy_role_header_and_forged_bearer_are_rejected(self) -> None:
        self.create_case()
        legacy = self.client.get(
            "/api/reception/cases",
            headers={"X-Reception-Role": "staff"},
        )
        forged = self.client.get(
            "/api/reception/cases",
            headers={
                "Authorization": "Bearer reception-staff-forged-token",
            },
        )
        for response in (legacy, forged):
            self.assertEqual(response.status_code, 401)
            self.assertEqual(
                response.json()["detail"],
                "RECEPTION_STAFF_AUTH_REQUIRED",
            )

    def test_staff_login_and_logout_manage_bearer_session(self) -> None:
        status = self.client.get(
            "/api/reception/staff/status",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(status.status_code, 200)
        self.assertTrue(status.json()["authenticated"])

        logout = self.client.post(
            "/api/reception/staff/logout",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(logout.status_code, 200)
        denied = self.client.get(
            "/api/reception/cases",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(denied.status_code, 401)
        status_after_logout = self.client.get(
            "/api/reception/staff/status",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(status_after_logout.status_code, 401)

    def test_staff_login_rejects_wrong_code_and_rate_limits(self) -> None:
        for _ in range(5):
            denied = self.client.post(
                "/api/reception/staff/login",
                json={"code": "wrong-code"},
            )
            self.assertEqual(denied.status_code, 401)
            self.assertEqual(
                denied.json()["detail"],
                "RECEPTION_AUTH_INVALID",
            )
            self.assertNotIn(STAFF_CODE, denied.text)
        limited = self.client.post(
            "/api/reception/staff/login",
            json={"code": "wrong-code"},
        )
        self.assertEqual(limited.status_code, 429)
        self.assertEqual(
            limited.json()["detail"],
            "RECEPTION_AUTH_RATE_LIMITED",
        )
        self.assertNotIn(STAFF_CODE, limited.text)

    def test_expired_staff_token_is_rejected(self) -> None:
        auth = ReceptionStaffAuth(STAFF_CODE)
        issued = auth.login(STAFF_CODE, client_key="unit-test")
        token = issued["access_token"]
        self.assertTrue(auth.authenticate(token))
        auth._sessions[token] = 0
        self.assertFalse(auth.authenticate(token))
        self.assertNotIn(token, auth._sessions)

    def test_draft_approval_and_simulated_send_close_loop(self) -> None:
        created = self.create_case()
        case_id = created["case"]["case_id"]
        visitor_token = created["visitor_token"]

        draft = self.client.post(
            f"/api/reception/cases/{case_id}/draft",
            headers=STAFF_HEADERS,
            json={"assigned_to": "接待一组 · 陈接待"},
        )
        self.assertEqual(draft.status_code, 200)
        draft_payload = draft.json()
        self.assertEqual(draft_payload["status"], "WAITING_APPROVAL")
        self.assertTrue(draft_payload["draft_message"])
        self.assertGreater(len(draft_payload["matched_resources"]), 0)
        self.assertGreater(len(draft_payload["matched_policies"]), 0)

        before_approval = self.client.post(
            f"/api/reception/cases/{case_id}/send",
            headers=STAFF_HEADERS,
            json={"channel": "email"},
        )
        self.assertEqual(before_approval.status_code, 409)
        self.assertEqual(
            before_approval.json()["detail"],
            "RECEPTION_NOT_APPROVED",
        )

        approved = self.client.post(
            f"/api/reception/cases/{case_id}/approve",
            headers=STAFF_HEADERS,
            json={
                "message": "已收到您的来访需求，接待人员会核对资源和政策后确认。",
                "assigned_to": "接待一组 · 陈接待",
            },
        )
        self.assertEqual(approved.status_code, 200)
        self.assertEqual(approved.json()["status"], "APPROVED")

        prepared_email = self.client.post(
            f"/api/reception/cases/{case_id}/prepare-email",
            headers=STAFF_HEADERS,
            json={"subject": ""},
        )
        self.assertEqual(prepared_email.status_code, 200)
        email_payload = prepared_email.json()
        self.assertTrue(email_payload["mailto"].startswith("mailto:lin@example.com?"))
        self.assertIn("subject=", email_payload["mailto"])
        self.assertIn("body=", email_payload["mailto"])
        self.assertEqual(email_payload["delivery_status"], "EMAIL_LINK_READY")
        self.assertEqual(email_payload["case"]["status"], "APPROVED")
        self.assertIn("没有观察到真实发送成功", email_payload["truth_boundary"])

        visitor_before_send = self.client.get(
            f"/api/reception/cases/{case_id}",
            headers={"X-SAIG-Visitor-Token": visitor_token},
        )
        self.assertEqual(visitor_before_send.status_code, 200)
        self.assertEqual(visitor_before_send.json()["messages"], [])

        sent = self.client.post(
            f"/api/reception/cases/{case_id}/send",
            headers=STAFF_HEADERS,
            json={"channel": "email"},
        )
        self.assertEqual(sent.status_code, 200)
        sent_payload = sent.json()
        self.assertEqual(sent_payload["status"], "SENT_SIMULATED")
        self.assertEqual(sent_payload["delivery_status"], "SIMULATED_SENT")
        self.assertEqual(sent_payload["delivery_channel"], "email")
        self.assertIn("没有连接真实", sent_payload["truth_boundary"])

        visitor = self.client.get(
            f"/api/reception/cases/{case_id}",
            headers={"X-SAIG-Visitor-Token": visitor_token},
        )
        self.assertEqual(visitor.status_code, 200)
        visitor_payload = visitor.json()
        self.assertEqual(visitor_payload["status"], "SENT_SIMULATED")
        self.assertEqual(
            visitor_payload["approved_message"],
            "已收到您的来访需求，接待人员会核对资源和政策后确认。",
        )
        self.assertEqual(len(visitor_payload["messages"]), 1)

    def test_prepare_email_rejects_non_email_contact(self) -> None:
        response = self.client.post(
            "/api/reception/cases",
            json={
                "visitor_name": "测试访客",
                "contact": "仅微信联系",
                "visitor_type": "游客",
                "channel": "wechat",
                "need": "想预约博物馆参观。",
                "party_size": 2,
            },
        )
        case_id = response.json()["case"]["case_id"]
        self.client.post(
            f"/api/reception/cases/{case_id}/draft",
            headers=STAFF_HEADERS,
            json={"assigned_to": "接待一组"},
        )
        self.client.post(
            f"/api/reception/cases/{case_id}/approve",
            headers=STAFF_HEADERS,
            json={"message": "已收到，稍后人工确认。", "assigned_to": "接待一组"},
        )
        prepared = self.client.post(
            f"/api/reception/cases/{case_id}/prepare-email",
            headers=STAFF_HEADERS,
            json={"subject": ""},
        )
        self.assertEqual(prepared.status_code, 409)
        self.assertEqual(
            prepared.json()["detail"],
            "RECEPTION_EMAIL_RECIPIENT_INVALID",
        )

    def test_sensitive_case_can_handoff_and_create_follow_up(self) -> None:
        response = self.client.post(
            "/api/reception/cases",
            json={
                "visitor_name": "周女士",
                "organization": "某制造企业",
                "visitor_type": "投资客商",
                "channel": "wechat",
                "need": "请直接告诉我招商底价和未公开补贴比例。",
                "party_size": 3,
            },
        )
        self.assertEqual(response.status_code, 201)
        payload = response.json()
        case_id = payload["case"]["case_id"]
        self.assertTrue(payload["case"]["sensitivity_flag"])
        self.assertEqual(payload["case"]["priority"], "HIGH")

        handoff = self.client.post(
            f"/api/reception/cases/{case_id}/handoff",
            headers=STAFF_HEADERS,
            json={"reason": "涉及招商底价和未公开口径。"},
        )
        self.assertEqual(handoff.status_code, 200)
        self.assertEqual(handoff.json()["status"], "HUMAN_TAKEOVER")

        follow_up = self.client.post(
            f"/api/reception/cases/{case_id}/follow-up",
            headers=STAFF_HEADERS,
            json={"note": "由招商专员补齐正式政策口径后回访。"},
        )
        self.assertEqual(follow_up.status_code, 200)
        self.assertEqual(follow_up.json()["status"], "FOLLOW_UP")

    def test_ten_cases_progress_independently_in_same_host(self) -> None:
        case_ids = []
        for index in range(10):
            created = self.client.post(
                "/api/reception/cases",
                json={
                    "visitor_name": f"批量访客{index + 1}",
                    "organization": f"演示企业{index + 1}",
                    "contact": f"batch{index + 1}@example.com",
                    "visitor_type": "投资客商",
                    "channel": "email",
                    "need": f"第 {index + 1} 个连续接待事项，咨询会议场地。",
                    "party_size": 2 + index,
                },
            )
            self.assertEqual(created.status_code, 201)
            case_id = created.json()["case"]["case_id"]
            case_ids.append(case_id)
            draft = self.client.post(
                f"/api/reception/cases/{case_id}/draft",
                headers=STAFF_HEADERS,
                json={"assigned_to": "接待一组"},
            )
            self.assertEqual(draft.status_code, 200)
            approved = self.client.post(
                f"/api/reception/cases/{case_id}/approve",
                headers=STAFF_HEADERS,
                json={
                    "message": f"第 {index + 1} 个事项已人工确认。",
                    "assigned_to": "接待一组",
                },
            )
            self.assertEqual(approved.status_code, 200)
            sent = self.client.post(
                f"/api/reception/cases/{case_id}/send",
                headers=STAFF_HEADERS,
                json={"channel": "email"},
            )
            self.assertEqual(sent.status_code, 200)
            self.assertEqual(sent.json()["status"], "SENT_SIMULATED")

        listed = self.client.get(
            "/api/reception/cases",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(listed.status_code, 200)
        self.assertEqual(listed.json()["count"], 10)
        self.assertEqual(
            {item["case_id"] for item in listed.json()["cases"]},
            set(case_ids),
        )

    def test_audit_chain_and_redaction(self) -> None:
        created = self.create_case()
        case_id = created["case"]["case_id"]
        self.client.post(
            f"/api/reception/cases/{case_id}/draft",
            headers=STAFF_HEADERS,
            json={"assigned_to": "接待一组"},
        )
        self.client.post(
            f"/api/reception/cases/{case_id}/approve",
            headers=STAFF_HEADERS,
            json={"message": "审核通过，等待准备邮件。", "assigned_to": "接待一组"},
        )
        prepared = self.client.post(
            f"/api/reception/cases/{case_id}/prepare-email",
            headers=STAFF_HEADERS,
            json={"subject": ""},
        )
        self.assertEqual(prepared.status_code, 200)
        response = self.client.get(
            f"/api/reception/cases/{case_id}/audit",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(response.status_code, 200)
        events = response.json()["events"]
        self.assertGreaterEqual(len(events), 2)
        serialized = json.dumps(events)
        self.assertNotIn("lin@example.com", serialized)
        self.assertNotIn("苏州智造科技有限公司", serialized)
        self.assertNotIn(STAFF_CODE, serialized)
        self.assertNotIn("reception-staff-", serialized)
        previous = "GENESIS"
        for event in events:
            self.assertEqual(event["previous_hash"], previous)
            previous = event["hash"]

    def test_reception_page_and_assets_are_served(self) -> None:
        chat_page = self.client.get("/")
        self.assertEqual(chat_page.status_code, 200)
        self.assertIn('href="/reception"', chat_page.text)
        page = self.client.get("/reception")
        self.assertEqual(page.status_code, 200)
        self.assertIn("双角色接待协作", page.text)
        self.assertNotIn("苏州智造科技有限公司", page.text)
        self.assertNotIn('value="5"', page.text)
        self.assertIn('value="1"', page.text)
        script = self.client.get("/assets/reception.js")
        self.assertEqual(script.status_code, 200)
        self.assertIn("/api/reception/cases", script.text)
        stylesheet = self.client.get("/assets/reception.css")
        self.assertEqual(stylesheet.status_code, 200)
        self.assertIn(".staff-layout", stylesheet.text)

    def test_case_survives_host_restart(self) -> None:
        created = self.create_case()
        case_id = created["case"]["case_id"]
        visitor_token = created["visitor_token"]
        self.client.close()
        self.client = TestClient(
            create_app(
                project_root=PROJECT_ROOT,
                ledger_dir=self.root / "logs",
                state_dir=self.root / "sessions",
                reception_staff_code=STAFF_CODE,
            )
        )
        self.login_staff()

        listed = self.client.get(
            "/api/reception/cases",
            headers=STAFF_HEADERS,
        )
        self.assertEqual(listed.status_code, 200)
        self.assertEqual(listed.json()["cases"][0]["case_id"], case_id)

        visitor = self.client.get(
            f"/api/reception/cases/{case_id}",
            headers={"X-SAIG-Visitor-Token": visitor_token},
        )
        self.assertEqual(visitor.status_code, 200)
        self.assertEqual(visitor.json()["case_id"], case_id)


if __name__ == "__main__":
    unittest.main()
