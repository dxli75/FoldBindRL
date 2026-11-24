#!/usr/bin/env python3
import argparse
import os
import sys
from pathlib import Path

parser = argparse.ArgumentParser(add_help=False)
parser.add_argument("--simulations-per-root", type=int, required=True)
parser.add_argument("--c-puct", type=float, required=True)
control, remaining = parser.parse_known_args()
if control.simulations_per_root < 1:
    raise SystemExit("--simulations-per-root must be positive")
if not (control.c_puct > 0.0):
    raise SystemExit("--c-puct must be positive")
os.environ["R138_SIMULATIONS_PER_ROOT"] = str(control.simulations_per_root)
os.environ["R138_C_PUCT"] = str(control.c_puct)
sys.argv = [sys.argv[0], *remaining]
source_path = Path(__file__).with_name("run_r138_isolated_fixed_root_mcts_control_search.impl.py")
namespace = {"__name__": "__main__", "__file__": str(source_path)}
exec(compile(source_path.read_text(), str(source_path), "exec"), namespace)
