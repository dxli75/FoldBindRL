#!/usr/bin/env python3
from __future__ import annotations
import argparse,json,subprocess,sys
from pathlib import Path

def main():
 p=argparse.ArgumentParser();p.add_argument("--result",required=True,type=Path);p.add_argument("command",nargs=argparse.REMAINDER);a=p.parse_args()
 cmd=list(a.command)
 if cmd and cmd[0]=="--":cmd=cmd[1:]
 if not cmd:raise RuntimeError("stage command is empty")
 proc=subprocess.run(cmd,capture_output=True,text=True)
 sys.stdout.write(proc.stdout);sys.stderr.write(proc.stderr)
 if proc.returncode!=0:raise RuntimeError(f"stage command failed: rc={proc.returncode}")
 rows=[]
 for line in proc.stdout.splitlines():
  try:
   value=json.loads(line)
   if isinstance(value,dict):rows.append(value)
  except json.JSONDecodeError:pass
 if not rows:raise RuntimeError("stage command emitted no JSON object")
 doc=rows[-1]
 if doc.get("status")!="PASS":raise RuntimeError("stage JSON status is not PASS")
 a.result.parent.mkdir(parents=True,exist_ok=True);a.result.write_text(json.dumps(doc,sort_keys=True)+"\n")
if __name__=="__main__":main()
