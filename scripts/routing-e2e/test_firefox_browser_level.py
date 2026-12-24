import contextlib
import http.client
import io
import shutil
import subprocess
import sys
import time
import unittest
from pathlib import Path

from browser_fixture import DEFAULT_PROFILE_ROOT, prepare, verify_browser_home
from browser_matrix import NORMAL_SEQUENCE, beacon, check_receipts, default_profile, target


class FirefoxBrowserLevelFixtureTests(unittest.TestCase):
    def setUp(self):
        with contextlib.redirect_stdout(io.StringIO()) as output:
            prepare(browser_level=True)
        self.root = Path(output.getvalue().strip())
        self.addCleanup(shutil.rmtree, self.root)
        self.firefox = self.root / DEFAULT_PROFILE_ROOT

    def test_fresh_home_rejects_existing_firefox_data_and_dangling_grants(self):
        verify_browser_home(self.root, fresh=True)
        self.firefox.mkdir()
        with self.assertRaises(RuntimeError):
            verify_browser_home(self.root, fresh=True)
        self.firefox.rmdir()
        (self.root / "profile-grant.json").symlink_to("missing")
        with self.assertRaises(RuntimeError):
            verify_browser_home(self.root, fresh=True)

    def test_fresh_home_rejects_redirected_application_support(self):
        self.firefox.parent.rmdir()
        self.firefox.parent.symlink_to(self.root / "Downloads", target_is_directory=True)
        with self.assertRaises(RuntimeError):
            verify_browser_home(self.root, fresh=True)

    def test_registry_requires_a_physical_relative_installation_profile(self):
        expected = self.firefox / "Profiles" / "sample.default-release"
        expected.mkdir(parents=True)
        registry = self.firefox / "profiles.ini"
        fixture = (
            "[General]\nStartWithLastProfile=1\nVersion=2\n"
            "[InstallFixture]\nLocked=1\nDefault={path}\n"
            "[Profile0]\nIsRelative=1\nPath={path}\n"
        )
        registry.write_text(fixture.format(path="Profiles/sample.default-release"), encoding="utf-8")
        self.assertEqual(default_profile(self.root), expected)
        for invalid in (str(expected), "Profiles/../Downloads"):
            with self.subTest(path=invalid):
                registry.write_text(fixture.format(path=invalid), encoding="utf-8")
                with self.assertRaises(RuntimeError):
                    default_profile(self.root)
        registry.write_text(fixture.format(path="Profiles/sample.default-release"), encoding="utf-8")
        expected.rmdir()
        expected.symlink_to(self.root / "Downloads", target_is_directory=True)
        with self.assertRaises(RuntimeError):
            default_profile(self.root)

    def test_only_browser_level_requests_gain_an_escaped_path_delimiter(self):
        self.assertEqual(target("private-reopen"), "/private-cold?value=four%2Btest&tag=x&tag=y")
        self.assertEqual(
            target("private-reopen", browser_level=True),
            "/private-cold/guide%2Fsample?value=four%2Btest&tag=x&tag=y",
        )

    def test_malformed_request_is_counted_even_when_followed_by_the_exact_link(self):
        script = Path(__file__).with_name("browser_matrix.py")
        with subprocess.Popen(
            [sys.executable, "-B", script, "--family", "firefox", "--stage", "serve", self.root, "--browser-level", "--normal-only"],
            stdout=subprocess.DEVNULL,
        ) as server:
            try:
                port_file = self.root / "private-port"
                deadline = time.monotonic() + 5
                while not (port_file.is_file() and port_file.stat().st_size) \
                        and server.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.01)
                client = http.client.HTTPConnection("127.0.0.1", int(port_file.read_text()), timeout=5)
                try:
                    case = NORMAL_SEQUENCE[0]
                    exact = target(case, browser_level=True)
                    for request, status in ((exact.replace("%2F", "/"), 404), (exact, 200), (beacon(case), 204)):
                        client.request("GET", request)
                        response = client.getresponse()
                        self.assertEqual(response.status, status)
                        response.read()
                finally:
                    client.close()
                with self.assertRaisesRegex(RuntimeError, "ordered loopback receipts differ"):
                    check_receipts(self.root, (case,), browser_level=True)
            finally:
                server.terminate()
                server.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
