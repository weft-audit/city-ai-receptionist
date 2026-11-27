from __future__ import annotations

from dataclasses import dataclass
from uuid import uuid4

from .deep_links import DEFAULT_MAP_CITY, build_amap_destination_links


@dataclass
class ActionGateway:
    adapter: str = "AMAP_URI_SEARCH_V1"
    city: str = DEFAULT_MAP_CITY

    def propose_ride(self, destination: str) -> dict:
        links = build_amap_destination_links(destination, city=self.city)
        return {
            "action_id": f"act-{uuid4().hex[:16]}",
            "kind": "EXTERNAL_SIDE_EFFECT",
            "action": "OPEN_MAP_DESTINATION",
            "risk": "HIGH",
            "destination": destination,
            "adapter": self.adapter,
            "requires_confirmation": True,
            "status": "PROPOSED",
            "available_link_count": len(links),
            "preview": (
                f"准备打开高德地图并搜索“{destination}”；"
                "是否继续打车由你在第三方应用中确认，当前不会下单或付款。"
            ),
        }

    def execute(self, action: dict, *, confirmed: bool) -> dict:
        if not confirmed:
            return {
                "action_id": action["action_id"],
                "status": "CANCELLED",
                "adapter": self.adapter,
                "message": "用户未确认，动作未执行。",
            }
        links = build_amap_destination_links(
            str(action["destination"]),
            city=self.city,
        )
        return {
            "action_id": action["action_id"],
            "status": "PREPARED",
            "adapter": self.adapter,
            "message": (
                "已准备目的地地图入口；尚未打开第三方打车、未下单，"
                "未产生付款或订单。"
            ),
            "external_links": links,
            "truth_boundary": (
                "Host 只提供公开地图搜索/回退链接；第三方页面中的叫车、"
                "价格、支付和订单状态由用户确认，Host 不代操作。"
            ),
            "order_started": False,
        }

