#!/usr/bin/env python3
"""Port the learned portion of SwiftF0 0.3.0 (MIT) from ONNX to native Core ML.

Use the official model at the pinned revision. No training, quantization or
network access. The production app never needs Python or ONNX Runtime.
The 3 input channels use the reference windows and sparse projections.
"""

import hashlib
from pathlib import Path
import struct
import sys

import coremltools as ct
from coremltools.converters.mil import Builder as mb
from coremltools.converters.mil.mil import get_new_symbol
import numpy as np
import onnx

source = Path(sys.argv[1] if len(sys.argv)>1 else ".build/research/SwiftF0.onnx")
folder = Path(sys.argv[2] if len(sys.argv)>2 else "Resources/Models")
folder.mkdir(exist_ok=True,parents=True)
digest = "6385e8c2ebc3872e82c9ff5946228de44cd3be77a750ea53698b7dbfe94b0a22"
if hashlib.sha256(source.read_bytes()).hexdigest() != digest:
    raise SystemExit("Obtain swift_f0/model.onnx from lars76/swift-f0 at 9495fd31a532c28aa799fb24b93df77dd8bd7d31")
graph = onnx.load(source).graph
arrays = {item.name: onnx.numpy_helper.to_array(item) for item in graph.initializer}
convs = {node.output[0]: node for node in graph.node if node.op_type == "Conv"}


def conv(x, op):
    node = convs["v"+str(op)]
    attrs = {a.name: onnx.helper.get_attribute_value(a) for a in node.attribute}
    pads = attrs["pads"]
    order = [0,2,1,3] if len(pads) == 4 else [0,1]
    return mb.conv(x=x,weight=arrays[node.input[1]],bias=arrays[node.input[2]],pad_type="custom",
                   pad=[pads[j] for j in order],dilations=attrs["dilations"],strides=attrs["strides"])


t = get_new_symbol()
@mb.program(input_specs=[mb.TensorSpec(shape=(1,3,128,t))],opset_version=ct.target.macOS15)
def network(features):
    x=mb.relu(x=conv(features,355))
    for first,last in [(359,363),(368,372),(377,381),(386,390),(395,399),(404,408)]:
        residual=conv(mb.relu(x=conv(x,first)),last)
        x=mb.relu(x=mb.add(x=x,y=residual))
    low=mb.slice_by_index(x=x,begin=[0,0,0,0],end=[1,12,96,0],end_mask=[False,False,False,True])
    x=mb.relu(x=conv(low,415))
    summary=mb.reduce_max(x=conv(x,419),axes=[2],keep_dims=False)
    mean=mb.reduce_mean(x=features,axes=[1,2],keep_dims=True)
    inputs=mb.concat(values=[summary,mb.squeeze(x=mean,axes=[1])],axis=1)
    confidence=mb.sigmoid(x=conv(mb.relu(x=conv(inputs,432)),436),name="confidence")
    logits=mb.squeeze(x=conv(x,427),axes=[1],name="scores")
    return logits,confidence


model=ct.convert(network,source="milinternal",convert_to="mlprogram",minimum_deployment_target=ct.target.macOS15,
                 compute_precision=ct.precision.FLOAT32,skip_model_load=True,
                 inputs=[ct.TensorType(name="features",shape=(1,3,128,ct.RangeDim(lower_bound=1,upper_bound=512,default=128)))])
model.author="Lars Nieradzik"
model.license="MIT"
model.short_description="SwiftF0 0.3.0, Core ML port for Orbita. Original weights with three native log filterbanks."
model.version="0.3.0"
model.user_defined_metadata["source.sha256"]=digest
model.save(str(folder/"SwiftF0.mlpackage"))
with (folder/"Filters.bin").open("wb") as stream:
    stream.write(b"ORB-F001")
    for win,ind,wt in [("v41","v123","v124"),("v161","v241","v242"),("v262","v342","v343")]:
        window,index,weight=arrays[win],arrays[ind],arrays[wt]
        assert len(index)==len(weight) and len(set(index))==len(index)
        stream.write(struct.pack("<II",len(window),len(weight)))
        stream.write(window.astype("<f4").tobytes())
        stream.write(index.astype("<u4").tobytes())
        stream.write(weight.astype("<f4").tobytes())
    stream.write(arrays["v455"].astype("<f8").tobytes())
print(model.get_spec().description.input)
