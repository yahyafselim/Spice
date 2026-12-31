// Exercise the examples that ship to the model directly from the skill files.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const root = process.argv[2] || path.join(__dirname,'../Skills')
const read = id => fs.readFileSync(path.join(root,id,'SKILL.md'),'utf8')
function example(id,name,globals={}) {
  const source = read(id).match(new RegExp('^function '+name+'\\(.*?^}', 'ms'))
  assert.ok(source,name)
  return vm.runInNewContext('('+source[0]+')',globals)
}
for (const id of ['accessibility','design-engineering']) {
  for (const [,script] of read(id).matchAll(/<script>(.*?)<\/script>/gs)) new vm.Script(script)
}
const ratio = example('ui-audit','ratio')
assert.equal(ratio([255,255,255],[0,0,0]),21)
assert.equal(ratio([128,128,128],[128,128,128]),1)
assert.ok(ratio([255,255,255],[119,119,119]) < 4.5)
const el = {}
example('motion-design','amount',{matchMedia:()=>({matches:true})})(el,42)
assert.equal(el.textContent,'42')
const result = {}
const move = example('design-engineering','move',{result})
const list = {children:[],insertBefore(item,ref){
  this.children.splice(this.children.indexOf(item),1)
  this.children.splice(ref ? this.children.indexOf(ref) : this.children.length,0,item)
}}
for(const id of [1,2,3]) list.children.push({id,parentElement:list,
  get nextSibling(){return list.children[list.children.indexOf(this)+1] || null}})
const item = list.children[1]
let focused = 0
const button = {focus(){focused++}}
for (const delta of [1,1,-1,-1,-1]) move(item,delta,button)
assert.equal(focused,3)
assert.deepEqual(list.children.map(x=>x.id),[2,1,3])
assert.equal(result.textContent,'Position 1 of 3')
console.log('UI skill examples passed')
