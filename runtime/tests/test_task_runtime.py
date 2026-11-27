from __future__ import annotations

import unittest

from runtime.saig_host.contracts import (
    CityOrderType,
    Freshness,
    TaskState,
    TaskStatus,
)
from runtime.saig_host.task_runtime import TaskRuntime


class TaskRuntimeTests(unittest.TestCase):
    def derive(
        self,
        text: str,
        intent: str,
        *,
        previous: TaskState | None = None,
        location: dict | None = None,
        freshness: Freshness = Freshness.UNKNOWN,
    ) -> TaskState:
        return TaskRuntime.derive(
            text=text,
            intent=intent,
            previous=previous,
            location=location,
            freshness=freshness,
        )

    def test_route_extracts_constraints_and_uses_fresh_location(self) -> None:
        task = self.derive(
            "一家五口，带老人和孩子，90分钟，人均100元，少走路，最后回智民里。",
            "route",
            location={"display_address": "武汉市江岸区"},
            freshness=Freshness.FRESH,
        )
        self.assertEqual(task.order_type, CityOrderType.SHORT_ROUTE)
        self.assertEqual(task.constraints["duration_minutes"], 90)
        self.assertEqual(task.constraints["party_size"], 5)
        self.assertEqual(task.constraints["budget_cny_per_person"], 100)
        self.assertEqual(task.constraints["area"], "智民里")
        self.assertTrue(task.constraints["has_elderly"])
        self.assertTrue(task.constraints["has_child"])
        self.assertTrue(task.constraints["low_walking"])
        self.assertTrue(task.constraints["using_live_location"])
        self.assertEqual(task.missing_info, [])

    def test_route_requests_one_minimal_missing_constraint(self) -> None:
        task = self.derive("帮我规划路线", "route")
        self.assertEqual(task.missing_info, ["time_budget", "start_location"])
        self.assertIn("哪个片区", TaskRuntime.clarification_prompt(task) or "")

    def test_full_day_and_half_day_have_distinct_budgets(self) -> None:
        full_day = self.derive("安排一天武汉路线", "route")
        half_day = self.derive("安排半天武汉路线", "route")
        self.assertEqual(full_day.constraints["duration_minutes"], 480)
        self.assertEqual(half_day.constraints["duration_minutes"], 180)

    def test_followup_keeps_task_id_and_reports_changes(self) -> None:
        first = self.derive(
            "规划90分钟老汉口路线",
            "route",
            location={"display_address": "武汉市江岸区"},
            freshness=Freshness.FRESH,
        )
        second = self.derive(
            "改成60分钟，少走路，避开排队",
            "route",
            previous=first,
            location={"display_address": "武汉市江岸区"},
            freshness=Freshness.FRESH,
        )
        self.assertEqual(second.task_id, first.task_id)
        self.assertEqual(second.revision, 2)
        self.assertEqual(second.constraints["duration_minutes"], 60)
        self.assertTrue(second.constraints["low_walking"])
        self.assertTrue(second.constraints["avoid_queue"])
        self.assertTrue(any("90" in item and "60" in item for item in second.change_summary))

    def test_five_order_families_have_distinct_contracts(self) -> None:
        cases = [
            ("介绍武汉两江三镇", "wuhan", CityOrderType.WUHAN_GUIDE),
            ("规划90分钟路线", "route", CityOrderType.SHORT_ROUTE),
            ("找附近吃饭", "local_places", CityOrderType.FOOD_LEISURE),
            ("介绍数命社区", "community", CityOrderType.COMMUNITY),
            ("解释SPU和SAIG", "spu_saig", CityOrderType.SPU_SAIG),
        ]
        for text, intent, expected in cases:
            with self.subTest(intent=intent):
                task = self.derive(text, intent)
                self.assertEqual(task.order_type, expected)
                self.assertTrue(task.allowed_actions)
                self.assertIn("代用户下单或付款", task.forbidden_actions)

    def test_status_update_preserves_delivery(self) -> None:
        task = self.derive("介绍武汉", "wuhan")
        delivery = {"title": "武汉讲解", "sources": []}
        completed = TaskRuntime.with_status(
            task,
            TaskStatus.COMPLETE,
            delivery=delivery,
        )
        self.assertEqual(completed.status, TaskStatus.COMPLETE)
        self.assertEqual(completed.delivery, delivery)


if __name__ == "__main__":
    unittest.main()
