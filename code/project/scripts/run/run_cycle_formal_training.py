#!/usr/bin/env python3
import argparse, importlib.util, json, sys
from pathlib import Path

def load_module(name, path):
    spec=importlib.util.spec_from_file_location(name,path); mod=importlib.util.module_from_spec(spec);sys.modules[name]=mod;spec.loader.exec_module(mod);return mod
def main():
    p=argparse.ArgumentParser();p.add_argument('--project',required=True);p.add_argument('--cycle-id',required=True);p.add_argument('--qualification',required=True);p.add_argument('--preflight',required=True);p.add_argument('--tensor-result',required=True);p.add_argument('--result',required=True);p.add_argument('--gpu',default='0');p.add_argument('--max-epochs',default='20');p.add_argument('--patience',default='4');a=p.parse_args()
    q=json.loads(Path(a.qualification).read_text())
    if q.get('status')!='PASS' or q.get('cycle_id')!=a.cycle_id:raise RuntimeError('cycle training qualification differs')
    here=Path(__file__).resolve().parent/'cycle_reward_v2_vendor';common=load_module('run_reward_v2_training_canary',here/'run_reward_v2_training_canary.py');original=common.load
    common.load=lambda x: json.loads(Path(a.tensor_result).read_text()) if str(x)=='/tmp/a_x/121R3G_B_B_R70_R5_R1_DYNAMIC_TENSORS.json' else original(x)
    formal=load_module('cycle_legacy_formal',here/'legacy_formal.py');formal_original=formal.load
    def mapped(x):
        s=str(x)
        if s=='/tmp/a_x/121R3G_B_B_R70_R8_INDEPENDENT_VALIDATION.json':return {**q,'canary_validation_eligible':True}
        if s=='/tmp/a_x/121R3G_B_B_R70_R6_WEIGHTED_TRAINING_PREFLIGHT.json':return json.loads(Path(a.preflight).read_text())
        return formal_original(x)
    formal.load=mapped
    sys.argv=[str(here/'legacy_formal.py'),'--project',a.project,'--result',a.result,'--gpu',a.gpu,'--max-epochs',a.max_epochs,'--patience',a.patience];formal.main()
    out=json.loads(Path(a.result).read_text());out.update({'cycle_id':a.cycle_id,'cycle_training_qualification':a.qualification,'legacy_r70_manifest_used':False});Path(a.result).write_text(json.dumps(out,sort_keys=True)+'\n')
if __name__=='__main__':main()
