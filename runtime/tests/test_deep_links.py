from __future__ import annotations

import unittest
from urllib.parse import parse_qs, urlparse

from runtime.saig_host.action_gateway import ActionGateway
from runtime.saig_host.deep_links import build_amap_destination_links


class AmapDeepLinkTests(unittest.TestCase):
    def test_destination_is_prefilled_and_origin_coordinates_are_absent(self) -> None:
        links = build_amap_destination_links("江汉关")
        self.assertEqual(len(links), 3)
        app_link = next(link for link in links if link["kind"] == "MAP_SEARCH_APP")
        parsed = urlparse(app_link["url"])
        query = parse_qs(parsed.query)
        self.assertEqual(parsed.scheme, "https")
        self.assertEqual(parsed.netloc, "uri.amap.com")
        self.assertEqual(query["keyword"], ["江汉关"])
        self.assertEqual(query["city"], ["武汉"])
        self.assertEqual(query["view"], ["map"])
        self.assertEqual(query["callnative"], ["1"])
        self.assertNotIn("30.5928", app_link["url"])
        self.assertNotIn("114.3055", app_link["url"])
        self.assertFalse(app_link["order_started"])

    def test_invalid_destination_is_rejected(self) -> None:
        with self.assertRaises(ValueError):
            build_amap_destination_links("   ")
        with self.assertRaises(ValueError):
            build_amap_destination_links("江汉关\n伪造参数")


class ActionGatewayTests(unittest.TestCase):
    def test_proposal_requires_confirmation_and_has_no_link_yet(self) -> None:
        action = ActionGateway().propose_ride("江汉关")
        self.assertEqual(action["action"], "OPEN_MAP_DESTINATION")
        self.assertEqual(action["adapter"], "AMAP_URI_SEARCH_V1")
        self.assertTrue(action["requires_confirmation"])
        self.assertEqual(action["available_link_count"], 3)
        self.assertNotIn("external_links", action)

    def test_confirmed_receipt_has_links_but_no_order(self) -> None:
        gateway = ActionGateway()
        action = gateway.propose_ride("江汉关")
        receipt = gateway.execute(action, confirmed=True)
        self.assertEqual(receipt["status"], "PREPARED")
        self.assertFalse(receipt["order_started"])
        self.assertEqual(len(receipt["external_links"]), 3)
        self.assertTrue(
            all(not link["order_started"] for link in receipt["external_links"])
        )
        self.assertIn("未下单", receipt["message"])

    def test_unconfirmed_action_does_not_create_links(self) -> None:
        gateway = ActionGateway()
        receipt = gateway.execute(
            gateway.propose_ride("江汉关"),
            confirmed=False,
        )
        self.assertEqual(receipt["status"], "CANCELLED")
        self.assertNotIn("external_links", receipt)


if __name__ == "__main__":
    unittest.main()
