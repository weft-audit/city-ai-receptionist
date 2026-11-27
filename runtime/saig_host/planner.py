from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any


class RoutePlanner:
    def __init__(
        self,
        plan_path: Path,
        *,
        route_seeds_path: Path | None = None,
    ) -> None:
        self.data = json.loads(plan_path.read_text(encoding="utf-8"))
        self.route_seeds: dict[str, dict[str, Any]] = {}
        if route_seeds_path is not None:
            payload = json.loads(route_seeds_path.read_text(encoding="utf-8"))
            self.route_seeds = {
                str(seed.get("id")): seed
                for seed in payload.get("route_seeds", [])
                if isinstance(seed, dict) and seed.get("id")
            }
        self.route_seeds_path = route_seeds_path

    def build(
        self,
        minutes: int,
        query: str = "",
        *,
        route_id: str | None = None,
        origin: str | None = None,
        constraints: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        safe_minutes = max(30, min(minutes, 480))
        seed = self.route_seeds.get(route_id) if route_id else None
        if seed is None:
            seed = self._select_seed(query)
        if seed is not None:
            route = self._build_seed_route(
                seed,
                safe_minutes,
                origin=origin,
                query=query,
            )
        else:
            route = self._build_demo_route(safe_minutes, origin=origin)
        return self._apply_user_constraints(route, constraints or {})

    def _apply_user_constraints(
        self,
        route: dict[str, Any],
        constraints: dict[str, Any],
    ) -> dict[str, Any]:
        adjusted = json.loads(json.dumps(route, ensure_ascii=False))
        stops = adjusted.get("stops") or []
        attractions = [
            stop
            for stop in stops
            if isinstance(stop, dict)
            and "返程" not in str(stop.get("name", ""))
        ]
        return_stops = [
            stop
            for stop in stops
            if isinstance(stop, dict)
            and "返程" in str(stop.get("name", ""))
        ]
        adaptations: list[str] = []
        max_attractions: int | None = None
        if constraints.get("low_walking"):
            max_attractions = 2
            adaptations.append("减少步行点位，优先保留核心停留")
        elif constraints.get("has_elderly") or constraints.get("has_child"):
            max_attractions = 3
            adaptations.append(
                "同行有老人或儿童，缩短连续游览段，为休息留出余量"
            )
        if max_attractions is not None and len(attractions) > max_attractions:
            attractions = attractions[:max_attractions]
            adjustments = [
                "天气变化时优先切换到室内或短时停留点"
            ] if constraints.get("weather_sensitive") else []
            adjustments = list(
                dict.fromkeys([*adaptations, *adjustments])
            )
            adjusted["stops"] = [*attractions, *return_stops]
            adjusted["estimated_total_minutes"] = sum(
                int(stop.get("duration_minutes", 0))
                for stop in adjusted["stops"]
                if isinstance(stop, dict)
            )
            adjusted["adaptation"] = adjustments
        elif adaptations:
            adjusted["adaptation"] = adaptations

        if constraints.get("avoid_queue"):
            for stop in adjusted.get("stops") or []:
                if not isinstance(stop, dict):
                    continue
                note = str(stop.get("note") or "").strip()
                stop["note"] = (
                    f"{note}；该点不承诺无需排队" if note else
                    "该点不承诺无需排队"
                )
            adjusted.setdefault("adaptation", []).append(
                "避开热门排队时段，但不承诺现场无需排队"
            )
        if constraints.get("weather_sensitive"):
            adjusted.setdefault("adaptation", []).append(
                "遇到降雨时优先选择室内或短时停留点"
            )
        adjusted["constraints"] = dict(constraints)
        return adjusted

    def _select_seed(self, query: str) -> dict[str, Any] | None:
        if not self.route_seeds:
            return None
        text = query.strip()
        if re.search(r"散步|江边|江滩|不想跨江|不跨江", text):
            seed = self.route_seeds.get("hankou_citywalk")
            if seed is not None:
                return seed
        matchers: list[tuple[str, str]] = [
            (r"下雨|雨天|降雨|室内|少淋雨|避雨", "technology_study"),
            (r"东湖|绿道|磨山|凌波门|湖边", "east_lake"),
            (r"黄鹤楼|长江大桥|一桥两山|龟山|晴川阁|跨江|江汉揽胜", "river_and_towers"),
            (r"博物馆|武汉大学|楚河汉街|荆楚|文脉", "jingchu_culture"),
            (r"木兰|乡村|亲子|家庭|近郊", "rural_leisure"),
            (r"科技馆|建筑科技馆|光谷空轨|科技研学", "technology_study"),
            (r"欢乐谷|乐园|梦时代|动物园|潮玩", "play_parks"),
            (r"樱花|荷花|梅花|赏花|花海", "seasonal_flowers"),
            (r"革命|辛亥|八七会议|八路军|二七|红色", "red_heritage"),
            (r"老汉口|江汉关|江汉路|黎黄陂路|巴公房子|智民里", "hankou_citywalk"),
        ]
        best_seed = None
        best_score = 0
        for pattern, seed_id in matchers:
            score = len(re.findall(pattern, text, re.IGNORECASE))
            if score <= best_score:
                continue
            seed = self.route_seeds.get(seed_id)
            if seed is not None:
                best_seed = seed
                best_score = score
        return best_seed

    def _build_demo_route(
        self,
        safe_minutes: int,
        *,
        origin: str | None = None,
    ) -> dict[str, Any]:
        variants = sorted(
            self.data["variants"],
            key=lambda variant: int(variant["max_minutes"]),
            reverse=True,
        )
        selected = variants[-1]
        for variant in variants:
            if safe_minutes <= int(variant["max_minutes"]):
                selected = variant
        stops = [dict(stop) for stop in selected["stops"]]
        estimated_total = sum(int(stop["duration_minutes"]) for stop in stops)
        if estimated_total > safe_minutes:
            kept: list[dict[str, Any]] = []
            running = 0
            for stop in stops:
                duration = int(stop["duration_minutes"])
                if running + duration > safe_minutes:
                    continue
                kept.append(stop)
                running += duration
            stops = kept
            estimated_total = running
        return {
            "route_id": self.data["route_id"],
            "title": self.data["title"],
            "status": "CANDIDATE",
            "estimated_total_minutes": estimated_total,
            "available_minutes": safe_minutes,
            "origin": origin or self.data["origin"],
            "stops": stops,
            "source_pages": self.data["source_pages"],
            "source_file": "2026武汉旅游产品手册.pdf",
            "truth_boundary": (
                "CURATED_DEMO_ESTIMATE; 开放时间、天气、交通和客流必须出发前重新核验"
            ),
        }

    def _build_seed_route(
        self,
        seed: dict[str, Any],
        safe_minutes: int,
        *,
        origin: str | None = None,
        query: str = "",
    ) -> dict[str, Any]:
        names = [
            str(name).strip()
            for name in seed.get("stops", [])
            if str(name).strip()
        ]
        seasonal = seed.get("stops_by_season")
        if not names and isinstance(seasonal, dict):
            names = [
                str(name).strip()
                for name in (seasonal.get("spring") or [])
                if str(name).strip()
            ]
        if not names:
            return self._build_demo_route(safe_minutes, origin=origin)
        anchor_tokens = [
            token
            for token in (
                "黄鹤楼",
                "长江大桥",
                "江汉关",
                "汉口江滩",
                "东湖",
                "黎黄陂路",
                "巴公房子",
                "湖北省博物馆",
                "武汉大学",
                "楚河汉街",
                "龟山",
                "晴川阁",
            )
            if token in query
        ]
        anchor_tokens.sort(key=query.find)
        if anchor_tokens:
            anchored: list[str] = []
            for token in anchor_tokens:
                anchored.extend(
                    name
                    for name in names
                    if token in name and name not in anchored
                )
            names = list(dict.fromkeys([*anchored, *names]))
        if re.search(r"江边|江滩|散步|走走|夜游|不想跨江", query):
            preferred = []
            for token in ("江滩", "新天地", "夜游", "江汉关", "黎黄陂路"):
                preferred.extend(
                    name for name in names if token in name and name not in preferred
                )
            names = list(dict.fromkeys([*preferred, *names]))

        if safe_minutes <= 60:
            stop_count = min(2, len(names))
        elif safe_minutes <= 90:
            stop_count = min(4, len(names))
        elif safe_minutes <= 120:
            stop_count = min(5, len(names))
        else:
            stop_count = min(6, len(names))
        selected_names = names[:stop_count]
        return_minutes = min(15, max(5, safe_minutes // 10))
        budget = max(10, safe_minutes - return_minutes)
        per_stop = max(8, budget // (len(selected_names) + 1))
        stops = [
            {
                "name": name,
                "duration_minutes": per_stop,
                "priority": 1,
                "note": "候选停留时间，不含精确交通与排队时间",
            }
            for name in selected_names
        ]
        stops.append(
            {
                "name": "预留返程与机动时间",
                "duration_minutes": return_minutes,
                "priority": 1,
                "note": "根据当前位置和交通状态调整",
            }
        )
        estimated_total = sum(int(stop["duration_minutes"]) for stop in stops)
        if estimated_total > safe_minutes:
            stops = stops[:-1]
            estimated_total = sum(int(stop["duration_minutes"]) for stop in stops)
        return {
            "route_id": str(seed["id"]),
            "title": f"武汉路线：{seed.get('title', '城市候选')}",
            "status": "CANDIDATE",
            "estimated_total_minutes": estimated_total,
            "available_minutes": safe_minutes,
            "origin": origin or "当前位置",
            "stops": stops,
            "source_pages": seed.get("pdf_pages", []),
            "source_file": "2026武汉旅游产品手册.pdf",
            "truth_boundary": (
                "CURATED_ROUTE_CANDIDATE; 交通、开放时间、天气、预约和客流需当天核验"
            ),
        }
