from __future__ import annotations
import hashlib, json
from pathlib import Path
from .puct_packing_receipt_runtime import PUCTPackingReceiptRuntime

class ProductionPUCTReceiptActivationError(RuntimeError): pass

def load_production_puct_receipt_runtime(activation_manifest: str | Path) -> PUCTPackingReceiptRuntime:
    path=Path(activation_manifest)
    doc=json.loads(path.read_text())
    embedded=str(doc.get("activation_sha256",""))
    payload={k:v for k,v in doc.items() if k!="activation_sha256"}
    actual=hashlib.sha256(json.dumps(payload,sort_keys=True,separators=(",",":")).encode()).hexdigest()
    if not embedded or embedded!=actual or path.stem!=embedded:
        raise ProductionPUCTReceiptActivationError("activation content identity differs")
    if doc.get("status")!="PASS" or not doc.get("production_runtime_eligible"):
        raise ProductionPUCTReceiptActivationError("activation is not production eligible")
    if not doc.get("mandatory_before_child_registration") or not doc.get("incomplete_evidence_fails_closed"):
        raise ProductionPUCTReceiptActivationError("mandatory fail-closed policy is absent")
    return PUCTPackingReceiptRuntime(raw_evidence_root=doc["raw_evidence_root"],receipt_root=doc["formal_receipt_root"])
