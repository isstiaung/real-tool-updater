#!/usr/bin/env python3
"""Scan a run's updater logs for CVE-tagged changes.

Prints one terminal-ready line per updater that mentioned a CVE.
Most package-manager output never names CVEs, so silence is the
common (and correct) case. Usage: security.py <run_dir>
"""
import glob
import os
import re
import sys

CVE = re.compile(r"CVE-\d{4}-\d{4,7}", re.IGNORECASE)


def main() -> int:
    if len(sys.argv) < 2:
        return 0
    run_dir = sys.argv[1]
    for log in sorted(glob.glob(os.path.join(run_dir, "logs", "*.log"))):
        name = os.path.basename(log)[:-4]
        try:
            with open(log, errors="ignore") as fh:
                text = fh.read()
        except OSError:
            continue
        cves = sorted(set(m.upper() for m in CVE.findall(text)))
        if cves:
            print(f"  - {name}: {', '.join(cves)} — referenced in this update")
    return 0


if __name__ == "__main__":
    sys.exit(main())
