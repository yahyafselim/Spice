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
  ready:         {seconds: 20, swing: .24, energy: 15, still: .22},
  micStarting:   {seconds: 12, swing: .28, energy: 20, still: .32},
  listening:     {seconds: 10, swing: .32, energy: 23, still: .35},
  transcribing:  {seconds:  8, swing: .38, energy: 24, still: .43},
  researching:   {seconds:  8, swing: .36, energy: 24, still: .28},
  working:       {seconds: 4.4, swing: .47, energy: 34, still: .44},
  synthesizing:  {seconds:  6, swing: .39, energy: 30, still: .58},
  speaking:      {seconds:  4, swing: .44, energy: 46, still: .74},
  failed:        {seconds: 20, swing:   0, energy: 38, still: .50},
};
const scene = {phase: "ready", warmth: .25, energy: 15, angle: -1, last: 0, paint: ""};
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
  scene.angle += elapsed * Math.PI * 2 / (tone.seconds * 1000);
  const still = reducedMotion.matches;
  const ease = still ? 1 : 1 - Math.exp(-elapsed / 360);
  const warmth = still ? tone.still : .5 + Math.sin(scene.angle) * tone.swing;
  const energy = tone.energy + (still || scene.phase === "failed" ? 0 : Math.sin(scene.angle) * tone.swing * 4);
  scene.warmth += (warmth - scene.warmth) * ease;
  scene.energy += (energy - scene.energy) * ease;
  const blend = (scene.warmth * 100).toFixed(1) + "%";
  const strength = scene.energy.toFixed(1) + "%";
  const stamp = blend + "/" + strength;
  if (stamp === scene.paint) return;
  scene.paint = stamp;
  const style = document.documentElement.style;
  style.setProperty("--warmth", blend);
  style.setProperty("--energy", strength);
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

function noteURL(note) {
  return state.graph.urls[note];
}

function renderGraphLinks() {
  const {nodes, edges} = state.graph;
  byId("graph-count").textContent = nodes.length + " notes · " + edges.length + " links";
  byId("graph-links").replaceChildren(...nodes.map((note) => {
    const link = element("a", "", note);
    link.href = noteURL(note);
    return link;
  }));
}

