from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

from runtime.saig_host.state_lock import StateDirectoryLock


class StateDirectoryLockTests(unittest.TestCase):
    def test_independent_process_fails_closed(self) -> None:
        project_root = Path(__file__).resolve().parents[2]
        with tempfile.TemporaryDirectory() as directory:
            state_dir = Path(directory) / "shared-state"
            marker = Path(directory) / "ready"
            script = (
                "import sys\n"
                "from pathlib import Path\n"
                "from runtime.saig_host.state_lock import StateDirectoryLock\n"
                "lock = StateDirectoryLock(Path(sys.argv[1]))\n"
                "lock.acquire()\n"
                "Path(sys.argv[2]).write_text('ready', encoding='utf-8')\n"
                "sys.stdin.read(1)\n"
                "lock.release()\n"
            )
            environment = dict(os.environ)
            environment["PYTHONPATH"] = os.pathsep.join(
                part
                for part in (
                    str(project_root),
                    environment.get("PYTHONPATH", ""),
                )
                if part
            )
            process = subprocess.Popen(
                [
                    sys.executable,
                    "-B",
                    "-c",
                    script,
                    str(state_dir),
                    str(marker),
                ],
                cwd=project_root,
                env=environment,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            try:
                deadline = time.monotonic() + 5.0
                while (
                    not marker.exists()
                    and process.poll() is None
                    and time.monotonic() < deadline
                ):
                    time.sleep(0.02)
                self.assertTrue(marker.exists(), "subprocess did not acquire lock")

                contender = StateDirectoryLock(state_dir)
                with self.assertRaisesRegex(
                    RuntimeError,
                    "STATE_DIRECTORY_IN_USE",
                ):
                    contender.acquire()
            finally:
                if process.poll() is None:
                    assert process.stdin is not None
                    process.stdin.write("x")
                    process.stdin.flush()
                try:
                    _stdout, stderr = process.communicate(timeout=5)
                except subprocess.TimeoutExpired:
                    process.terminate()
                    _stdout, stderr = process.communicate(timeout=5)
            self.assertEqual(process.returncode, 0, stderr)


if __name__ == "__main__":
    unittest.main()
