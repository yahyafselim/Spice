const byId = (id) => document.getElementById(id);
const element = (tag, name, text) => {
  const node = document.createElement(tag);
  if (name) node.className = name;
  if (text !== undefined) node.textContent = text;
  return node;
};

const state = {page: "overview", phase: "ready", busy: false, events: [], graph: {nodes: [], edges: [], urls: {}}};
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
const appearance = {
  ready:         {seconds: 20, swing: .24, still: .22},
  micStarting:   {seconds: 12, swing: .28, still: .32},
  listening:     {seconds: 10, swing: .32, still: .35},
  transcribing:  {seconds:  8, swing: .38, still: .43},
  researching:   {seconds:  8, swing: .36, still: .28},
  working:       {seconds: 4.4, swing: .47, still: .44},
  synthesizing:  {seconds:  6, swing: .39, still: .58},
  speaking:      {seconds:  4, swing: .44, still: .74},
  failed:        {seconds: 20, swing:   0, still: .50},
};
const ambientTints = document.querySelectorAll(".ambient-tint");
const scene = {phase: "ready", warmth: .25, angle: -1, last: 0, speed: 1 / 20, tint: ""};
function approach(value, target, elapsed, duration) {
  return reducedMotion.matches ? target : value + (target - value) * (1 - Math.exp(-elapsed / duration));
}
let failureTimer;
const displayPhase = () => failureTimer ? "failed" : state.phase === "wakeListening" ? "listening" : state.phase;
const statusText = {
  ready: "Local", micStarting: "Opening microphone", listening: "Listening", transcribing: "Transcribing",
  researching: "Researching", working: "Thinking", synthesizing: "Preparing audio",
  speaking: "Speaking", failed: "Spice hit an error",
};
function updateStatus() {
  scene.phase = displayPhase();
  if (document.documentElement.dataset.mood !== scene.phase) {
    document.documentElement.dataset.mood = scene.phase;
  }
  document.querySelector(".voice").dataset.phase = scene.phase;
  const status = byId("connection-text");
  const label = statusText[scene.phase];
  if (status.textContent !== label) status.textContent = label;
}
function tintFrame(now) {
  const tone = appearance[scene.phase];
  const elapsed = Math.min(70, Math.max(0, now - scene.last));
  scene.last = now;
  scene.speed = approach(scene.speed, 1 / tone.seconds, elapsed, 480);
  scene.angle += elapsed * Math.PI * 2 * scene.speed / 1000;
  const warmth = reducedMotion.matches ? tone.still : .5 + Math.sin(scene.angle) * tone.swing;
  scene.warmth = approach(scene.warmth, warmth, elapsed, 420);
  // Vary only layer opacity. Inherited palette changes invalidate the entire interface.
  const tint = scene.warmth.toFixed(3);
  if (scene.tint !== tint) {
    scene.tint = tint;
    for (const layer of ambientTints) layer.style.opacity = tint;
  }
  return elapsed;
}
function showFailure(text, target = "notice") {
  const notice = byId(target);
  notice.textContent = text;
  notice.dataset.error = "true";
  clearTimeout(failureTimer);
  failureTimer = setTimeout(() => {
    failureTimer = undefined;
    updateStatus();
  }, 3400);
  updateStatus();
}
const post = (action, data = {}) => window.webkit.messageHandlers.spice.postMessage({action, ...data});

const selectedNotes = new Set();
const capacities = {everyday: 32768, deep: 32768};
const currentCapacity = () => capacities[byId("deep").checked ? "deep" : "everyday"];
function refreshLimits() {
  byId("prompt").maxLength = 14000 * (currentCapacity() / 16384);
  updateSelection();
}


function selectionBytes(names) {
  const parts = new Set();
  for (const name of names) {
    for (const part of state.graph.sections?.[name] ?? [name]) parts.add(part);
  }
  let total = 0;
  for (const part of parts) total += state.graph.bytes?.[part] ?? 0;
  return total;
}

function toggleNote(name) {
  if (state.busy) return;
  if (selectedNotes.has(name)) selectedNotes.delete(name);
  else {
    if (selectionBytes([...selectedNotes, name]) > currentCapacity()) {
      byId("selection-count").textContent = `That would exceed ${currentCapacity()/1024} KiB. Select a smaller section or remove a note.`;
      return;
    }
    selectedNotes.add(name);
    selectionStart = performance.now();
  }
  updateSelection();
}

function updateSelection() {
  updateActivePaths();
  const count = selectedNotes.size;
  byId("selection-count").textContent = count
    ? `${count} selected · ${(selectionBytes(selectedNotes) / 1024).toFixed(1)} of ${currentCapacity()/1024} KiB`
    : `Select notes for your next message · ${currentCapacity()/1024} KiB combined`;
  byId("clear-notes").disabled = state.busy || !count;
  for (const button of byId("graph-links").children) {
    button.setAttribute("aria-pressed", String(selectedNotes.has(button.textContent)));
    button.disabled = state.busy;
  }
  const list = byId("selected-notes");
  list.hidden = !count;
  list.replaceChildren(...Array.from(selectedNotes, name => {
    const button = element("button", "quiet", name + " ×");
    button.type = "button";
    button.disabled = state.busy;
    button.setAttribute("aria-label", "Remove " + name);
    button.onclick = () => toggleNote(name);
    return button;
  }));
}

function clearNotes() {
  selectedNotes.clear();
  updateSelection();
}

byId("clear-notes").onclick = clearNotes;

const vaultAccess = new Set();
const pulses = new Map();
const selectionRoutes = new Map();
let selectionStart = 0;
let selectionDepth = 0;
let activePaths = [];
let activeNodes = new Set();