function setCanvas(canvas) {
  const bounds = canvas.getBoundingClientRect();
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

  const pulsing = scene.phase !== "ready" && !reducedMotion.matches;
  const ordered = edges.map(([first, second]) => [graphPositions.get(first), graphPositions.get(second)])
    .filter(([a, b]) => a && b)
    .sort(([a, b], [c, d]) => a.depth + b.depth - c.depth - d.depth);
  for (const [index, [a, b]] of ordered.entries()) {
    const glow = ctx.createLinearGradient(a.x, a.y, b.x, b.y);
    glow.addColorStop(0, a.depth > 0 ? "#9fc4ffcb" : "#829ed578");
    glow.addColorStop(.5, "#b77e8a73");
    glow.addColorStop(1, b.depth > 0 ? "#9fc4ffcb" : "#829ed578");
    ctx.strokeStyle = glow;
    ctx.lineWidth = (a.zoom + b.zoom) * .73;
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.stroke();
    if (pulsing && index % 3 === 0) {
      const position = (time * .00055 + index * .17) % 1;
      ctx.fillStyle = "#ffe0b6";
      ctx.shadowColor = "#779fea";
      ctx.shadowBlur = 10;
      ctx.beginPath();
      ctx.arc(a.x + (b.x - a.x) * position, a.y + (b.y - a.y) * position, 2.2, 0, Math.PI * 2);
      ctx.fill();
      ctx.shadowBlur = 0;
    }
  }

  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  for (const [name, p] of graphDrawOrder(hub)) {
    const isHub = name === hub;
    const diameter = (isHub ? 24 : 15) * p.zoom;
    const gradient = ctx.createRadialGradient(p.x, p.y, 0, p.x, p.y, diameter);
    gradient.addColorStop(0, isHub ? "#fff1cd" : "#c8dbff");
    gradient.addColorStop(.19, p.depth > 0 || isHub ? "#ffc08a" : "#9db5e9");
    gradient.addColorStop(.38, "#ff9f7770");
    gradient.addColorStop(1, "#f5825900");
    ctx.fillStyle = gradient;
    ctx.beginPath();
    ctx.arc(p.x, p.y, diameter, 0, Math.PI * 2);
    ctx.fill();
    const labelAt = p.y + (isHub ? 21 : 15) * p.zoom;
    ctx.font = `${isHub ? 650 : 550} ${12 * p.zoom}px -apple-system, sans-serif`;
    ctx.strokeStyle = "#19151b";
    ctx.lineWidth = 3;
    ctx.strokeText(name, p.x, labelAt, Math.min(134, width * .25));
    ctx.fillStyle = isHub || p.depth > 0 ? "#ffece0" : "#e9ccd4";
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
    if (note) window.open(noteURL(note[0]), "_self");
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
let intensity = .22;
let lastFrame = 0;
function drawOrb(now) {
  requestAnimationFrame(drawOrb);
  if (document.hidden || now - lastFrame < 38) return;
  lastFrame = now;
  tintFrame(now);
  if (state.page !== "overview") return;
  const canvas = byId("orb");
  const [ctx, width, height] = setCanvas(canvas);
  if (!width || !height) return;
  const phase = scene.phase;
  let signal = ({ready: .24, listening: .57, transcribing: .58, researching: .51, working: .61, synthesizing: .69, speaking: .92, failed: .59})[phase] || .24;
  if (state.meter?.analyser && ["listening", "speaking"].includes(phase)) {
    const {analyser, values} = state.meter;
    analyser.getByteFrequencyData(values);
    const energy = values.slice(3, 42).reduce((a, b) => a + b, 0) / (39 * 255);
    signal = Math.min(1.25, signal + energy * .9);
  }
  intensity += (signal - intensity) * .09;
  const t = reducedMotion.matches ? 0 : now / 1000;
  const x = width * .5, y = height * .49;
  const base = Math.min(width * .31, height * .386);
  const radius = base * (.93 + intensity * .18 + Math.sin(t * 2.2) * .02);
  const warm = scene.warmth;
  const failed = phase === "failed";
  ctx.clearRect(0, 0, width, height);

  function glow(colors, opacity) {
    const reach = Math.min(radius * 1.75, y, width * .5);
    const gradient = ctx.createRadialGradient(x, y, radius * .35, x, y, reach);
    gradient.addColorStop(0, colors[0]);
    gradient.addColorStop(.54, colors[1]);
    gradient.addColorStop(1, colors[2]);
    ctx.globalAlpha = opacity;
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
    row.append(element("summary", "", "Python · " + check.path + " · " + check.status),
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
  const deep = byId("deep").checked;
  for (const id of ["deep","send","model","workspace","new-chat","voice-preview"]) byId(id).disabled = state.busy;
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
  byId("research-options").hidden = !research;
  byId("recall-options").hidden = research;
  byId("exclude-recall").disabled = state.busy;
  byId("prompt-label").textContent = research ? "Question for Spice" : "Message";
  byId("prompt").placeholder = research ? "What should Spice find out?" : "Message Spice…";
  for (const id of ["research", "research-query", "search-port", "wiki-contact"]) byId(id).disabled = state.busy;
  byId("metric-tokens").textContent = research ? "Research" : (deep ? "Deep Thinking" : "Everyday");
  byId("voice-status").textContent = deep || activeMode === "deep" ? "Available on 4B" : "Kokoro";
  updateStatus();
}
window.spiceReceive = ({event, text, ...data}) => {
  if (["tool","model","voice","timing"].includes(event)) {
    state.events.unshift({event, text});
    state.events.length = Math.min(state.events.length, 100);
    renderActivity();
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
    if (state.busy) state.phase = "working";
    byId("metric-model").textContent = text;
    byId("metric-rate").textContent = data.deep ? "llama.cpp" : "oMLX";
    byId("metric-route").textContent = data.deep ? "Muse" : "Everyday";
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
    byId("preview-status").textContent = activeMode === "deep" ? "Streaming from Muse…" : "Streaming from Qwen…";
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
  if (event === "memoryReview") {
    const card = element("details", "edit-review");
    card.append(element("summary", "", "Prescience used this turn"));
    if (data.excluded) card.append(element("p", "field-help", "Excluded from automatic recall: " + data.excluded));
    for (const source of data.sources) {
      const note = element("details", "edit-file");
      note.append(element("summary", "", source.name + " · " + source.kind), element("p", "source-excerpt", source.text));
      card.append(note);
    }
    for (const change of data.changes) {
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
  if (event === "selection") byId("model").textContent = text;
  if (event === "audio") {
    const player = byId("player");
    player.src = "data:audio/wav;base64," + text;
    player.hidden = false;
    voicePlaying = true;
    player.play().catch(() => {
      if (!player.paused) return;
      if (!player.error) byId("notice").textContent = "Press play to hear Spice.";
      playbackStopped();
    });
  }
  if (event === "vault") {
    const selected = byId("note-context").value;
    const excluded = byId("exclude-recall").value;
    state.graph = data.graph;
    renderGraphLinks();
    byId("note-context").replaceChildren(new Option("No note attached", ""), ...state.graph.nodes.map(note => new Option(note, note)));
    byId("exclude-recall").replaceChildren(new Option("No exclusion", ""),
      ...state.graph.nodes.filter(note => !["soul", "safeguards"].includes(note.toLowerCase())).map(note => new Option(note, note)));
    if (state.graph.nodes.includes(excluded)) byId("exclude-recall").value = excluded;
    if (state.graph.nodes.includes(selected)) byId("note-context").value = selected;
  }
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
    if (!byId("research").checked) byId("note-context").value = "";
  }
  if (event === "clear") { byId("messages").replaceChildren(); answer = null; reviews.clear(); }
  if (event === "done") {
    state.busy = false;
    state.phase = state.phase === "speaking" ? "speaking" : "ready";
    byId("deep").checked = false;
    if (document.activeElement === byId("stop")) byId("prompt").focus({preventScroll: true});
    byId("preview-status").textContent = byId("preview-text").textContent ? "Reasoning stream complete." : "Enable Show preview to see the active model’s reasoning.";
    resumeWake();
  }
  updateControls();
};

function setPage(event) {
  const page = location.hash.slice(1);
  state.page = ["overview","activity","preview","brain"].includes(page) ? page : "overview";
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
  clearComposerNotice();
  const source = researchOptions();
  if (!source) return;
  byId("prompt").value = "";
  byId("preview-text").textContent = "";
  byId("player").pause();
  const note = source.research ? "" : byId("note-context").value;
  if (!source.research) byId("note-context").value = "";
  answer = null;
  followLatest(() => addMessage("user", prompt), true);
  state.busy = true;
  state.phase = source.research ? "researching" : "working";
  const options = {prompt, deep: byId("deep").checked, preview: byId("show-preview").checked};
  if (source.research) {
    post("research", {...options, ...source});
  } else {
    post("turn", {...options, speak: byId("speak").checked, voice: byId("voice-choice").value,
                  note, excludeRecall: byId("exclude-recall").value});
    byId("exclude-recall").value = "";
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
  byId("preview-text").textContent = "";
  byId("player").pause();
  answer = null;
  state.busy = true;
  const finishing = state.phase === "listening";
  state.phase = finishing ? "transcribing" : "micStarting";
  post("mic", {...source, deep: byId("deep").checked, speak: byId("speak").checked,
               preview: byId("show-preview").checked, voice: byId("voice-choice").value,
               note: source.research ? "" : byId("note-context").value, excludeRecall: byId("exclude-recall").value});
  if (finishing && !source.research) byId("exclude-recall").value = "";
  updateControls();
};
byId("stop").onclick = () => post("stop");
byId("workspace").onclick = () => post("workspace");
byId("model").onclick = () => post("model");
byId("deep").onchange = updateControls;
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
byId("new-chat").onclick = () => {
  post("reset");
  reviews.clear();
  byId("exclude-recall").value = "";
  byId("messages").replaceChildren();
  byId("preview-text").textContent = "";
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
byId("player").onended = playbackStopped;
byId("player").onpause = playbackStopped;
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
