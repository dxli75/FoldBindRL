from __future__ import annotations
REWARD_VERSION="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
TRANSACTION_CONTRACT="generation4-reward-v4-no-anchor-transaction-state-v1"
def require_reward(document):
    if document.get("reward_version")!=REWARD_VERSION:raise RuntimeError("non-V4-no-anchor reward entered data path")
    if document.get("legacy_replay_used") is not False:raise RuntimeError("legacy replay entered V4 data path")
    return True
def require_train_only(records,train_root_ids):
    unknown=sorted({str(x["root_id"]) for x in records}-set(map(str,train_root_ids)))
    if unknown:raise RuntimeError("non-TRAIN root entered training replay: "+str(unknown[:5]))
    return True
def require_external_validation(protocol):
    if protocol.get("formal_validation_source")!="PROSPECTIVE_FIXED_VALIDATION_ROOT_SEARCH":raise RuntimeError("formal validation is not prospective")
    if protocol.get("locked_test_opened") is not False:raise RuntimeError("LOCKED_TEST opened before final evaluation")
    return True