function updateActivePaths() {
  const {nodes, edges} = state.graph;
  const neighbors = new Map(nodes.map(name => [name, []]));
  for (const [a, b] of edges) {
    neighbors.get(a)?.push(b);
    neighbors.get(b)?.push(a);
  }
  const root = graphHub(nodes);
  const parent = new Map([[root, null]]);
  const queue = [root];
  for (const name of queue) {
    for (const adjacent of neighbors.get(name) ?? []) {
      if (parent.has(adjacent)) continue;
      parent.set(adjacent, name);
      queue.push(adjacent);
    }
  }
  // Each child has one parent, so shared trunks are illuminated only once.
  selectionRoutes.clear();
  selectionDepth = 0;
  for (const target of selectedNotes) {
    if (!neighbors.has(target)) continue;
    const path = [target];
    while (parent.get(path[0])) path.unshift(parent.get(path[0]));
    const detached = path[0] !== root;
    if (detached) path.unshift(root);
    selectionDepth = Math.max(selectionDepth, path.length - 1);
    path.forEach((name, depth) => selectionRoutes.set(name, {
      from: path[depth - 1], depth, detached: detached && depth > 0
    }));
  }
  activeNodes = new Set();
  activePaths = [];
  const routes = [];
  for (const target of new Set([...vaultAccess, ...pulses.keys()])) {
    if (!neighbors.has(target)) continue;
    const route = [target];
    let step = target;
    while (parent.get(step)) {
      const previous = parent.get(step);
      if (!activeNodes.has(step)) activePaths.push([previous, step]);
      activeNodes.add(step);
      route.unshift(previous);
      step = previous;
    }
    if (step === root) activeNodes.add(step);
    routes.push(route.join(" → "));
  }
  const status = byId("graph-access");
  status.textContent = routes.join(" · ");
  status.hidden = !routes.length;
  for (const link of byId("graph-links").children) {
    link.classList.toggle("active-note", activeNodes.has(link.textContent));
  }
}

function pulseNote(name) {
  clearTimeout(pulses.get(name));
  pulses.set(name, setTimeout(() => {
    pulses.delete(name);
    updateActivePaths();
  }, 1600));
  updateActivePaths();
}

function renderGraphLinks() {
  const {nodes, edges} = state.graph;
  byId("graph-count").textContent = nodes.length + " notes · " + edges.length + " links";
  byId("graph-links").replaceChildren(...nodes.map((note) => {
    const link = element("button", "", note);
    link.type = "button";
    link.onclick = () => toggleNote(note);
    return link;
  }));
}

function setCanvas(canvas, bounds = canvas.getBoundingClientRect()) {
  const ratio = Math.min(2, devicePixelRatio || 1);
  const width = Math.round(bounds.width * ratio);
  const height = Math.round(bounds.height * ratio);
  if (canvas.width !== width || canvas.height !== height) {
    canvas.width = width;
    canvas.height = height;
  }
  const context = canvas.getContext("2d");
  context.setTransform(ratio, 0, 0, ratio, 0, 0);
  return [context, bounds.width, bounds.height];
}

const view = {yaw: -.45, pitch: -.27, drag: null, moved: false};
let graphPositions = new Map();
let graphFrame = 0;
let graphTime = 0;

function project(point, width, height) {
  const [x, y, z] = point;
  const cosY = Math.cos(view.yaw), sinY = Math.sin(view.yaw);
  const cosX = Math.cos(view.pitch), sinX = Math.sin(view.pitch);
  const horizontal = x * cosY + z * sinY;
  const front = -x * sinY + z * cosY;
  const vertical = y * cosX - front * sinX;
  const depth = y * sinX + front * cosX;
  const zoom = 3.8 / (3.8 - depth);
  const radius = Math.min(width * .36, height * .34);
  return {x: width / 2 + horizontal * radius * zoom * 1.14,
    y: height / 2 + vertical * radius * zoom, depth, zoom};
}

function pointOnArc(latitude, longitude) {
  const r = Math.cos(latitude);
  return [r * Math.cos(longitude), Math.sin(latitude), r * Math.sin(longitude)];
}

function graphHub(nodes) {
  return nodes.find(note => note === "SOUL") ?? nodes.find(note => note === "Home") ?? nodes[0];
}

function graphDrawOrder(hub) {
  return [...graphPositions].sort(([name, a], [other, b]) =>
    Number(name === hub) - Number(other === hub) || a.depth - b.depth);
}

