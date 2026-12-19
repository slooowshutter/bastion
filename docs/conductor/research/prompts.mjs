// Render only the reviewed pure text builders from the Mac 0.107.0 release.
// Every byte range is pinned. No entry point, app state, or external account is loaded.
import {createHash} from 'node:crypto'
import {readSync, openSync, closeSync, mkdirSync, writeFileSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {runInNewContext} from 'node:vm'
import assert from 'node:assert/strict'

const out = fileURLToPath(new URL('../.context/conductor/',import.meta.url))
const file=openSync('/Applications/Conductor.app/Contents/Resources/app.asar','r')
const read=(pos,size)=>{
  const data=Buffer.alloc(size)
  assert.equal(readSync(file,data,0,size,pos),size)
  return data
}
const header=read(0,16)
const entries=JSON.parse(read(16,header.readUInt32LE(12))).files.frontend.files.assets.files
const locs={}
function part(name,chunk,start,size,hash){
  const matches=Object.keys(entries).filter(k=>k.startsWith(chunk+'-')&&k.endsWith('.js'))
  assert.equal(matches.length,1)
  const resource=matches[0]
  const b=read(8+header.readUInt32LE(4)+Number(entries[resource].offset)+start,size)
  assert.equal(createHash('sha256').update(b).digest('hex'),hash,'Unrecognized '+name)
  locs[name]={resource,start,size,sha256:hash}
  return b.toString()
}
const p='ProviderModelsAPI',d='dialog'
const setup=part('setup',p,1637270,1454,'69f4d76b1997a9452e8f2f76d6f3bc69b6c5b03276e342165b26982638d9e237')
const actions=part('actions',p,1638725,17037,'99f17a0870e2eeaeb5fedf46ea167796182f2f3b1d571ecd9ea85e8e00e7b69b')
const prefs=part('preferences',d,278144,784,'0fb95e0a60f93f711b3e90f3cb88a56268900787963f4356807a64e8d2ccbae4')
const title=part('title',d,278959,761,'96dd736747594b4dc4bfc368b37e45cb6d443099b0639a53fc187332f84edd10')
const git=part('remote',d,661278,725,'4407fdb384109aae32ffc7b72d2e0f219e692f90da444c7383a06ec9efbd542a')
const local=part('local',d,665274,581,'6d44106c63fac8ef79f39b9e79b82c4a91d36be099ab32ace67e6e15380b4849')
const merge=part('merge',d,664458,167,'30e97501989d32f995d6ea51e4aaee2143f0208f305af59c4aff163ee72b759d')
const team=part('team',p,2315752,5814,'69814669e525c88a1de9d63359465526bcdf0b2ca0de60b856bc40eb063d5886')
const issue=part('issue',p,627584,405,'71a8ee1eb00d8f8c8d58e2d76d50680dcaf1d5b2c80564a9a4fd21258cc7e9ee')
function literal(start,end){
  const raw=read(8+header.readUInt32LE(4)+Number(entries[locs.local.resource].offset)+start,end-start)
  return raw.toString().match(/commitAgentInstruction:`([^`]+)`/)[1]
}
const commitLocal=literal(664302,664458),commitRemote=literal(663620,663766)
closeSync(file)
assert.equal(commitRemote,'Commit and push all changes')
assert.equal(commitLocal,'Commit all changes')
// The original imports d4 as Sa and p4 as vi. Nm prefixes a local MCP name.
const builders=runInNewContext(
  '"use strict";'+prefs+';var '+title+',Sa=d4,vi=p4,Nm=x=>"mcp__conductor_app__"+x;var '+
  setup+';'+actions.slice(0,-1)+';var '+git+';({nF,hje,gje,Sa,nU,rU,local:{'+local+','+merge+'}})',
  Object.create(null),{timeout:1000,contextCodeGeneration:{strings:false,wasm:false}})
const {nF,hje,gje,Sa,nU,rU}=builders
const {Ynt,j3}=runInNewContext('"use strict";'+team+';'+issue+';({Ynt,j3})',
  Object.create(null),{timeout:1000,contextCodeGeneration:{strings:false,wasm:false}})
const all=[]
function add(section,name,text,source,explanation){
  assert.ok(typeof text==='string'&&text.trim(),name)
  all.push({section,name,source,explanation,text})
}
const branch='demo/search',remoteName='origin',targetBranch='main'
const base={branch,remoteName,targetBranch,isDraft:false,agentType:'codex',hasLinkPullRequestTool:true}
const getPR=extra=>nF.doCreatePR({...base,...extra})
const action=(name,text,why)=>add('Delivery',name,text,'actions',why)
const context=(name,text,why)=>add('Context',name,text,'actions',why)
add('Context','Chat tab',nF.doGenerateSessionTitle('Explain slow search on the dashboard.'),'title','First-message example. The result is a short topic label.')
context('Branch suggestion',hje({branchPrefix:'demo/'}),'Prefix demo/. The prompt can return a no-title sentinel.')
context('Branch without prefix',hje({}),'No branch prefix supplied.')
add('Context','Repository preferences',Sa('Use the project test command.'),'preferences','Sample preference supplied to the local formatter.')
add('Context','Cloud preferences',Sa({organization:'Follow team conventions.',user:'Summarize test output.'}),'preferences','Both organization and user strings supplied. The cloud service itself was not tested.')
add('Context','GitHub issue attachment',j3({number:17,title:'Search is slow',state:'open',html_url:'https://example.invalid/web/issues/17',labels:[{name:'performance'}],body:'Search takes ten seconds on the dashboard.'}),'issue','Synthetic issue and URL. This is attachment content, separate from the user request.')
const mention='Build a report using @⟦Example⟧(artifact:demo-report).'
const expanded=Ynt(mention,[{slug:'demo-report',title:'Example',instructions:'Compare the two runs.'}])
assert.ok(expanded.includes('<team_artifact_template')&&expanded.includes('Compare the two runs.'))
assert.ok(Ynt(mention,[]).includes('conductor artifact new'))
add('Context','Team template mention',expanded,'team','A synthetic team template, rendered by the team mention formatter. The local artifact skill supports a narrower interface. No team service was called.')
context('Linked folders',nF.contextLinkedDirectories(['/example/design','/example/docs']),'Synthetic directory names.')
context('File undo',nF.contextFileReverted('src/search.ts'),'Example when the user undoes edits to one file.')
context('After merge',nF.contextBranchContinuedAfterMerge({branchName:'demo/next',remoteName,targetBranch}),'Example when continuing on a fresh branch.')
context('Cloud workspace',nF.contextCloudEnvironment({sandboxProvider:'vercel',workspaceApiAccessEnabled:true,githubStackedPrsEnabled:true,configuredHarnesses:['claude','codex','cursor']}),'Conditional frontend text only. All three optional paths are enabled.')
add('Setup','Configure project',nF.doCreateSetupScript(),'setup','Instructions for inspecting a repository and saving its settings.')
add('Setup','Repair setup',nF.doFixSetupScript({setupScript:'pnpm install',logs:'[example setup failure]'}),'actions','Illustrative command and log.')
add('Delivery','Commit and push',commitRemote,'remote','GitHub action, before optional repository scoping. Literal at byte 663694.')
add('Delivery','Local commit',commitLocal,'local','Local-only Git action. Literal at byte 664346.')
action('Create PR · Codex',getPR({}),'Default example with linking enabled.')
action('Create PR · Claude',getPR({agentType:'claude'}),'The Claude variant requests the workspace diff tool.')
action('Draft',getPR({isDraft:true}),'Compare the stated draft intent with the generated command.')
action('With title and body',getPR({prTitle:'Reduce search latency',prDescription:'Reuse the index.',templateContent:'[should not appear]'}),'A supplied description suppresses template insertion.')
action('With template',getPR({templateContent:'## Changes\n\n## Tests'}),'The application locates the first available template.')
action('No link tool',getPR({hasLinkPullRequestTool:false}),'No explicit linking step.')
action('Multiple repositories',nF.doCreatePRs({pullRequests:[{...base,directory:'web'},{...base,directory:'api',targetBranch:'develop'}]}),'One per checkout, with cross-links and directory-qualified linking.')
action('Ship it',getPR({babysit:true}),'The ordinary creation prompt plus the monitor and merge policy.')
action('Ship it · appended policy',gje,'Exact policy fragment appended to the creation prompt.')
action('Ship it · preferences',getPR({babysit:true,userPreferences:'Use the title convention.',shipItPreferences:'Stop for design changes.'}),'Two synthetic settings show placement and precedence.')
action('Review',nF.doCodeReview({remoteName,parentBranch:targetBranch}),'Review request.md. The app can start a separate review chat.')
action('Fix checks',nF.doFixErrors({}),'The other attachments carry diagnostics. This is only the instruction file.')
for(const useRebase of [false,true]){
  const op=useRebase?'Rebase':'Merge'
  for(const isLocal of [false,true]){
    const name=op+(isLocal?' · local':' · GitHub')
    const source=isLocal?'local':'remote'
    const conflict=isLocal?builders.local.resolveMergeConflictsAgentInstruction:nU
    const reconcile=isLocal?builders.local.reconcileAgentInstruction:rU
    add('Conflicts',name,nF.doResolveMergeConflicts({actionInstruction:conflict({targetBranch,useRebase})}),source,'Standalone conflict action. No repository preferences.')
    for(const hasUncommittedChanges of [false,true]){
      add('Sync',name+(hasUncommittedChanges?' · dirty':' · clean'),reconcile({remoteName,targetBranch,useRebase,hasUncommittedChanges}),source,'Reconcile action. The branch and remote are fixture values.')
    }
  }
}
add('Delivery','Merge into local target',builders.local.mergeAgentInstruction('main'),'merge','Local-only repository. The GitHub merge control has a separate application path.')
assert.ok(getPR({babysit:true}).includes(gje))
assert.ok(!getPR({}).includes(gje))
assert.ok(!getPR({prDescription:'given',templateContent:'omitted'}).includes('omitted'))
assert.ok(!getPR({hasLinkPullRequestTool:false}).includes('LinkPullRequest'))
assert.ok(getPR({agentType:'claude'}).includes('mcp__conductor_app__GetWorkspaceDiff'))
assert.ok(getPR({isDraft:true}).includes('draft PR'))
assert.equal(all.length,new Set(all.map(x=>x.section+'/'+x.name)).size)
mkdirSync(out,{recursive:true})
writeFileSync(out+'action-prompts.json',JSON.stringify({version:'0.107.0',sources:locs,prompts:all},null,2)+'\n')
console.log(all.length,'rendered prompts and fragments')
