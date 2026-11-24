#!/usr/bin/env python3
"""Audit a complete offline Boltz 2.2.1 asset directory without model inference."""
from __future__ import annotations
import argparse
import json
import sys
from pathlib import Path
from foldbindrl.workers.boltz2_cli_complex import Boltz2CLIError, audit_boltz2_offline_assets


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boltz-cache", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        value = audit_boltz2_offline_assets(args.boltz_cache)
        print(json.dumps({"status": "PASS", **value}, sort_keys=True))
        return 0
    except (Boltz2CLIError, OSError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
