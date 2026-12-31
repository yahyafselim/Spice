// Run from the checkout with node Tests/StudioMotion.cjs. No audio device or model needed.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const source = fs.readFileSync("Studio/studio.js", "utf8");
function section(start, end) {
  const a = source.indexOf(start), b = source.indexOf(end, a);
  assert(a >= 0 && b > a);
  return source.slice(a, b);
}
const script = section("const byId", "function showFailure") +
  section("function setCanvas", "const view =") +
  section("const paint =", "let answer;") +
  "globalThis.api = {drawOrb, speechEnvelope, scene, state};";
const noop = () => {};
function test(refresh) {
  const layers = [{style:{}}, {style:{}}];
  const player = {paused:false, currentTime:0};
  const motion = {matches:false};
  const radii = [];
  const ctx = {
    setTransform:noop, clearRect:noop, fillRect:noop, fill:noop, beginPath:noop,
    arc(x,y,r) { if (r > 10 && this.globalAlpha === 1) radii.push(r); },
    createRadialGradient:() => ({addColorStop:noop}),
  };
  const canvas = {clientWidth:480, clientHeight:300, getContext:()=>ctx,
    getBoundingClientRect:()=>({width:480,height:300})};
  const observer = class {observe() {}};
  const run = vm.createContext({
    Uint8Array, atob, devicePixelRatio:2, requestAnimationFrame:noop, matchMedia:()=>motion,
    ResizeObserver:observer, IntersectionObserver:observer,
    document:{querySelectorAll:()=>layers, getElementById:id=>id==="orb"?canvas:player},
  });
  vm.runInContext(script, run);
  const {drawOrb, scene, state, speechEnvelope} = run.api;
  const wav = Buffer.alloc(44 + 1920);
  wav.writeUInt32LE(16,16);
  wav.write('data',36);
  wav.writeUInt32LE(1920,40);
  wav.fill(31,44+960);
  assert.deepEqual(Array.from(speechEnvelope(wav.toString("base64"))), [0,1]);
  vm.runInContext("voiceLevels = [1,1]",run);
  for (let i=0; i<refresh*6; i++) {
    scene.phase = i < refresh*2 ? "synthesizing" : i < refresh*4 ? "speaking" : "ready";
    drawOrb(i*1000/refresh);
    assert.equal(layers[0].style.opacity, scene.warmth.toFixed(3));
    assert.equal(layers[1].style.opacity, layers[0].style.opacity);
  }
  const jump = Math.max(...radii.slice(1).map((r,i)=>Math.abs(r-radii[i])));
  assert(jump < 4, 'Abrupt radius change: '+jump);
  assert(radii.length > 230 && radii.length < 300);
  motion.matches = true;
  drawOrb(6100);
  const count = radii.length;
  drawOrb(6200);
  assert.equal(radii.length,count);
  assert.equal(scene.warmth, .22);
  state.page = "settings";
  motion.matches = false;
  drawOrb(6300);
  assert.equal(radii.length,count);
  console.log(refresh+"Hz simulation passed, largest radius step "+jump.toFixed(2)+" CSS pixels");
}
test(60);
test(120);
