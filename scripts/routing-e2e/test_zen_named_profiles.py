from pathlib import Path
import unittest
from unittest import mock

import zen_named_profiles as zen
from pickvia_e2e_driver import ProcessIdentity


class ZenReceiverProcessTests(unittest.TestCase):
    def test_signed_receiver_requires_exact_home_profile_and_url(self):
        app = Path("/private/tmp/Zen.app")
        executable = app / "Contents/MacOS/zen"
        home = Path("/private/tmp/fixture")
        profile = home / "profiles/zen/PickVia E2E"
        url = "http://127.0.0.1:12345/a"
        actual = [str(executable), "-profile", str(profile), "-new-tab", url]
        with mock.patch.object(zen, "_validate_running_browser_code") as signature, \
             mock.patch.object(zen, "process_invocation") as invocation:
            invocation.return_value = (actual, {"CFFIXED_USER_HOME": str(home)})
            zen.verify_receiver(123, app, executable, zen.BUNDLE, home, url)
            signature.assert_called_once_with(123, app, executable, zen.BUNDLE)
            with self.assertRaises(ValueError):
                zen.verify_receiver(123, app, executable, zen.BUNDLE, home, url + "-wrong")

    def test_excludes_only_the_content_child_of_the_exact_resident(self):
        executable = Path("/private/tmp/Zen.app/Contents/MacOS/zen")
        home = Path("/private/tmp/fixture")
        profile = home / "profiles/zen/PickVia E2E"
        parent = ProcessIdentity(123, 100, 10, 1, executable)
        child = ProcessIdentity(124, parent.pid, 10, 2, executable)
        current = {parent, child}
        launch = [str(executable), "-profile", str(profile), "-new-tab", "http://127.0.0.1:12345/a"]
        child_argv = [str(executable), "-contentproc", "-profile", str(profile), "tab"]
        child_environment = {"CFFIXED_USER_HOME": str(home), "XRE_PROFILE_PATH": str(profile)}
        invocations = {
            parent.pid: (launch, {"CFFIXED_USER_HOME": str(home)}),
            child.pid: (child_argv, child_environment),
        }
        identities = {parent.pid: parent, child.pid: child}

        def snapshot(processes, read_identity=identities.__getitem__):
            return zen.receiver_processes(processes, home, profile, {tuple(launch)},
                                          identity=read_identity, invocation=invocations.__getitem__)

        self.assertEqual(snapshot(current), {parent})
        self.assertEqual(snapshot({child}), {child})
        for argv, environment in ((launch, child_environment),
                                  (child_argv, child_environment | {"XRE_PROFILE_PATH": str(home)})):
            invocations[child.pid] = (argv, environment)
            self.assertEqual(snapshot(current), current)
        invocations[child.pid] = (child_argv, child_environment)
        replaced = identities | {parent.pid: ProcessIdentity(parent.pid, 100, 11, 1, executable)}
        self.assertEqual(snapshot(current, replaced.__getitem__), current)


if __name__ == "__main__":
    unittest.main()
