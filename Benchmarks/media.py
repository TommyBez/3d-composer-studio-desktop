"""Verify the actual files with an independent decoder and a file-based stem null test."""
from argparse import ArgumentParser
import json
from pathlib import Path
import subprocess

import numpy as np
from scipy import signal
import soundfile as sf

from audio import inspect

parser = ArgumentParser()
parser.add_argument("--root", type=Path, default=Path(".build/evidence"))
parser.add_argument("--uhd", action="store_true")
args = parser.parse_args()
root = args.root

def verify_movie(movie, wave, sr, width):
    streams = json.loads(subprocess.check_output(
        ["ffprobe", "-v", "error", "-show_streams", "-of", "json", str(movie)]
    ))["streams"]
    assert len(streams)==2
    v = next(stream for stream in streams if stream["codec_type"]=="video")
    a = next(stream for stream in streams if stream["codec_type"]=="audio")
    assert a["codec_name"]=="aac" and int(a["sample_rate"])==sr and a["channels"]==2
    assert v["codec_name"]=="h264" and v["width"]==width and v["height"]==width*9//16
    assert v["r_frame_rate"]=="60/1" and int(v["nb_frames"])==int(np.ceil(len(wave)*60/sr))
    assert float(v["start_time"])==float(a["start_time"])==0
    dt = float(v["duration"])-float(a["duration"])
    assert abs(float(a["duration"])-len(wave)/sr) < 1/sr
    assert abs(dt)<1/60
    # Decode both channels. A matching duration alone misses encoder priming
    # and phase shifts. Measure the correlation near both ends as well.
    data = subprocess.check_output(
        ["ffmpeg", "-v", "error", "-i", str(movie), "-map", "0:a", "-f", "f32le", "-"])
    decoded = np.frombuffer(data,dtype="<f4").reshape(-1,2).astype(float)
    assert len(wave)<=len(decoded)<len(wave)+2048 and np.isfinite(decoded).all()
    decoded = decoded[:len(wave)]
    lags, coeff = [], []
    for channel in range(2):
        for part in (slice(0,sr*3), slice(-sr*3,None)):
            x, y = wave[part,channel], decoded[part,channel]
            lag = np.argmax(signal.correlate(y,x,method="fft"))-(len(x)-1)
            lags.append(int(lag))
            coeff.append(float(np.corrcoef(x,y)[0,1]))
    peak=20*np.log10(abs(signal.resample_poly(decoded,4,1,axis=0)).max())
    print(movie.name,v["nb_frames"],"frames, AV delta ms",round(dt*1000,3),
          "lags",lags,"least corr",round(min(coeff),5),"AAC dBTP",round(peak,2))
    assert max(map(abs,lags))<=1 and min(coeff)>.97 and peak<0

for name,index,stems in [("Night Drive",0,9),("After Hours",4,9),("Backlit",5,10)]:
    path=root/(name+".wav")
    wave,sr=sf.read(path)
    assert sr==48000 and sf.info(path).subtype=="PCM_24"
    assert wave.shape[1]==2 and np.isfinite(wave).all()
    row=inspect(path)
    assert row["peak"]<0 and row["lufs"]>-32
    folder=root/f"Stems-{index}"
    if not folder.exists():
        folder=root/(name+" Stems")
    files=sorted(folder.glob("*.wav"))
    assert len(files)==stems and files[-1].name.endswith("Shared FX.wav"),files
    total=np.zeros_like(wave)
    for stem in files:
        audio,rate=sf.read(stem)
        assert rate==sr and audio.shape==wave.shape and sf.info(stem).subtype=="FLOAT"
        assert np.isfinite(audio).all() and np.max(np.abs(audio))>1.e-5
        total+=audio
    delta=20*np.log10(np.max(np.abs(total-wave))+1.e-15)
    print(name,len(files),"stems vs PCM24 dBFS",round(delta,2),"LUFS",row["lufs"],
          "dBTP",row["peak"],"boundary dBFS",row["boundary"])
    assert delta<-126
    verify_movie(root/(name+".mp4"),wave,sr,1920)
    if name=="After Hours" and args.uhd:
        verify_movie(root/(name+" 4K.mp4"),wave,sr,3840)
