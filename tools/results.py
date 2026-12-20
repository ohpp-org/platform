"""Require successful strict HTTP and lab results in the existing TRX reports."""
from pathlib import Path
import sys
import xml.etree.ElementTree as ET


def require(report, prefix=""):
    root = ET.parse(report)
    ids = {test.get("id") for test in root.findall(".//{*}UnitTest")
           if test.find("{*}TestMethod").get("className", "").startswith(prefix)}
    outcomes = [case.get("outcome") for case in root.findall(".//{*}UnitTestResult")
                if case.get("testId") in ids]
    if not outcomes or set(outcomes) != {"Passed"}:
        raise SystemExit(f"{report}: expected nonempty passing results without skips for {prefix or 'lab'}")


if __name__ == "__main__":
    platform = Path(sys.argv[1])
    require(platform / "resolver/tests/OHPP.Tests.Integration.Api/TestResults/platform.trx",
            "OHPP.Tests.Integration.Api.Strict.")
    require(platform / "lab/OHPP.Lab.Tests.Unit/TestResults/platform.trx")
