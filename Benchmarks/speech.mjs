import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, appendFileSync, writeFileSync } from 'node:fs'
import { setTimeout as delay } from 'node:timers/promises'

const dir = '.build/speech'
mkdirSync(dir, { recursive: true })
const list = [
  ['Alice','Aggiungi un basso elettrico sincopato.'],
  ['Daniel','Add a sparkling arpeggio over the top.'],
  ['Alice','Due battute di re minore settima, fa maggiore settima, poi sol.'],
  ['Samantha','Switch to an organ with a Leslie and a phaser.'],
  ['Alice','Togli la batteria, lascia il piano e alza il volume del basso.'],
  ['Daniel','D minor seven for two bars, F major seven and then G.'],
  ['Alice','Porta il tempo a centoventidue battiti al minuto.'],
  ['Samantha','Make the bass line sound more live.'],
  ['Alice','Vorrei cantarti la melodia.'],
  ['Daniel','Put a kick on every beat, claps on two and four.'],
  ['Alice','Registra la voce e aggiungi un coro.'],
  ['Samantha','Mute only the tambourine for a moment.'],
  ['Alice','Alza il riverbero sul violoncello.'],
  ['Daniel','I want to sing a lead line.'],
  ['Alice','Solo il basso.'],
  ['Samantha','Bring the drums back in.'],
  ['music',''],
]
const file = dir+'/transcripts.jsonl'
const mode = process.argv[2]
const data = existsSync(file) ? readFileSync(file, 'utf8').trim().split('\n').filter(Boolean).map(s=>JSON.parse(s)) : []
const models = [
  ['google/gemini-transcribe-live-1',16000],
  ['mistral/voxtral-mini-transcribe-realtime-3.1',16000],
  ['openai/gpt-transcribe',24000],
  ['openai/gpt-live-transcribe',24000]
]
function assemble(i,voice,phrase) {
  const name=dir+'/'+i
  if (voice!=='music') execFileSync('say',['-v',voice,'-r','175','-o',name+'.aiff',phrase])
  for(const rate of [16000,24000]){
    const voicePCM=voice==='music'?Buffer.alloc(rate*2*3):execFileSync('ffmpeg',['-v','error','-i',name+'.aiff','-ac','1','-ar',String(rate),'-f','s16le','pipe:1'])
    const pcm=Buffer.concat([Buffer.alloc(rate*0.25),voicePCM,Buffer.alloc(rate*0.45)])
    if(i>7){
      const midi=[50,53,57,60,65,57,53,57]
      for(let j=0;j<pcm.length/2;j++){
        const t=j/rate
        let mix=0
        for(let k=0;k<8;k++){
          const delta=t-k*0.25
          if(delta<0)break
          const a=2*Math.PI*delta*440*2**((midi[k]-69)/12)
          mix+=(Math.sin(a)+0.4*Math.sin(2*a)+0.2*Math.sin(3*a))*Math.exp(-delta*5)*(1-Math.exp(-delta*500))
        }
        const u=t%0.5
        mix+=Math.sin(Math.PI*2*(53*u-1.6*Math.exp(-80*u)))*Math.exp(-15*u)*1.5
        pcm.writeInt16LE(Math.min(32767,Math.max(-32768,Math.round(pcm.readInt16LE(j*2)+2000*mix))),j*2)
      }
    }
    writeFileSync(name+'.'+rate,pcm)
    if(rate===16000)execFileSync('ffmpeg',['-v','error','-y','-f','s16le','-ar','16000','-ac','1','-i',name+'.16000',name+'.wav'])
  }
}
async function transcribe(model,rate,pcm) {
  const socket = new WebSocket('wss://ai-gateway.vercel.sh/v4/ai/transcription-model?ai-model-id='+model,['ai-gateway-transcription.v1','ai-gateway-auth.'+process.env.AI_GATEWAY_API_KEY])
  const start=performance.now()
  return new Promise(resolve=>{
    let closed=false
    const end=obj=>{if(closed)return;closed=true;clearTimeout(timer);socket.close();resolve({...obj,ms:Math.round(performance.now()-start-500*pcm.length/rate)})}
    const timer=setTimeout(()=>end({error:'timeout'}),18000)
    socket.onerror=()=>end({error:'socket'})
    socket.onclose=e=>end({error:'close '+e.code})
    socket.onmessage=event=>{
      const part=JSON.parse(String(event.data))
      if(part.type==='finish')end({text:part.text??'',duration:part.durationInSeconds})
      if(part.type==='error')end({error:'provider',code:part.error?.code})
    }
    socket.onopen=async()=>{
      socket.send(JSON.stringify({type:'transcription-stream.start',inputAudioFormat:{type:'audio/pcm',rate}}))
      const packet=rate/10
      for(let j=0;j<pcm.length&&!closed;j+=packet){
        const at=start+500*(Math.min(pcm.length,j+packet))/rate
        if(at>performance.now())await delay(at-performance.now())
        if(!closed)socket.send(pcm.subarray(j,j+packet))
      }
      if(!closed)socket.send(JSON.stringify({type:'transcription-stream.audio-done'}))
    }
  })
}
for (const [i,[voice,phrase]] of list.entries()){
  if (mode==='prepare') {assemble(i,voice,phrase);continue}
  for(const [model,rate] of mode==='local'?[['whisper.cpp/large-v3-turbo-q5',16000]]:models) {
    if(data.some(r=>r.model===model&&r.i===i))continue
    if(mode==='cloud'&&data.filter(r=>r.model===model&&r.error).length>=2)continue
    const pcm=readFileSync(dir+'/'+i+'.'+rate)
    const result={i, model, voice, phrase, seconds:pcm.length/(2*rate)}
    if(mode==='local'){
      const start=performance.now()
      const args=['-m','../3d-composer-studio/.models/ggml-large-v3-turbo-q5_0.bin','-t','4','-l','auto','-nt','-np','-f',dir+'/'+i+'.wav']
      result.text=execFileSync('.build/research/whisper-cmake/bin/whisper-cli',args,{encoding:'utf8',stdio:['ignore','pipe','pipe']}).trim()
      result.ms=Math.round(performance.now()-start)
    }else if(mode==='cloud')Object.assign(result,await transcribe(model,rate,pcm))
    else throw Error('Use prepare, local or cloud')
    appendFileSync(file,JSON.stringify(result)+'\n')
    console.log(i,model,result.ms,result.text||result.error)
    data.push(result)
  }
}
