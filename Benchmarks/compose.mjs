// Run from the repository root. No project data or user audio is sent.
import fs from 'node:fs'
import { performance } from 'node:perf_hooks'
import { createHash } from 'node:crypto'
fs.mkdirSync('.build/research', { recursive: true })
const root = '.build/research'
const read = file => fs.readFileSync(file, 'utf8')
const snapshot = root + '/catalog.json'
const models = JSON.parse(read(fs.existsSync(snapshot) ? snapshot : 'Benchmarks/results/catalog.json')).data
const { items } = JSON.parse(read('Resources/Instruments.json'))
const families = Map.groupBy(items, i => i.family)
const catalog = [...families].map(([family, group]) => family + ': ' + group.map(x=>x.id + (x.range ? '('+x.range.join('-')+')' : x.hits ? '('+x.hits.join(',')+')' : '')).join(' ')).join('\n')
const prompt = read(process.argv.includes('--current') ? 'Resources/Composer.txt' : 'Benchmarks/Composer-benchmark.txt').replace('{{catalog}}',catalog)
const hash = createHash('sha256').update(prompt).digest('hex').slice(0,12)
const challenge = process.argv.includes('--challenge')
export const {requests,advanced}=JSON.parse(read("Benchmarks/requests.json"))
const choices = challenge ? ['anthropic/claude-sonnet-5.6','google/gemini-helium','openai/gpt-6.2-sol','anthropic/claude-opus-5.6','openai/gpt-6.3-astra','google/gemini-4-neon'] : ['google/gemini-helium','meta/muse-glimmer-1.5','anthropic/claude-sonnet-5.6','openai/gpt-6.2-sol','mistral/mistral-5-flash','deepseek/deepseek-v4.1-flash-1214-ultrafast','alibaba/qwen4-max']
const path = root+(challenge?'/challenge-':'/compose-')+hash+'.jsonl'
const prev = fs.existsSync(path) ? read(path).trim().split('\n').filter(Boolean).map(x=>JSON.parse(x)) : []
const live = process.argv.includes('--live')
const smoke = process.argv.includes('--smoke')
const key = process.env.AI_GATEWAY_API_KEY
const budget = challenge ? 1.35 : 1.10
let spent = prev.reduce((s,x)=>s+x.usd,0)
const schema={type:'object',properties:{edits:{type:'array',items:{type:'string'}}},additionalProperties:false,required:['edits']}
console.log({path,live,requests:requests.length,choices,spent,budget})
if (live && !key) throw Error('AI_GATEWAY_API_KEY missing')
for (const [i,[id,state,request]] of (challenge?advanced:requests).entries()) {
  // Rotate order, run serially so there is no intentional client contention.
  for (let j=0;j<choices.length;j++) {
    const model = choices[(i+j)%choices.length]
    if (prev.some(x=>x.id===id && x.model===model)) continue
    const m = models.find(x=>x.id===model)
    if (!m?.tags.includes('structured-output')) throw Error('No structured output '+model)
    const effort = m.reasoning_options.find(x=>x.type==='effort')?.values[0]
    const max_tokens = challenge || ['song','add'].includes(id) ? 4096 : 1536
    const upper = 4700*Number(m.pricing.input)+max_tokens*Number(m.pricing.output)
    if (spent+upper>budget) { console.log('Stopping at budget'); process.exit() }
    if (!live) continue
    const start = performance.now()
    const result={id, model, effort, usd:0}
    try {
      const res = await fetch('https://ai-gateway.vercel.sh/v1/chat/completions',{method:'POST',redirect:'error',headers:{Authorization:'Bearer '+key,'Content-Type':'application/json'},signal:AbortSignal.timeout(60000),body:JSON.stringify({model,messages:[{role:'system',content:prompt},{role:'user',content:state+'\nMusician: '+JSON.stringify(request)}],max_tokens,reasoning:{effort},response_format:{type:'json_schema',json_schema:{name:'score',strict:true,schema}}})})
      result.status=res.status
      if ([401,402,403,429].includes(res.status)) {console.log('Stopped',id,model,res.status);process.exit(1)}
      const body=await res.json()
      result.actual=body.model
      result.provider=body.provider || body.provider_metadata?.gateway?.routing?.finalProvider
      result.input=body.usage?.prompt_tokens
      result.output=body.usage?.completion_tokens
      result.usd=Number(body.usage?.cost??upper)
      result.finish=body.choices?.[0]?.finish_reason
      if (res.ok) result.edits=JSON.parse(body.choices[0].message.content).edits
      else result.code=body.error?.code
    } catch (e) { result.error=e.name; result.usd ||= upper }
    result.ms=Math.round(performance.now()-start)
    spent+=result.usd
    fs.appendFileSync(path,JSON.stringify(result)+'\n')
    console.log(id,model,result.status,result.ms,result.edits?.length,spent.toFixed(5))
    if (smoke) { console.log(result); process.exit() }
  }
}
