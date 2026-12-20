import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import check
import workspace
import results


class SetupTests(unittest.TestCase):
    def test_selection(self):
        self.assertEqual(check.suites([".devcontainer/Dockerfile"]), {"mobile"})
        self.assertEqual(check.suites(["tools/workspace.py"]), check.ALL - {"portal", "mobile"})
        self.assertEqual(check.suites(["client-app/ios/StrictNativeCore/Package.swift"]), {"native"})
        self.assertEqual(check.changed("0" * 40), check.ALL)

        for path, expected in {
            "resolver/tests/OHPP.Tests.LabComposition/journey.sh": {"transport"},
            "resolver/tests/OHPP.Tests.LabComposition/ConnectedLab.cs": {"storage", "transport"},
            "resolver/tests/OfflineStrictIntegration/a.cs": {"offline"},
            "resolver/swagger.json": {"portal"},
            "resolver/src/api.cs": {"production", "resolver", "storage", "transport", "offline"},
        }.items():
            self.assertEqual(check.suites([path]), expected)

    def test_strict_results(self):
        with tempfile.TemporaryDirectory() as tmp:
            report = Path(tmp) / "results.trx"
            for name, outcome in [("Other", "Passed"), ("Strict.A", "NotExecuted"),
                                  ("Strict.A", "Passed")]:
                report.write_text(
                    '<TestRun xmlns="urn:trx"><UnitTest id="1">'
                    f'<TestMethod className="{name}"/></UnitTest>'
                    f'<UnitTestResult testId="1" outcome="{outcome}"/></TestRun>')
                if name == "Other" or outcome != "Passed":
                    with self.assertRaises(SystemExit):
                        results.require(report, "Strict.")
                else:
                    results.require(report, "Strict.")
                if outcome != "Passed":
                    with self.assertRaises(SystemExit):
                        results.require(report)

    def test_build_excludes_world_and_refuses_reuse(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(workspace, "export") as export:
            dest = Path(tmp).resolve() / "build"
            workspace.assemble(dest)
            self.assertEqual([call.args[0] for call in export.call_args_list], ["sdk-dotnet"])
            self.assertTrue((dest / "platform/resolver/src").is_dir())
            self.assertFalse((dest / "platform/resolver/tests").exists())
            with self.assertRaises(FileExistsError):
                workspace.assemble(dest)

    def test_linked_destination(self):
        with tempfile.TemporaryDirectory() as tmp:
            link = Path(tmp).resolve() / "link"
            link.symlink_to(Path(tmp).resolve() / "missing")
            with self.assertRaises(ValueError):
                workspace.assemble(link / "build")

    def test_native_only(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(workspace, "export") as export:
            dest = Path(tmp).resolve() / "native"
            workspace.assemble(dest, native=True)
            package = dest / "platform/client-app/ios/StrictNativeCore"
            self.assertTrue((package / "Package.swift").is_file())
            self.assertTrue(all(path.is_relative_to(package)
                                for path in dest.rglob("*") if path.is_file()))
            export.assert_called_once_with("world", dest,
                "demo/mock-apps/dotnet/bank/tests/Bank.Tests.OfflineStrict/FrozenAppendix.json")


if __name__ == "__main__":
    unittest.main()
