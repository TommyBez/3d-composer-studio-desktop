// Optional content regeneration against the author's web project (b8977d1).
// Normal builds are standalone. No JS or server is shipped in the application.
import { readFileSync, writeFileSync } from 'node:fs'
import { session,styleInfo,styleGroups } from '../../3d-composer-studio/src/music/session.ts'
import { arrangeTrack } from '../../3d-composer-studio/src/music/score.ts'
import { applyEdits } from '../../3d-composer-studio/src/music/edits.ts'
import { exampleSong } from '../../3d-composer-studio/src/music/examples.ts'
import { parseChord, qualities } from '../../3d-composer-studio/src/music/theory.ts'
import { catalog, drumNames, standardHit } from '../../3d-composer-studio/src/music/catalog.ts'
// The sample bank says which instruments are sampled. The house piano plays the grand's samples.
const sampled=Object.fromEntries(JSON.parse(readFileSync('Resources/Studio/Bank.json')).map(({sound})=>[sound,sound]))
sampled.house='piano'
const items=Object.entries(catalog).map(([id,e],index)=>({id,index,...e,samples:sampled[id]}))
const kit=[49,51,53,46,42,44,56,48,45,41,39,38,37,36].map(key=>({key,name:drumNames[key]}))
writeFileSync('Resources/Instruments.json',JSON.stringify({items,kit,standardHit},null,2)+'\n')
const intervals=Object.fromEntries(qualities.map(name=>[name,parseChord('C'+name).tones]))
writeFileSync('Resources/Chords.json',JSON.stringify(intervals,null,2)+'\n')
const presets = []
function add(name, group, song, effects={}) {
  const tracks=[]
  for(const [id,t] of Object.entries(song.tracks)){
    if(!t.enabled || id==='vocal')continue
    const notes=arrangeTrack(song,id).map(n=>[+n.at.toFixed(5),n.pitch+t.octave*12,+n.length.toFixed(5),Math.round(n.velocity*127)])
    if(!notes.length)continue
    tracks.push({id,instrument:t.instrument,level:t.volume,pan:t.pan,reverb:t.reverb,delay:t.delay,tone:t.tone,...effects[id],notes})
  }
  if(tracks.length===0)throw Error(name)
  presets.push({name,group,bpm:song.bpm,chords:song.progression,swing:song.swing,grid:styleInfo[song.style].swings,tracks})
}
// The export has no rotary or phaser. The organ in Disco uses both.
add('Disco','Featured',exampleSong('Disco'),{harmony:{rotary:0.68,phaser:0.42}})
for(const name of ['Vespers','Nocturne'])add(name,'Featured',exampleSong(name))
const progressions = [
 'Dm7 Dm7 Fmaj7 G','Am9 Dm9 G13 Cmaj9','C G Am F','Bm G D A','Cmaj7 Am7 Dm7 G7','Em7 Cmaj7 Am7 B7','Fm Eb Db C7','Gm7 Cm7 Ebmaj7 D7',
 'A D A E7','Fm9 Dbmaj9 Bbm9 C7b9','Amaj7 C#m7 F#m7 E','F#m D A E'
]
let ix=0
for(const [group,list] of Object.entries(styleGroups))for(const style of list) {
  if(style==='Free')continue
  const p=progressions[ix++%progressions.length]
  const {song,rejected}=applyEdits(session(),['style '+style,'bpm '+styleInfo[style].bpm,'chords '+p,'band'])
  if(rejected.length)throw Error(style+': '+rejected)
  add(style,group,song)
}
writeFileSync('Resources/Starters.json',JSON.stringify(presets)+'\n')
console.log(presets.length,intervals.m9,intervals['7alt'])
