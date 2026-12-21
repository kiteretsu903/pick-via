import os
import signal
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

import fixture


class FixtureCleanupTests(unittest.TestCase):
    def setUp(self):
        self.app = Path("/private/tmp/fixture-app/PickVia E2E.app")
        self.host_cmd = str((self.app / "Contents/MacOS/PickVia").resolve())
        self.helper_cmd = str((self.app / "Contents/MacOS/PickViaSettings").resolve())
        self.root_a = Path("/private/tmp/pickvia-e2e-policy-root-a")
        self.root_b = Path("/private/tmp/pickvia-e2e-policy-root-b")

    def _ps_command_line(self, cmd, root, policy_fixtures=1):
        return (
            f"{cmd} --ipc-stdio PICKVIA_E2E_SUPPORT_DIR={root} "
            f"PICKVIA_E2E_MANUAL_UI=1 PICKVIA_E2E_POLICY_FIXTURES={policy_fixtures}"
        )

    def test_stop_fixture_only_kills_owned_helper_and_leaves_unrelated_helper(self):
        # State evolves as PIDs exit after SIGTERM.
        alive = {101, 202, 303}

        def fake_check_output(cmd, text=True):
            if cmd == ["/bin/ps", "-Ao", "pid=,comm="]:
                rows = []
                if 101 in alive:
                    rows.append(f"101 {self.host_cmd}")
                if 202 in alive:
                    rows.append(f"202 {self.helper_cmd}")
                if 303 in alive:
                    rows.append(f"303 {self.helper_cmd}")
                return "\n".join(rows) + ("\n" if rows else "")
            if cmd[:3] == ["/bin/ps", "eww", "-p"]:
                pid = int(cmd[3])
                if pid not in alive:
                    raise subprocess.CalledProcessError(1, cmd)
                if pid == 101:
                    return self._ps_command_line(self.host_cmd, self.root_a)
                if pid == 202:
                    return self._ps_command_line(self.helper_cmd, self.root_a)
                if pid == 303:
                    return self._ps_command_line(self.helper_cmd, self.root_b)
            if cmd[:2] == ["/bin/ps", "-p"] and cmd[-2:] == ["-o", "comm="]:
                pid = int(cmd[2])
                if pid not in alive:
                    raise subprocess.CalledProcessError(1, cmd)
                return self.helper_cmd if pid in (202, 303) else self.host_cmd
            if cmd[:2] == ["/bin/ps", "-p"] and cmd[-2:] == ["-o", "ppid="]:
                pid = int(cmd[2])
                if pid not in alive:
                    raise subprocess.CalledProcessError(1, cmd)
                return "101\n" if pid == 202 else "999\n"
            raise AssertionError(f"Unexpected ps invocation: {cmd}")

        killed = []

        def fake_kill(pid, sig):
            killed.append((pid, sig))
            alive.discard(pid)

        with patch("fixture.subprocess.check_output", side_effect=fake_check_output), \
                patch("fixture.os.kill", side_effect=fake_kill), \
                patch("fixture.time.sleep"):
            fixture.stop_fixture(self.root_a, app=self.app)

        self.assertEqual(killed, [(101, signal.SIGTERM), (202, signal.SIGTERM)])
        self.assertEqual(alive, {303})

    def test_stop_fixture_orphan_cleanup_skips_unrelated_helper_when_host_absent(self):
        alive = {202, 303}

        def fake_check_output(cmd, text=True):
            if cmd == ["/bin/ps", "-Ao", "pid=,comm="]:
                rows = []
                if 202 in alive:
                    rows.append(f"202 {self.helper_cmd}")
                if 303 in alive:
                    rows.append(f"303 {self.helper_cmd}")
                return "\n".join(rows) + ("\n" if rows else "")
            if cmd[:3] == ["/bin/ps", "eww", "-p"]:
                pid = int(cmd[3])
                if pid not in alive:
                    raise subprocess.CalledProcessError(1, cmd)
                root = self.root_a if pid == 202 else self.root_b
                return self._ps_command_line(self.helper_cmd, root)
            if cmd[:2] == ["/bin/ps", "-p"] and cmd[-2:] == ["-o", "comm="]:
                pid = int(cmd[2])
                if pid not in alive:
                    raise subprocess.CalledProcessError(1, cmd)
                return self.helper_cmd
            raise AssertionError(f"Unexpected ps invocation: {cmd}")

        killed = []

        def fake_kill(pid, sig):
            killed.append((pid, sig))
            alive.discard(pid)

        with patch("fixture.subprocess.check_output", side_effect=fake_check_output), \
                patch("fixture.os.kill", side_effect=fake_kill), \
                patch("fixture.time.sleep"):
            fixture.stop_fixture(self.root_a, app=self.app)

        self.assertEqual(killed, [(202, signal.SIGTERM)])
        self.assertEqual(alive, {303})

    def test_executable_uuids_checks_both_host_and_settings_helper(self):
        inspected = []

        def fake_macho_uuids(path):
            inspected.append(path)
            return [(f"uuid-{path.name}", "arm64")]

        with patch("fixture.macho_uuids", side_effect=fake_macho_uuids):
            result = fixture.executable_uuids(self.app)

        self.assertEqual(
            inspected,
            [
                self.app / "Contents/MacOS/PickVia",
                self.app / "Contents/MacOS/PickViaSettings",
            ],
        )
        self.assertEqual(
            result,
            [("uuid-PickVia", "arm64"), ("uuid-PickViaSettings", "arm64")],
        )


if __name__ == "__main__":
    unittest.main()
