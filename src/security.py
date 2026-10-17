#!/usr/bin/env python3
"""Scan a run's updater logs for CVE-tagged changes.

Prints one terminal-ready line per updater that mentioned a CVE.
Most package-manager output never names CVEs, so silence is the
common (and correct) case. Usage: security.py <run_dir>

report.py imports scan() so the terminal and the report never disagree.
"""
import glob
import os
import re
import sys

CVE = re.compile(r"CVE-\d{4}-\d{4,7}", re.IGNORECASE)


def scan(run_dir: str) -> list:
    """(updater id, sorted CVE ids) for every log in run_dir that names one."""
    found: list = []
    for log in sorted(glob.glob(os.path.join(run_dir, "logs", "*.log"))):
        try:
            with open(log, errors="ignore") as fh:
                text = fh.read()
        except OSError:
            continue
        cves = sorted(set(m.upper() for m in CVE.findall(text)))
        if cves:
            found.append((os.path.basename(log)[:-4], cves))
    return found


def main() -> int:
    if len(sys.argv) < 2:
        return 0
    for name, cves in scan(sys.argv[1]):
        print(f"  - {name}: {', '.join(cves)} — referenced in this update")
    return 0


if __name__ == "__main__":
    sys.exit(main())
