"""Build private regression fixtures for speech boundaries during playback.
Audio is synthesized on this Mac and written to .build only. No API is called.
"""
import argparse
import json
from pathlib import Path
import numpy as np
import soundfile as sf
import soxr

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("step",choices=("prepare","reference","parity"))
args=parser.parse_args()
root=Path(".build/detection")
root.mkdir(parents=True,exist_ok=True)
sr=48000


def rms(x):
    return np.sqrt(np.mean(np.square(x)))


def mono(path,level):
    data,rate=sf.read(path,dtype='float32',always_2d=True)
    data=data.mean(1)
    if rate!=sr:
        data=soxr.resample(data,rate,sr)
    return data*(level/rms(data))


def fixtures():
    music=mono(".build/evidence/Night Drive.wav",0.05)
    x=np.zeros(sr,dtype='f')
    times=[]
    phrases=json.loads(Path(__file__).with_name("speech.json").read_text())
    for i,entry in enumerate(phrases):
        if not entry["phrase"]:
            continue
        speech=mono(f".build/speech/{i}.aiff",.055)
        active=np.flatnonzero(abs(speech)>.002)
        speech=speech[active[0]:active[-1]+1]
        times.append([len(x)/sr,(len(x)+len(speech))/sr])
        x=np.concatenate([x,speech,np.zeros(int(1.25*sr),dtype='f')])
    entries=[]
    def save(name,y,speech=False,parity=False):
        y.astype('<f4').tofile(root/(name+".f32"))
        (root/(name+".scores")).unlink(missing_ok=True)
        entries.append({"name":name,"speech":speech,"parity":parity})
    for level in [None,15,6,0]:
        loop=np.resize(music,len(x))
        y=x if level is None else x+loop*(.055/(10**(level/20)*rms(loop)))
        save("quiet" if level is None else f"music{level}",y,speech=True,parity=level==6)
    save("instrumental",music)
    save("vowels",mono(".build/evidence/After Hours.wav",.05))
    (root/"fixtures.json").write_text(json.dumps({"commands":times,"fixtures":entries},indent=2))


def reference(x):
    import onnxruntime as rt
    options=rt.SessionOptions()
    options.inter_op_num_threads=1
    options.intra_op_num_threads=1
    options.add_session_config_entry("session.disable_cpu_ep_spinning","1")
    net=rt.InferenceSession(".build/research/silero-vad16.onnx",sess_options=options,providers=["CPUExecutionProvider"])
    x=np.concatenate((np.zeros(64,'f'),x))
    state=np.zeros((2,1,128),'f')
    result=[]
    for i in range(0,len(x)-575,512):
        p,state=net.run(None,{"input":x[None,i:i+576],"state":state,"sr":np.array(16000,dtype=np.int64)})
        result.append(float(p.item()))
    return np.array(result)


if args.step=="prepare":
    fixtures()
elif args.step=="reference":
    # StudioLab detection runs the app's speech gate on these scores.
    for entry in json.loads((root/"fixtures.json").read_text())["fixtures"]:
        name=entry["name"]
        x=soxr.resample(np.fromfile(root/(name+".f32"),dtype="<f4"),sr,16000)
        scores=reference(x)
        scores.astype('<f4').tofile(root/(name+".scores"))
        print(name,len(scores),"frames, highest score",round(float(scores.max()),3))
else:
    a=np.fromfile(root/"native.pcm",dtype='<f4')
    b=np.fromfile(root/"native.dat",dtype='<f4')
    ref=reference(a)
    err=np.abs(b-ref)
    print("Silero v6.3 frames",len(b),"absolute p50/p99/max",np.percentile(err,[50,99,100]))
    if np.max(err)>.0005:
        raise SystemExit("Check voice activity model and reset state.")
