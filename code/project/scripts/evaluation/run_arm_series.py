#!/usr/bin/env python3
import argparse,json,subprocess,traceback
from pathlib import Path
def write(p,x):Path(p).write_text(json.dumps(x,sort_keys=True)+'\n')
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',required=True);q.add_argument('--python',required=True);q.add_argument('--runner',required=True);q.add_argument('--gpu',type=int,required=True);q.add_argument('--modes',nargs='+',required=True);q.add_argument('--progress',required=True);a=q.parse_args();p=Path(a.project);state={'contract':'r73-r60-evaluation-arm-series-progress-v1','status':'RUNNING','gpu':a.gpu,'modes':a.modes,'active_mode':None,'completed_modes':[],'failure':None};write(a.progress,state)
 try:
  for mode in a.modes:
   result=p/'runs/generation4_baseline_packing_evaluations'/mode.lower()/'00_authority.json';state['active_mode']=mode;write(a.progress,state);subprocess.run([a.python,a.runner,'--project',str(p),'--authority-result',str(result),'--gpu',str(a.gpu),'--evaluation-mode',mode],check=True);state['completed_modes'].append(mode);write(a.progress,state)
  state.update(status='COMPLETE',active_mode=None);write(a.progress,state)
 except Exception as e:
  state.update(status='FAILED',failure={'type':type(e).__name__,'message':str(e),'traceback':traceback.format_exc()});write(a.progress,state);raise
if __name__=='__main__':main()
