from __future__ import annotations

import unittest

from runtime.saig_host.runtime_config import (
    is_loopback_host,
    resolve_runtime_config,
)


class RuntimeConfigTests(unittest.TestCase):
    def test_default_is_loopback_only(self) -> None:
        config = resolve_runtime_config({})
        self.assertEqual(config.host, "127.0.0.1")
        self.assertEqual(config.port, 8766)

    def test_loopback_variants_are_allowed(self) -> None:
        for host in ("127.0.0.1", "localhost", "::1", "127.0.0.2"):
            self.assertTrue(is_loopback_host(host))
            self.assertEqual(
                resolve_runtime_config({"SAIG_HOST": host}).host,
                host,
            )

    def test_non_loopback_binding_is_rejected(self) -> None:
        for host in ("0.0.0.0", "192.168.1.10", "example.com"):
            with self.assertRaises(ValueError):
                resolve_runtime_config({"SAIG_HOST": host})

    def test_invalid_port_is_rejected(self) -> None:
        for port in ("0", "65536", "abc"):
            with self.assertRaises(ValueError):
                resolve_runtime_config({"SAIG_PORT": port})


if __name__ == "__main__":
    unittest.main()
