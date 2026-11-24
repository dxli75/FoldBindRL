#!/usr/bin/env python3
import argparse, importlib.util, json, sys
from pathlib import Path

def load_module(name,path):
    spec=importlib.util.spec_from_file_location(name,path);mod=importlib.util.module_from_spec(spec);sys.modules[name]=mod;spec.loader.exec_module(mod);return mod
def main():
    p=argparse.ArgumentParser();p.add_argument('--project',required=True);p.add_argument('--cycle-id',required=True);p.add_argument('--formal-result',required=True);p.add_argument('--preflight',required=True);p.add_argument('--tensor-result',required=True);p.add_argument('--result',required=True);a=p.parse_args();here=Path(__file__).resolve().parent/'cycle_reward_v2_vendor'
    formal_result=json.loads(Path(a.formal_result).read_text())
    if formal_result.get('status')!='PASS' or formal_result.get('cycle_id')!=a.cycle_id:raise RuntimeError('cycle formal result differs')
    common=load_module('run_reward_v2_training_canary',here/'run_reward_v2_training_canary.py');common_original=common.load
    common.load=lambda x: json.loads(Path(a.tensor_result).read_text()) if str(x)=='/tmp/a_x/121R3G_B_B_R70_R5_R1_DYNAMIC_TENSORS.json' else common_original(x)
    validator=load_module('cycle_legacy_validate',here/'legacy_validate.py');validator_original=validator.load
    def mapped(x):
        s=str(x)
        if s=='/tmp/a_x/121R3G_B_B_R70_R9_FORMAL_TRAINING.json':return formal_result
        if s=='/tmp/a_x/121R3G_B_B_R70_R6_WEIGHTED_TRAINING_PREFLIGHT.json':return json.loads(Path(a.preflight).read_text())
        return validator_original(x)
    validator.load=mapped;sys.argv=[str(here/'legacy_validate.py'),'--project',a.project,'--result',a.result];validator.main()
    out=json.loads(Path(a.result).read_text());out.update({'cycle_id':a.cycle_id,'cycle_formal_result':a.formal_result,'legacy_r70_manifest_used':False,'global_wave5_gate_used':False});Path(a.result).write_text(json.dumps(out,sort_keys=True)+'\n')
if __name__=='__main__':main()
