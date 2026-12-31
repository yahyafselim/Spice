const fs = require("node:fs"), assert = require("node:assert/strict"), vm = require("node:vm");
const root = process.argv[2] ?? "Studio";
const html = fs.readFileSync(root+"/index.html","utf8");
const js = fs.readFileSync(root+"/studio.js","utf8");
for (const mode of ["deep","everyday"]) {
  const options = html.split('<select id="'+mode+'-context"')[1].split('</select>')[0];
  assert.ok(options.includes('value="balanced" selected'));
  assert.equal(options.includes('value="maximum"'),mode==="everyday");
}
const el = {}, calls = [];
const env = vm.createContext({
  byId:k=>el[k]??={}, post:(...args)=>calls.push(args), updateSelection(){}, updateControls(){},
  event:"selection", text:"MLX", data:{deepContext:"extended",everydayContext:"maximum",deepTokens:49152,everydayTokens:65536}
});
function section(start,end) {
  const a = js.indexOf(start), b = js.indexOf(end,a);
  assert(a >= 0 && b > a);
  return js.slice(a,b);
}
vm.runInContext(section('const capacities =','function selectionBytes') +
  section('  if (event === "selection")','  if (event === "loadingModel")') +
  section('byId("deep").onchange =','byId("research").onchange ='),env);
assert.equal(el.prompt.maxLength,56000);
el.deep.checked = true;
el.deep.onchange();
assert.equal(el.prompt.maxLength,42000);
assert.equal(el["deep-capacity"].textContent,"48K");
el["deep-context"].value = "balanced";
el["deep-context"].onchange();
assert.equal(calls[0][1].mode,"balanced");
assert.equal(calls[0][1].deep,true);
console.log("Context settings and mode switching passed");