let graphEnergy = 0;
function drawGraph(time = performance.now()) {
  const canvas = byId("graph-canvas");
  const [ctx, width, height] = setCanvas(canvas);
  if (width === 0 || height === 0) return;
  ctx.clearRect(0, 0, width, height);
  graphPositions = new Map();
  const {nodes, edges} = state.graph;
  const hub = graphHub(nodes);
  const orbit = nodes.filter((node) => node !== hub);
  if (!hub) return;

  const engaged = activeNodes.size > 0 || ["working", "researching"].includes(state.phase);
  const still = reducedMotion.matches;
  graphEnergy += (Number(engaged) - graphEnergy) * (still ? 1 : engaged ? .22 : .07);
  const breath = still ? .5 : .5 - .5 * Math.cos(time * .0011);
  const light = .06 + .28 * breath + .56 * graphEnergy;
  const reach = Math.min(width, height) * .72;
  const ambient = ctx.createRadialGradient(width / 2, height / 2, 0, width / 2, height / 2, reach);
  ambient.addColorStop(0, `rgba(255,145,99,${light * .37})`);
  ambient.addColorStop(.5, `rgba(116,153,255,${light * .28})`);
  ambient.addColorStop(1, "rgba(116,153,255,0)");
  ctx.fillStyle = ambient;
  ctx.fillRect(0, 0, width, height);

  // Perspective makes the linked notes' depth visible as the graph rotates.
  for (const latitude of [-.57, 0, .57]) {
    ctx.strokeStyle = latitude === 0 ? "#694b5b75" : "#543d4e66";
    ctx.lineWidth = .9;
    ctx.beginPath();
    for (let i = 0; i <= 72; i += 1) {
      const p = project(pointOnArc(latitude, i * Math.PI / 36), width, height);
      if (!i) ctx.moveTo(p.x, p.y);
      else ctx.lineTo(p.x, p.y);
    }
    ctx.stroke();
  }
  for (const angle of [0, Math.PI / 3, 2 * Math.PI / 3]) {
    ctx.strokeStyle = "#543d4e66";
    ctx.beginPath();
    for (let i = 0; i <= 72; i += 1) {
      const phase = i * Math.PI / 36;
      const p = project([Math.cos(angle) * Math.cos(phase), Math.sin(phase), Math.sin(angle) * Math.cos(phase)], width, height);
      if (!i) ctx.moveTo(p.x, p.y);
      else ctx.lineTo(p.x, p.y);
    }
    ctx.stroke();
  }

  graphPositions.set(hub, project([0, 0, 0], width, height));
  orbit.forEach((note, index) => {
    const y = 1 - 2 * (index + .5) / orbit.length;
    const horizontal = Math.sqrt(1 - y * y);
    const phase = index * Math.PI * (3 - Math.sqrt(5)) + .8;
    graphPositions.set(note, project([Math.cos(phase) * horizontal, y, Math.sin(phase) * horizontal], width, height));
  });

  // Static topology stays muted. Draw the actual paths over it, outward from SOUL.
  function drawEdge([from, to], active) {
    const a = graphPositions.get(from), b = graphPositions.get(to);
    if (!a || !b) return;
    ctx.strokeStyle = active ? "#ffc184" : "#8395b462";
    ctx.lineWidth = active ? 2 : .85;
    ctx.shadowColor = "#ff995a";
    ctx.shadowBlur = active ? 7 + 6 * light : 0;
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.stroke();
    if (active && !reducedMotion.matches) {
      const t = (time / 1300) % 1;
      ctx.fillStyle = "#fff5d5";
      ctx.beginPath();
      ctx.arc(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, 2.5, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.shadowBlur = 0;
  }
  for (const edge of edges) drawEdge(edge, false);
  for (const edge of activePaths) drawEdge(edge, true);

  // One pulse travels outward, splitting at branch points. Dashed rays
  // indicate a context selection without a corresponding vault link.
  const elapsed = Math.max(0, time - selectionStart);
  const beat = still ? .6 : .5 + .5 * Math.cos(elapsed * .004);
  const wave = (elapsed / 440) % (selectionDepth + 1);
  ctx.save();
  ctx.lineCap = "round";
  for (const [name, {from, depth, detached}] of selectionRoutes) {
    if (!depth) continue;
    const a = graphPositions.get(from), b = graphPositions.get(name);
    const gradient = ctx.createLinearGradient(a.x, a.y, b.x, b.y);
    gradient.addColorStop(0, from === hub ? "#ffad68" : "#88baff");
    gradient.addColorStop(1, selectedNotes.has(name) ? "#ffc184" : "#88baff");
    ctx.setLineDash(detached ? [5, 7] : []);
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.strokeStyle = gradient;
    ctx.globalAlpha = .14 + .08 * beat;
    ctx.lineWidth = 8;
    ctx.stroke();
    ctx.globalAlpha = 1;
    ctx.shadowColor = "#729dff";
    ctx.shadowBlur = 9 + 5 * beat;
    ctx.lineWidth = 2.2;
    ctx.stroke();
    const t = wave - depth + 1;
    if (!still && t >= 0 && t < 1) {
      ctx.shadowColor = "#ffc184";
      ctx.fillStyle = "#fff5d5";
      ctx.beginPath();
      ctx.arc(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, 3, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.shadowBlur = 0;
  }
  ctx.restore();

  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  for (const [name, p] of graphDrawOrder(hub)) {
    const isHub = name === hub;
    const active = activeNodes.has(name);
    const linked = selectionRoutes.has(name);
    const selected = selectedNotes.has(name);
    const radius = (isHub ? 7 : selected ? 6 : linked ? 5 : 4) * p.zoom;
    const shimmer = still ? .5 : .5 + .5 * Math.sin(time * .0016 + p.depth * 5);
    const halo = radius * (linked ? 5 + beat : isHub ? 5 : 4);
    const tint = selected ? "255,193,132" : linked && !isHub ? "114,157,255" : active || linked ? "255,158,80" : "132,181,255";
    const glow = ctx.createRadialGradient(p.x, p.y, 0, p.x, p.y, halo);
    const brightness = linked ? .75 + .2 * beat : active ? .8 : light * (.18 + .65 * shimmer);
    glow.addColorStop(0, `rgba(${tint},${brightness})`);
    glow.addColorStop(1, `rgba(${tint},0)`);
    ctx.fillStyle = glow;
    ctx.fillRect(p.x - halo, p.y - halo, halo * 2, halo * 2);
    const ink = selected ? "#ffedc9" : linked && !isHub ? "#c4deff" : "#ffe4af";
    ctx.fillStyle = linked || active ? ink : "#abc2e2";
    ctx.shadowColor = `rgb(${tint})`;
    ctx.shadowBlur = linked || active ? 14 : 0;
    ctx.beginPath();
    ctx.arc(p.x, p.y, radius, 0, Math.PI * 2);
    ctx.fill();
    ctx.shadowBlur = 0;
    const labelAt = p.y + (isHub ? 21 : 15) * p.zoom;
    ctx.font = `${isHub ? 650 : 550} ${12 * p.zoom}px -apple-system, sans-serif`;
    ctx.strokeStyle = "#19151b";
    ctx.lineWidth = 3;
    ctx.strokeText(name, p.x, labelAt, Math.min(134, width * .25));
    ctx.fillStyle = linked || active ? ink : "#c7d2e5";
    ctx.fillText(name, p.x, labelAt, Math.min(134, width * .25));
  }
}

function animateGraph(now) {
  if (state.page === "brain" && !document.hidden && now - graphFrame >= 32) {
    if (!view.drag && !view.moved && !reducedMotion.matches) {
      view.yaw += Math.min(now - graphTime, 100) * .00013;
    }
    graphFrame = now;
    drawGraph(now);
  }
  graphTime = now;
  requestAnimationFrame(animateGraph);
}

function attachGraphControls() {
  const canvas = byId("graph-canvas");
  canvas.addEventListener("pointerdown", (event) => {
    canvas.setPointerCapture(event.pointerId);
    view.drag = {x: event.clientX, y: event.clientY, moved: false};
  });
  canvas.addEventListener("pointermove", (event) => {
    if (!view.drag) return;
    const dx = event.clientX - view.drag.x;
    const dy = event.clientY - view.drag.y;
    if (Math.abs(dx) + Math.abs(dy) > 2) {
      view.drag.moved = true;
      view.moved = true;
      view.yaw += dx * .009;
      view.pitch = Math.max(-1.45, Math.min(1.45, view.pitch + dy * .009));
    }
    view.drag.x = event.clientX;
    view.drag.y = event.clientY;
  });
  canvas.addEventListener("pointerup", (event) => {
    const moved = view.drag?.moved;
    view.drag = null;
    if (moved) return;
    const rect = canvas.getBoundingClientRect();
    const x = event.clientX - rect.left, y = event.clientY - rect.top;
    const hub = graphHub(state.graph.nodes);
    const candidates = graphDrawOrder(hub).reverse();
    const note = candidates.find(([name, p]) => Math.hypot(p.x - x, p.y - y) < (name === hub ? 24 : 15) * p.zoom);
    if (note) toggleNote(note[0]);
  });
  canvas.addEventListener("pointercancel", () => { view.drag = null; });
  canvas.addEventListener("keydown", (event) => {
    const terms = {ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1]};
    const move = terms[event.key];
    if (!move) return;
    event.preventDefault();
    view.moved = true;
    view.yaw += move[0] * .13;
    view.pitch = Math.max(-1.45, Math.min(1.45, view.pitch + move[1] * .13));
  });
  byId("reset-graph").addEventListener("click", () => {
    Object.assign(view, {yaw: -.45, pitch: -.27, moved: false});
    drawGraph();
  });
}

const paint = Array.from({length: 170}, (_, index) => ({
  angle: index * 2.399963, arc: (Math.sin(index * 115.7) + 1) * .5,
  weight: .42 + ((index * 19) % 17) / 15,
  spin: .1 + index % 9 / 27,
}));
// Kokoro emits mono 24 kHz PCM16 WAV. Keep a 20 ms volume envelope
// and sample it by playback position so seeking and replay stay synchronized.
function speechEnvelope(encoded) {
  let wav;
  if (Uint8Array.fromBase64) {
    wav = Uint8Array.fromBase64(encoded);
  } else {
    const decoded = atob(encoded);
    wav = new Uint8Array(decoded.length);
    for (let i = 0; i < decoded.length; i++) wav[i] = decoded.charCodeAt(i);
  }
  const bytes = new DataView(wav.buffer, wav.byteOffset, wav.byteLength);
  const levels = [];
  for (let offset = 12; offset + 8 <= wav.length;) {
    const length = bytes.getUint32(offset + 4, true);
    const start = offset + 8;
    if (start + length > wav.length) break;
    if (bytes.getUint32(offset) === 0x64617461) { // "data"
      const samples = Math.floor(length / 2);
      for (let i = 0; i < samples; i += 480) {
        const end = Math.min(samples, i + 480);
        let power = 0;
        for (let j = i; j < end; j++) {
          const sample = bytes.getInt16(start + j * 2, true) / 32768;
          power += sample * sample;
        }
        const rms = Math.sqrt(power / (end - i));
        levels.push(Math.min(1, Math.sqrt(Math.max(0, rms - .004) * 6)));
      }
      break;
    }
    offset = start + length + length % 2;
  }
  return levels;
}

let voiceLevels = [];
let intensity = .22;
let nextFrame = 0;
let speechMix = 0;
let orbVisible = true;
let stillFrame = "";
const orbCanvas = byId("orb");
let orbBounds;
new ResizeObserver(([entry]) => { orbBounds = entry.contentRect; }).observe(orbCanvas);
new IntersectionObserver(([entry]) => { orbVisible = entry.isIntersecting; }).observe(orbCanvas);
function drawOrb(now) {
  requestAnimationFrame(drawOrb);
  if (document.hidden || now < nextFrame - 1) return;
  const visible = state.page === "overview" && orbVisible;
  // Align with refresh intervals instead of rounding 38 ms up to three 60 Hz frames.
  const fps = visible && !reducedMotion.matches && (scene.phase === "speaking" || speechMix > .02) ? 60 : 30;
  const interval = 1000 / fps;
  nextFrame = Math.max(nextFrame + interval, now + interval * .5);
  const elapsed = tintFrame(now);
  if (!visible) return;
  const canvas = orbCanvas;
  const phase = scene.phase;
  const key = reducedMotion.matches ? [phase, canvas.clientWidth, canvas.clientHeight, devicePixelRatio].join("/") : "";
  if (key && key === stillFrame) return;
  const [ctx, width, height] = setCanvas(canvas, orbBounds);
  if (!width || !height) return;
  stillFrame = key;
  let signal = ({ready: .24, micStarting: .32, listening: .57, transcribing: .58, researching: .51, working: .61, synthesizing: .69, speaking: .92, failed: .59})[phase] || .24;
  const speaking = phase === "speaking" && voiceLevels.length > 0 && !reducedMotion.matches;
  speechMix = approach(speechMix, speaking ? 1 : 0, elapsed, speaking ? 180 : 310);
  if (speaking) {
    const player = byId("player");
    const frame = Math.floor(player.currentTime * 50);
    const level = player.paused ? 0 : Math.max(voiceLevels[frame] ?? 0, voiceLevels[frame + 1] ?? 0);
    signal = .32 + level * .93;
  }
  const response = speaking ? (signal > intensity ? 72 : 145) + 150 * (1 - speechMix) : 330;
  intensity = approach(intensity, signal, elapsed, response);
  const t = reducedMotion.matches ? 0 : now / 1000;
  const x = width * .5, y = height * .49;
  const base = Math.min(width * .31, height * .386);
  const breath = Math.sin(t * 2.2) * .02 * (1 - speechMix);
  const radius = base * (.93 + intensity * .18 - speechMix * .05 + breath);
  const warm = scene.warmth;
  const failed = phase === "failed";
  ctx.clearRect(0, 0, width, height);

  function glow(colors, opacity) {
    const reach = Math.min(radius * 1.75, y, width * .5);
    const gradient = ctx.createRadialGradient(x, y, radius * .35, x, y, reach);
    gradient.addColorStop(0, colors[0]);
    gradient.addColorStop(.54, colors[1]);
    gradient.addColorStop(1, colors[2]);
    ctx.globalAlpha = opacity * (1 + speechMix * (intensity * .39 - .48));
    ctx.fillStyle = gradient;
    ctx.fillRect(0, 0, width, height);
  }

  if (failed) {
    glow(["#ff606987", "#be354033", "#be354000"], 1);
  } else {
    glow(["#729dff69", "#376fe732", "#376fe700"], 1 - warm);
    glow(["#ffad6869", "#da663332", "#da663300"], warm);
  }

  function sphere(colors, opacity) {
    const gradient = ctx.createRadialGradient(x - radius * .24, y - radius * .25, 0, x, y, radius * 1.1);
    const stops = [0, .23, .6, .87, 1];
    for (const [index, color] of colors.entries()) gradient.addColorStop(stops[index], color);
    ctx.globalAlpha = opacity;
    ctx.fillStyle = gradient;
    ctx.beginPath();
    ctx.arc(x, y, radius * 1.1, 0, Math.PI * 2);
    ctx.fill();
  }

  if (failed) {
    sphere(["#fff1ec", "#ffa5a1", "#e24c61", "#852436", "#85243600"], 1);
  } else {
    sphere(["#eef8ff", "#a7d2ff", "#427de7", "#274983", "#24458600"], 1);
    sphere(["#fff1d2", "#ffbd7f", "#e77544", "#95462e", "#95462e00"], warm);
  }
  ctx.globalAlpha = 1;
  ctx.globalCompositeOperation = "screen";
  for (const spark of paint) {
    const angle = spark.angle + t * spark.spin * (spark.arc > .6 ? -.12 : .2);
    const r = radius * (.17 + spark.arc * 1.27 + Math.sin(t * 1.9 + spark.angle) * .032);
    const flicker = .22 + .55 * (.5 + .5 * Math.sin(t * 2.6 + spark.angle * 1.9));
    const sparkle = spark.arc > .45 ? warm : 1 - warm;
    const color = failed ? "255, 128, 142" : (spark.arc > .45 ? "255, 168, 100" : "146, 196, 255");
    ctx.fillStyle = `rgba(${color}, ${flicker * (.22 + sparkle * .46)})`;
    ctx.beginPath();
    ctx.arc(x + Math.cos(angle) * r, y + Math.sin(angle) * r * .86,
      spark.weight * (spark.arc < .5 ? .82 : .54) * (.93 + intensity * .24), 0, Math.PI * 2);
    ctx.fill();
  }

  ctx.globalCompositeOperation = "source-over";
}

let answer;
let activeMode = "";
let voicePlaying = false;
const resumeWake = () => {
  if (byId("wake").checked && !state.busy && !voicePlaying) post("resumeWake");
};
let activityFilter = "all";
function addMessage(role, text) {
  const item = element("article", "message");
  item.dataset.role = role;
  item.append(element("strong", "", role === "user" ? "You" : "Spice"));
  const body = element("p", "", text);
  item.append(body);
  byId("messages").append(item);
  return body;
}

function followLatest(update, force = false) {
  const messages = byId("messages");
  const pinned = messages.scrollHeight - messages.clientHeight - messages.scrollTop < 24;
  update();
  if (pinned || force) messages.scrollTop = messages.scrollHeight;
}

function renderActivity() {
  const render = (rows) => rows.map(({event, text}) => {
    const row = element("div", "event");
    row.dataset.kind = event;
    const description = element("p");
    description.append(element("small", "", text));
    row.append(element("span", "event-icon", {model:"◈",tool:"⌘",voice:"♪",timing:"◷"}[event]), description);
    return row;
  });
  const recent = render(state.events.slice(0, 8));
  const filtered = render(state.events.filter(e => activityFilter === "all" || e.event === activityFilter));
  byId("recent-list").replaceChildren(...(recent.length ? recent : [element("p", "empty", "Model and tool activity appears here as Spice works.")]));
  byId("full-list").replaceChildren(...(filtered.length ? filtered : [element("p", "empty", "No activity to show yet.")]));

  byId("metric-tools").textContent = state.events.filter(e => e.event === "tool").length;
}
const reviews = new Map();
function renderEditReview(id, files, checks, canUndo) {
  const card = element("details", "edit-review");
  card.open = true;
  card.append(element("summary", "", "Workspace changes and checks"));
  const statuses = new Map();
  for (const file of files) {
    const row = element("details", "edit-file");
    const heading = element("summary", "", file.path + " · ");
    const status = element("span", "edit-status", file.status);
    status.dataset.conflict = String(file.status === "Changed outside this turn");
    statuses.set(file.path, status);
    heading.append(status);
    const patch = element("pre", "edit-diff");
    for (const line of file.diff) {
      const item = element("span", "", line + "\n");
      if (line.startsWith("+ ")) item.dataset.diff = "added";
      if (line.startsWith("- ")) item.dataset.diff = "removed";
      patch.append(item);
    }
    row.append(heading, patch);
    card.append(row);
  }
  for (const check of checks) {
    const row = element("details", "edit-check");
    row.append(element("summary", "", (/\.html$/i.test(check.path) ? "Layout · " : "Python · ") + check.path + " · " + check.status),
               element("pre", "edit-diff", check.output));
    card.append(row);
  }
  if (!checks.length) card.append(element("p", "field-help", "No checks ran."));
  const undo = element("button", "quiet undo-turn", "Undo this turn");
  undo.type = "button";
  undo.hidden = !canUndo;
  undo.onclick = () => {
    undo.disabled = true;
    post("undoTurn", {id});
  };
  const message = element("p", "field-help");
  message.setAttribute("role", "status");
  card.append(undo, message);
  reviews.set(id, {card, statuses, undo, message});
  followLatest(() => byId("messages").append(card));
}

setInterval(() => {
  if (state.busy || document.hidden) return;
  for (const [id, review] of reviews) {
    if (!review.undo.hidden) post("refreshEditReview", {id});
  }
}, 2500);

function updateControls() {
  byId("attach").disabled = state.busy;
  byId("attachments").querySelectorAll("button").forEach(button => { button.disabled = state.busy; });
  const deep = byId("deep").checked;
  for (const id of ["deep","ngram","everyday-context","deep-context","send","model","deep-model","workspace","new-chat","voice-preview"]) byId(id).disabled = state.busy;
  document.querySelectorAll(".lesson-button").forEach(button => { button.disabled = state.busy; });
  for (const review of reviews.values()) review.undo.disabled = state.busy || review.undo.dataset.finished === "true";
  const recording = state.phase === "listening";
  byId("mic").disabled = state.busy && !recording;
  byId("mic-label").textContent = recording ? "Finish recording" : "Talk to Spice";
  byId("stop").hidden = !state.busy;
  byId("send").hidden = state.busy;
  byId("speak").disabled = deep || state.busy;
  byId("background-wake").disabled = !byId("wake").checked;
  byId("connection-dot").dataset.online = "true";
  byId("voice-choice").disabled = deep || state.busy;
  byId("voice-preview").disabled = deep || state.busy || activeMode === "deep";
  const research = byId("research").checked;
  byId("effort-control").hidden = !deep;
  byId("effort").disabled = !deep || state.busy;
  byId("effort").options[0].text = research ? "Auto · Medium" : "Auto · Per turn";
  byId("research-options").hidden = !research;
  byId("clear-notes").disabled = state.busy || !selectedNotes.size;
  for (const id of ["graph-links", "selected-notes"]) {
    for (const button of byId(id).children) button.disabled = state.busy;
  }
  byId("voice-help").textContent = deep || activeMode === "deep" ? "Voice playback is available with the Everyday model." : "";
  byId("prompt-label").textContent = research ? "Question for Spice" : "Message";
  byId("prompt").placeholder = research ? "What should Spice find out?" : "Message Spice…";
  for (const id of ["research", "research-query", "search-port", "wiki-contact"]) byId(id).disabled = state.busy;
  byId("metric-tokens").textContent = research ? "Research" : (deep ? "Deep Thinking" : "Everyday");
  byId("voice-status").textContent = deep || activeMode === "deep" ? "Available in Everyday" : "Kokoro";
  updateStatus();
}
window.spiceReceive = ({event, text, ...data}) => {
  if (["tool","model","voice","timing"].includes(event)) {
    state.events.unshift({event, text});
    state.events.length = Math.min(state.events.length, 100);
    renderActivity();
  }
  if (event === "contextInspection") {
    const panel = byId("context-inspection");
    panel.hidden = false;
    if (data.measured) {
      byId("context-caption").textContent = byId("context-caption").textContent.replace("~", "");
    }
    const stats = element("p", "", `~${data.saved.toLocaleString()} input tokens removed · up to ${data.output.toLocaleString()} output tokens`);
    panel.replaceChildren(stats);
    if (data.effort) byId("metric-route").textContent = data.effort;
    if (data.thinkingSuppressed) {
      byId("preview-text").dataset.skipped = "true";
      updatePreview();
    }
    if (data.backendOptions) panel.append(element("p", "", data.backendOptions));
    if (data.tools?.length) panel.append(element("p", "", "Available tools · " + data.tools.join(", ")));
    function group(label, entries) {
      if (!entries.length) return;
      const list = element("ul");
      for (const entry of entries) list.append(element("li", "", entry));
      panel.append(element("strong", "", label), list);
    }
    group("Included in this request", ["System instructions and current request", ...data.retained,
      ...new Set(data.recalls.map(name => "Prescience · " + name))]);
    const removed = [...data.removed];
    if (data.duplicates) removed.push(`${data.duplicates} duplicate memory excerpts`);
    group("Historical results retained for cache reuse", data.historical ?? []);
    group("Released", removed);
  }
  if (event === "contextUsage") {
    byId("context-inspection").hidden = true;
    byId("context-details").hidden = !data.estimate;
    byId("context-caption").textContent = data.capacity
      ? `Last request context · ~${data.estimate.toLocaleString()} / ${data.capacity.toLocaleString()} tokens`
      : `Last request context · ~${(data.estimate ?? 0).toLocaleString()} tokens`;
    byId("context-meter").hidden = !data.capacity;
    if (data.capacity) {
      byId("context-meter").max = data.capacity;
      byId("context-meter").value = data.estimate;
    }
    const skills = data.skills ?? [];
    byId("context-skills").hidden = !skills.length;
    byId("context-skills").textContent = skills.length ? `Skills used: ${skills.join(", ")}` : "";
    byId("context-summary").textContent = (data.summary ?? []).join("\n\n") || "No earlier conversation excerpts included.";
  }
  if (event === "lessonProposal") {
    const card = element("section", "edit-review");
    card.id = "lesson-" + data.id;
    card.append(element("strong", "", "Save a lesson to Prescience?"), element("p", "", text));
    for (const [label, action] of [["Remember", "rememberLesson"], ["Dismiss", "dismissLesson"]]) {
      const button = element("button", "quiet lesson-button", label);
      button.type = "button";
      button.disabled = state.busy;
      button.onclick = () => post(action, {id: data.id});
      card.append(button);
    }
    const status = element("p", "lesson-status");
    status.setAttribute("role", "status");
    card.append(status);
    followLatest(() => byId("messages").append(card));
  }
  if (event === "lessonResult") {
    const card = byId("lesson-" + data.id);
    if (card) {
      card.querySelector(".lesson-status").textContent = text;
      if (data.resolved) card.querySelectorAll("button").forEach(button => button.remove());
    }
  }
  if (event === "editReview") renderEditReview(data.id, data.files, data.checks, data.canUndo);
  if (event === "editReviewStatus") {
    const review = reviews.get(data.id);
    if (review) {
      for (const file of data.files) {
        const status = review.statuses.get(file.path);
        status.textContent = file.status;
        status.dataset.conflict = String(file.status === "Changed outside this turn");
      }
      review.undo.hidden = !data.canUndo && !text;
      review.undo.disabled = !data.canUndo || state.busy;
      review.undo.dataset.finished = String(!data.canUndo);
      if (text) review.message.textContent = text;
    }
  }
  if (event === "model") {
    delete byId("preview-text").dataset.skipped;
    if (state.busy) state.phase = "working";
    byId("metric-model").textContent = text;
    byId("metric-rate").textContent = data.deep ? "llama.cpp" : "oMLX";
    byId("metric-route").textContent = data.deep ? (data.effort || "Deep Thinking") : "Everyday";
    activeMode = data.deep ? "deep" : "normal";
  }
  if (event === "turnPhase") {
    byId("notice").textContent = text;
    if (answer && (text === "Running tools…" || text === "Retrying a shorter response…")) {
      answer.textContent = "";
    }
  }
  if (event === "delta" || event === "answer") {
    byId("notice").textContent = "";
    followLatest(() => {
      answer ||= addMessage("assistant", "");
      if (event === "answer") answer.textContent = text;
      else answer.append(document.createTextNode(text));
    });
  }
  if (event === "reasoning" && byId("show-preview").checked) {
    const pane = byId("preview-text");
    pane.append(document.createTextNode(text));
    pane.scrollTop = pane.scrollHeight;
    byId("preview-status").textContent = "Streaming from " + byId("metric-model").textContent + "…";
  }
  if (event === "citations" && answer) {
    const list = element("ul", "research-citations");
    for (const item of data.sources) {
      const source = element("details", "research-evidence");
      const link = element("button", "citation-link", "Open original");
      link.type = "button";
      link.title = item.url;
      link.onclick = () => post("researchSource", {id: item.id});
      source.append(element("summary", "", item.title), element("p", "source-excerpt", item.excerpt), link);
      const row = element("li");
      row.append(source);
      list.append(row);
    }
    followLatest(() => answer.after(list));
  }
  if (event === "readingFiles") {
    state.busy = true;
    byId("notice").textContent = "Reading local files…";
  }
  if (event === "attachments") {
    const list = byId("attachments");
    list.replaceChildren();
    list.hidden = !data.files.length;
    for (const file of data.files) {
      const remove = element("button", "quiet", file.name + " ×");
      remove.type = "button";
      remove.title = file.size + " characters · Remove from next request";
      remove.setAttribute("aria-label", "Remove " + file.name);
      remove.onclick = () => post("removeAttachment", {id: file.id});
      list.append(remove);
    }
  }
  if (event === "memoryReview" || event === "attachmentReview") {
    const card = element("details", "edit-review");
    card.append(element("summary", "", event === "attachmentReview" ? "Local attachment excerpts" : "Prescience used this turn"));
    for (const source of data.sources) {
      const note = element("details", "edit-file");
      note.append(element("summary", "", source.name + " · " + source.kind), element("p", "source-excerpt", source.text));
      if (source.kind === "Recalled" && source.name.startsWith("Lessons/")) {
        const controls = element("div", "lesson-feedback");
        for (const label of ["Helpful", "Not helpful"]) {
          const button = element("button", "quiet lesson-button", label);
          button.type = "button";
          button.onclick = () => {
            post("rateLesson", {name: source.name, helpful: label === "Helpful"});
            controls.remove();
          };
          controls.append(button);
        }
        note.append(controls);
      }
      card.append(note);
    }
    for (const change of data.changes ?? []) {
      const note = element("details", "edit-file");
      note.append(element("summary", "", change.result));
      if (change.previous) note.append(element("pre", "edit-diff", "Previous\n" + change.previous));
      note.append(element("pre", "edit-diff", "Saved\n" + change.text));
      card.append(note);
    }
    followLatest(() => byId("messages").append(card));
  }
  if (event === "notice") {
    if (data.phase === "researching") state.phase = "researching";
    byId("notice").textContent = text;
    delete byId("notice").dataset.error;
  }
  if (event === "failure") showFailure(text);
  if (event === "voice" && data.phase === "synthesizing") state.phase = "synthesizing";
  if (event === "workspace") byId("workspace").textContent = text;
  if (event === "selection") {
    byId("model").textContent = text;
    byId("deep-model").textContent = data.deepName;
    byId("ngram").value = data.ngram ?? "auto";
    for (const mode of ["everyday", "deep"]) {
      capacities[mode] = data[mode + "Tokens"] ?? 32768;
      byId(mode + "-context").value = data[mode + "Context"] ?? "balanced";
      byId(mode + "-capacity").textContent = capacities[mode] / 1024 + "K";
    }
    refreshLimits();
  }
  if (event === "loadingModel") {
    state.busy = true;
    state.phase = "working";
    byId("notice").textContent = "Loading " + text + "…";
  }
  if (event === "selectMode") { byId("deep").checked = data.deep; refreshLimits(); }
  if (event === "audio") {
    const player = byId("player");
    voiceLevels = speechEnvelope(text);
    player.src = "data:audio/wav;base64," + text;
    voicePlaying = true;
    player.play().catch(() => {
      if (!player.paused) return;
      if (!player.error) byId("notice").textContent = "Spice could not start the spoken reply.";
      playbackStopped();
    });
  }
  if (event === "vaultAccess" || event === "vaultIdle") {
    if (event === "vaultIdle") vaultAccess.clear();
    else for (const name of data.names) vaultAccess.add(name);
    updateActivePaths();
  }
  if (event === "vaultPulse") data.names.forEach(pulseNote);
  if (event === "vault") {
    state.graph = data.graph;
    renderGraphLinks();
    updateSelection();
  }
  if (event === "clear" || event === "answer") clearNotes();
  if (event === "wakeStatus" || event === "wakeOff") {
    byId("wake-status").textContent = text;
    delete byId("wake-status").dataset.error;
    if (event === "wakeOff") {
      showFailure(text, "wake-status");
      byId("wake").checked = false;
      byId("background-wake").checked = false;
    }
    if (state.phase === "wakeListening") {
      state.phase = "ready";
      state.busy = false;
    }
  }
  if (event === "wakeCapture") {
    state.busy = true;
    state.phase = "wakeListening";
    byId("wake-status").textContent = "Listening to your request…";
  }
  if (event === "wakeTranscript") {
    state.busy = false;
    state.phase = "ready";
    submitPrompt(text);
  }
  if (event === "resumeWake") resumeWake();
  if (event === "recording") state.phase = "listening";
  if (event === "transcribing") state.phase = "transcribing";
  if (event === "heard") {
    followLatest(() => addMessage("user", text), true);
    state.phase = "working";
  }
  if (event === "clear") { byId("messages").replaceChildren(); answer = null; reviews.clear(); }
  if (event === "done") {
    state.busy = false;
    // The native turn can finish while WebKit is still starting playback.
    if (!voicePlaying) state.phase = "ready";
    if (document.activeElement === byId("stop")) byId("prompt").focus({preventScroll: true});
    updatePreview();
    resumeWake();
  }
  // Streaming tokens don't change control availability or voice state.
  if (event !== "delta" && event !== "reasoning") updateControls();
};

function setPage(event) {
  const page = location.hash.slice(1);
  state.page = ["overview","activity","brain","settings"].includes(page) ? page : "overview";
  document.querySelectorAll(".screen").forEach(panel => panel.hidden = panel.id !== state.page);
  document.querySelectorAll("[data-page]").forEach(link => {
    if (link.dataset.page === state.page) link.setAttribute("aria-current", "page");
    else link.removeAttribute("aria-current");
  });
  const pageTitle = byId("page-title");
  pageTitle.textContent = document.querySelector("[aria-current=page]").lastChild.textContent.trim();
  byId("new-chat").hidden = state.page !== "overview";
  byId("chat-jump").hidden = state.page !== "overview";
  if (event) {
    pageTitle.focus({preventScroll: true});
    window.scrollTo(0, 0);
  }
}
function clearComposerNotice() {
  clearTimeout(failureTimer);
  failureTimer = undefined;
  updateStatus();
  byId("notice").textContent = "";
  delete byId("notice").dataset.error;
  byId("research-query").removeAttribute("aria-invalid");
  byId("search-port").removeAttribute("aria-invalid");
}

function researchOptions() {
  if (!byId("research").checked) return {};
  const query = byId("research-query").value.trim();
  const port = Number(byId("search-port").value);
  const invalid = !query ? "research-query" : (!Number.isInteger(port) || port < 1 || port > 65535) ? "search-port" : "";
  if (invalid) {
    const notice = byId("notice");
    notice.dataset.error = "true";
    notice.textContent = !query ? "Enter a public search query or approved links." : "Enter a port from 1 to 65535.";
    if (invalid === "search-port") byId("research-settings").open = true;
    byId(invalid).setAttribute("aria-invalid", "true");
    byId(invalid).focus();
    resumeWake();
    return null;
  }
  return {research: true, query, port, contact: byId("wiki-contact").value.trim()};
}

function submitPrompt(prompt) {
  if (!prompt || state.busy) return;
  if (prompt.length > byId("prompt").maxLength || selectionBytes(selectedNotes) > currentCapacity()) {
    showFailure("The prompt or selected notes exceed this context. Reduce the selection or increase context in Settings.");
    return;
  }
  clearComposerNotice();
  const source = researchOptions();
  if (!source) return;
  byId("prompt").value = "";
  delete byId("preview-text").dataset.skipped;
  byId("preview-text").textContent = "";
  updatePreview();
  byId("player").pause();
  answer = null;
  followLatest(() => addMessage("user", prompt), true);
  state.busy = true;
  state.phase = source.research ? "researching" : "working";
  const options = {prompt, notes: [...selectedNotes], deep: byId("deep").checked, effort: byId("effort").value, preview: byId("show-preview").checked};
  if (source.research) {
    post("research", {...options, ...source});
  } else {
    post("turn", {...options, speak: byId("speak").checked, voice: byId("voice-choice").value});
  }
  if (document.activeElement === byId("send")) byId("prompt").focus({preventScroll: true});
  updateControls();
}
byId("composer").addEventListener("submit", event => {
  event.preventDefault();
  submitPrompt(byId("prompt").value.trim());
});
byId("wake").onchange = () => {
  if (byId("wake").checked && voicePlaying) byId("player").pause();
  if (!byId("wake").checked) byId("background-wake").checked = false;
  post("wake", {enabled: byId("wake").checked});
  updateControls();
};
byId("background-wake").onchange = () => {
  post("backgroundWake", {enabled: byId("background-wake").checked});
};
byId("prompt").addEventListener("keydown", event => {
  if (event.key === "Enter" && !event.shiftKey && !event.isComposing) {
    event.preventDefault();
    byId("composer").requestSubmit();
  }
});
byId("mic").onclick = () => {
  if (state.busy && state.phase !== "listening") return;
  clearComposerNotice();
  const source = researchOptions();
  if (!source) return;
  delete byId("preview-text").dataset.skipped;
  byId("preview-text").textContent = "";
  updatePreview();
  byId("player").pause();
  answer = null;
  state.busy = true;
  const finishing = state.phase === "listening";
  state.phase = finishing ? "transcribing" : "micStarting";
  post("mic", {...source, deep: byId("deep").checked, effort: byId("effort").value, speak: byId("speak").checked,
               preview: byId("show-preview").checked, voice: byId("voice-choice").value,
               notes: [...selectedNotes]});
  updateControls();
};
byId("stop").onclick = () => post("stop");
byId("attach").onclick = () => post("attach");
byId("workspace").onclick = () => post("workspace");
byId("model").onclick = () => post("model");
byId("deep-model").onclick = () => post("deepModel", {effort: byId("effort").value, research: byId("research").checked});
byId("deep").onchange = () => { refreshLimits(); updateControls(); };
for (const mode of ["everyday", "deep"]) {
  const select = byId(mode + "-context");
  select.onchange = () => post("contextMode", {deep: mode === "deep", mode: select.value});
}
byId("research").onchange = () => {
  clearComposerNotice();
  updateControls();
};
for (const id of ["research-query", "search-port"]) {
  byId(id).addEventListener("input", () => {
    if (byId("notice").dataset.error) clearComposerNotice();
  });
}
byId("open-vault").onclick = () => post("openVault");
byId("refresh-vault").onclick = () => post("refresh");
byId("voice-preview").onclick = () => {
  clearComposerNotice();
  state.busy = true;
  state.phase = "synthesizing";
  updateControls();
  post("voice", {voice: byId("voice-choice").value});
};
byId("chat-jump").onclick = () => {
  const prompt = byId("prompt");
  prompt.focus({preventScroll: true});
  prompt.scrollIntoView({block: "center"});
};
function updatePreview() {
  const enabled = byId("show-preview").checked;
  const pane = byId("preview-text");
  pane.hidden = !enabled;
  byId("preview-status").textContent = !enabled ? "Preview off" :
    pane.textContent ? "Reasoning stream complete." :
    pane.dataset.skipped ? "Everyday skipped thinking for this request." : "Waiting for model reasoning.";
}
byId("show-preview").onchange = updatePreview;
byId("new-chat").onclick = () => {
  post("reset");
  reviews.clear();
  clearNotes();
  byId("messages").replaceChildren();
  delete byId("preview-text").dataset.skipped;
  byId("preview-text").textContent = "";
  updatePreview();
  clearComposerNotice();
  byId("player").pause();
  answer = null;
  byId("prompt").focus();
};
byId("player").onplaying = () => {
  voicePlaying = true;
  state.phase = "speaking";
  updateControls();
  post("pauseWake");
};
function playbackStopped() {
  voicePlaying = false;
  if (state.phase === "speaking" || (state.phase === "synthesizing" && !state.busy)) state.phase = "ready";
  updateControls();
  resumeWake();
}
byId("player").onended = () => {
  const player = byId("player");
  if (!player.ended) return;
  voiceLevels = [];
  player.removeAttribute("src");
  player.load();
  playbackStopped();
};
byId("player").onpause = () => {
  const player = byId("player");
  if (player.paused && !player.ended) playbackStopped();
};
byId("player").onerror = () => {
  showFailure("Spice could not play the spoken reply.");
  playbackStopped();
};
document.querySelectorAll("[data-filter]").forEach(button => button.onclick = () => {
  activityFilter = button.dataset.filter;
  document.querySelectorAll("[data-filter]").forEach(b => b.setAttribute("aria-pressed", String(b === button)));
  renderActivity();
});
byId("export").onclick = () => {
  const link = element("a");
  link.href = URL.createObjectURL(new Blob([JSON.stringify(state.events, null, 2)], {type:"application/json"}));
  link.download = "spice-studio-activity.json";
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 2500);
};
window.addEventListener("hashchange", setPage);
attachGraphControls();
requestAnimationFrame(animateGraph);
requestAnimationFrame(drawOrb);
setPage();
renderActivity();
updateControls();
post("ready");

byId("ngram").onchange = () => post("ngram", {mode: byId("ngram").value});
