"""Compare the native Core ML port with SwiftF0's published ONNX reference.
Use the same resampled input, independently of resampler quality.
"""

from pathlib import Path
import re
import numpy as np
from swift_f0 import SwiftF0

root = Path(".build/vocadito")
header = Path("Sources/CStudio/include/Voice.h").read_text()
low, high = (float(re.search(rf"ORB_SUNG_{end} ([\d.]+)", header)[1]) for end in ("MIN", "MAX"))
network = SwiftF0(threads=1,spin=False)
output=[]
for k in (root / "development.txt").read_text().split():
    f=root/"native"/("vocadito_"+k)
    x=np.fromfile(f.with_suffix(".f32"),dtype="<f4")
    native=np.fromfile(f.with_suffix(".f64"),dtype="<f8").reshape((-1,2))
    ref=network.detect(x,16000,low,high)
    assert len(ref.pitch_hz)==len(native)
    cents=np.abs(1200*np.log2(native[:,0]/ref.pitch_hz))
    output.append(np.column_stack((cents,native[:,1],ref.confidence)))

all_data=np.concatenate(output)
gates=all_data[:,1:]>=0.5
sung=np.all(gates,axis=1)
disagree=np.count_nonzero(gates[:,0]!=gates[:,1])
q=np.array([50,95,99,99.9,100])
errors=np.percentile(all_data[sung,0],q)
print("Development tracks",len(output),"frames",len(sung),"both voiced",int(sung.sum()),"gate differences",disagree)
print("Absolute cents for voiced frames at percentiles",q,np.round(errors,5))
print("Median confidence difference",np.median(abs(all_data[:,1]-all_data[:,2])))
if errors[2]>0.3 or disagree>len(sung)*.001:
    raise SystemExit("Check model conversion, frame alignment and block boundaries")
