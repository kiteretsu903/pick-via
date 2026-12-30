import signal
import unittest
from pathlib import Path
from unittest.mock import patch

from fixture import stop_fixture


class FixtureCleanupTests(unittest.TestCase):
    def test_stop_only_terminates_this_fixtures_processes_even_if_host_already_exited(self):
        app = Path("/private/tmp/fixture-app/PickVia E2E.app")
        root = Path("/private/tmp/pickvia-e2e-policy-root-a")
        host = app / "Contents/MacOS/PickVia"
        helper = app / "Contents/MacOS/PickViaSettings"

        def ps(command, text):
            if command[1] == "-Ao":
                return "".join(f"{pid} {exe}\n" for pid, (exe, _) in alive.items())
            pid = int(command[command.index("-p") + 1])
            exe, support = alive[pid]
            if command[-1] == "comm=":
                return str(exe)
            return (f"{exe} --ipc-stdio PICKVIA_E2E_SUPPORT_DIR={support} "
                    "PICKVIA_E2E_MANUAL_UI=1 PICKVIA_E2E_POLICY_FIXTURES=1")

        def terminate(pid, sig):
            self.assertEqual(sig, signal.SIGTERM)
            del alive[pid]

        for host_running in (True, False):
            alive = {202: (helper, root), 303: (helper, root.with_name("pickvia-e2e-policy-root-b"))}
            if host_running:
                alive[101] = (host, root)
            with self.subTest(host_running=host_running), patch("fixture.subprocess.check_output", ps), \
                    patch("fixture.os.kill", terminate):
                stop_fixture(root, app=app)
                self.assertEqual(set(alive), {303})


if __name__ == "__main__":
    unittest.main()
