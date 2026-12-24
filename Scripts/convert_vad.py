#!/usr/bin/env python3
"""Convert the official Silero VAD v6.3 16 kHz ONNX graph to native Core ML.
Pinned model from Silero Team, MIT. Only needed to reproduce the conversion.
"""

import hashlib
from pathlib import Path
import sys

import coremltools as ct
from coremltools.converters.mil import Builder as mb
import onnx

path = Path(sys.argv[1] if len(sys.argv)>1 else ".build/research/silero-vad16.onnx")
folder = Path(sys.argv[2] if len(sys.argv)>2 else "Resources/Models")
folder.mkdir(exist_ok=True,parents=True)
digest = "59892301a48e373121ff29ef512598b4e5ff7ebba1a461e05d490fb3c21b354b"
if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("Obtain src/silero_vad/data/silero_vad_16k_op15.onnx from snakers4/silero-vad at 446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4")
graph=onnx.load(path).graph
weight={a.name.removeprefix("model."):onnx.numpy_helper.to_array(a) for a in graph.initializer}


def gate(x,label):
    return mb.linear(x=x,weight=weight["decoder.rnn.weight_"+label],bias=weight["decoder.rnn.bias_"+label])


@mb.program(input_specs=[mb.TensorSpec(shape=(1,1,576)),mb.TensorSpec(shape=(1,128)),mb.TensorSpec(shape=(1,128))],opset_version=ct.target.macOS15)
def network(audio,hidden,cell):
    # The first 64 samples are continuous context from the previous packet.
    wave=mb.pad(x=audio,pad=[0,64],mode="reflect")
    stft=mb.conv(x=wave,weight=weight["stft.forward_basis_buffer"],strides=[128])
    real,imag=mb.split(x=stft,axis=1,num_splits=2)
    x=mb.sqrt(x=mb.add(x=mb.square(x=real),y=mb.square(x=imag)))
    for i,step in enumerate((1,2,2,1)):
        prefix=f"encoder.{i}.reparam_conv."
        x=mb.relu(x=mb.conv(x=x,weight=weight[prefix+"weight"],bias=weight[prefix+"bias"],
                            pad_type="custom",pad=[1,1],strides=[step]))
    value=mb.squeeze(x=x,axes=[2])
    gates=mb.add(x=gate(value,"ih"),y=gate(hidden,"hh"))
    i,f,c,o=mb.split(x=gates,axis=1,num_splits=4)
    retain=mb.mul(x=mb.sigmoid(x=f),y=cell)
    update=mb.mul(x=mb.sigmoid(x=i),y=mb.tanh(x=c))
    state=mb.add(x=retain,y=update,name="nextCell")
    result=mb.mul(x=mb.sigmoid(x=o),y=mb.tanh(x=state),name="nextHidden")
    score=mb.linear(x=mb.relu(x=result),weight=weight["decoder.decoder.2.weight"][:,:,0],bias=weight["decoder.decoder.2.bias"])
    return mb.sigmoid(x=score,name="probability"),result,state


model=ct.convert(network,source="milinternal",convert_to="mlprogram",minimum_deployment_target=ct.target.macOS15,
                 compute_precision=ct.precision.FLOAT32,skip_model_load=True)
model.author="Silero Team"
model.license="MIT"
model.short_description="Silero VAD v6.3. Single frame 16 kHz speech detector with recurrent state."
model.version="6.3"
model.user_defined_metadata["source.sha256"]=digest
model.save(str(folder/"Silero.mlpackage"))
