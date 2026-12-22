import { createRenderer } from "./webgpu.js";

const byId = (id) => document.getElementById(id);

const els = {
  canvas: byId("dashboard-canvas"),
  runtimePill: byId("runtime-pill"),
  runtimeStatus: byId("runtime-status"),
  canvasOverlay: byId("canvas-overlay"),
  overlayTitle: byId("overlay-title"),
  overlayCopy: byId("overlay-copy"),
  backendBadge: byId("backend-badge"),
  frameBadge: byId("frame-badge"),
  focusStat: byId("focus-stat"),
  viewportStat: byId("viewport-stat"),
  deltaStat: byId("delta-stat"),
  fpsStat: byId("fps-stat"),
  commandStat: byId("command-stat"),
  textStat: byId("text-stat"),
  pointStat: byId("point-stat"),
  importStat: byId("import-stat"),
  exportList: byId("export-list"),
  importList: byId("import-list"),
  diagnostics: byId("diagnostics-log"),
  telemetry: byId("developer-telemetry"),
  primaryAction: byId("primary-action"),
  primaryLabel: byId("primary-label"),
  restartAction: byId("restart-action"),
  autopilotToggle: byId("autopilot-toggle"),
  autopilotState: byId("autopilot-state"),
  scoreboard: byId("scoreboard"),
  scoreStat: byId("score-stat"),
  bestStat: byId("best-stat"),
  pipesStat: byId("pipes-stat"),
  speedStat: byId("speed-stat"),
  modeStat: byId("mode-stat"),
  announcer: byId("game-announcer"),
};

const runtime = {
  exports: null,
  memory: null,
  renderer: createRenderer(els.canvas),
  lastFrameAt: performance.now(),
  loaded: false,
  failed: false,
  lastTelemetryAt: -Infinity,
  forceTelemetry: false,
};

const TELEMETRY_INTERVAL_MS = 200;
const textCache = new WeakMap();

function setText(node, text) {
  if (!node || textCache.get(node) === text) return;
  textCache.set(node, text);
  node.textContent = text;
}

function logDiagnostic(message) {
  const item = document.createElement("li");
  item.textContent = message;
  els.diagnostics.prepend(item);
  while (els.diagnostics.children.length > 6) {
    els.diagnostics.removeChild(els.diagnostics.lastElementChild);
  }
}

function setOverlay(title, copy, state = "loading") {
  els.canvasOverlay.dataset.state = state;
  els.canvasOverlay.hidden = false;
  setText(els.overlayTitle, title);
  setText(els.overlayCopy, copy);
}

function listModuleItems(target, items, emptyLabel) {
  target.innerHTML = "";
  const values = items.length ? items : [emptyLabel];
  for (const value of values) {
    const item = document.createElement("li");
    item.textContent = value;
    target.appendChild(item);
  }
}

// ───────────────────────── Arcade HUD ─────────────────────────

const gameView = {
  primaryState: null,
  running: null,
  dead: null,
  autopilot: null,
  mode: null,
  canvasLabel: null,
};

function readNumber(value, fallback = 0) {
  const number = Number(value);
  return Number.isFinite(number) ? number : fallback;
}

function syncGameUi() {
  const api = runtime.exports;
  if (!api) return;

  const running = Boolean(readNumber(api.isDinoRunning?.()));
  const dead = Boolean(readNumber(api.isDinoDead?.()));
  const auto = Boolean(readNumber(api.isDinoAutopilot?.()));
  const score = Math.max(0, Math.floor(readNumber(api.getDinoScore?.())));
  const best = Math.max(0, Math.floor(readNumber(api.getDinoBest?.())));
  const pipes = Math.max(0, Math.floor(readNumber(api.getDinoPipes?.())));
  const speed = Math.max(0, readNumber(api.getDinoSpeed?.(), 2.8));

  const previousRunning = gameView.running;
  const previousDead = gameView.dead;
  const previousAuto = gameView.autopilot;

  const primaryState = dead ? "dead" : running ? "running" : "idle";
  const primaryLabel = dead ? "Try again" : running ? "Flap" : "Play now";
  if (gameView.primaryState !== primaryState) {
    gameView.primaryState = primaryState;
    els.primaryAction.dataset.state = primaryState;
  }
  setText(els.primaryLabel, primaryLabel);

  if (gameView.autopilot !== auto) {
    gameView.autopilot = auto;
    els.autopilotToggle.setAttribute("aria-pressed", String(auto));
    setText(els.autopilotState, auto ? "ON" : "OFF");
  }

  const mode = auto ? "autopilot" : "manual";
  if (gameView.mode !== mode) {
    gameView.mode = mode;
    els.scoreboard.dataset.mode = mode;
  }
  setText(els.modeStat, auto ? "Autopilot" : "Manual");

  setText(els.scoreStat, String(score).padStart(5, "0"));
  setText(els.bestStat, String(best).padStart(5, "0"));
  setText(els.pipesStat, String(pipes));
  setText(els.speedStat, `${speed.toFixed(1)}×`);

  let canvasLabel;
  if (dead) {
    canvasLabel = `Agentic Dino game field. Run ended at score ${score}. Press R or use the Try again button to retry.`;
  } else if (running) {
    canvasLabel = auto
      ? `Agentic Dino game field. Autopilot is flying. Score ${score}. Press A or use the Autopilot toggle to take the controls.`
      : `Agentic Dino game field. Flying manually. Score ${score}. Flap with Space, Up Arrow, or click the sky to aim and flap.`;
  } else {
    canvasLabel = "Agentic Dino game field. Press Play now or focus the field and press Space to fly.";
  }
  if (gameView.canvasLabel !== canvasLabel) {
    gameView.canvasLabel = canvasLabel;
    els.canvas.setAttribute("aria-label", canvasLabel);
  }

  gameView.running = running;
  gameView.dead = dead;

  // Announce only meaningful state changes, never the per-frame score.
  if (previousRunning !== null) {
    let message = "";
    if (dead && !previousDead) {
      message = `Run ended at ${score} points.`;
    } else if (running && !previousRunning) {
      message = auto
        ? "New run started on autopilot."
        : "New run started. Flap with Space, Up Arrow, or click the sky to aim.";
    } else if (auto !== previousAuto) {
      message = auto ? "Autopilot on." : "Manual control on.";
    }
    if (message) setText(els.announcer, message);
  }
}

function pressPrimary() {
  runtime.exports?.dinoPrimary?.();
  syncGameUi();
}

function pressRestart() {
  runtime.exports?.dinoRetry?.();
  syncGameUi();
}

function pressAutopilot() {
  runtime.exports?.dinoToggleAutopilot?.();
  syncGameUi();
}

// ───────────────────────── Pointer + keyboard bridge ─────────────────────────

let activePointerId = null;
let activePointerButton = 0;

function canvasPoint(event) {
  const rect = els.canvas.getBoundingClientRect();
  return {
    x: event.clientX - rect.left,
    y: event.clientY - rect.top,
  };
}

function pushPointerMove(event) {
  if (!runtime.exports?.pointerMove) return;
  const point = canvasPoint(event);
  runtime.exports.pointerMove(point.x, point.y);
}

function releasePointer(pointerId = activePointerId) {
  if (activePointerId === null || pointerId !== activePointerId) return;
  runtime.exports?.pointerButton?.(activePointerButton, false);
  activePointerId = null;
  activePointerButton = 0;
}

const GAME_KEYS = new Map([
  ["Space", 32],
  ["ArrowUp", 38],
  ["KeyA", 65],
  ["KeyR", 82],
]);
const forwardedKeys = new Set();

function isGameTarget(target) {
  return (
    target === null ||
    target === undefined ||
    target === document.body ||
    target === document.documentElement ||
    target === els.canvas
  );
}

function releaseGameKeys() {
  if (forwardedKeys.size === 0) return;
  for (const name of forwardedKeys) {
    runtime.exports?.keyEvent?.(GAME_KEYS.get(name), false);
  }
  forwardedKeys.clear();
}

function bindInput() {
  els.primaryAction.addEventListener("click", pressPrimary);
  els.restartAction.addEventListener("click", pressRestart);
  els.autopilotToggle.addEventListener("click", pressAutopilot);

  els.canvas.addEventListener("pointerenter", () => setText(els.focusStat, "Canvas active"));
  els.canvas.addEventListener("pointerleave", () => setText(els.focusStat, "Canvas inactive"));
  els.canvas.addEventListener("pointermove", pushPointerMove);

  els.canvas.addEventListener("pointerdown", (event) => {
    pushPointerMove(event);
    if (runtime.exports?.pointerButton) {
      activePointerId = event.pointerId;
      activePointerButton = event.button;
      runtime.exports.pointerButton(event.button, true);
    }
    els.canvas.focus({ preventScroll: true });
    try {
      els.canvas.setPointerCapture(event.pointerId);
    } catch {
      // Synthetic events and older browsers may not have an active pointer to capture.
    }
  });

  els.canvas.addEventListener("pointerup", (event) => {
    pushPointerMove(event);
    releasePointer(event.pointerId);
  });
  els.canvas.addEventListener("pointercancel", (event) => releasePointer(event.pointerId));
  els.canvas.addEventListener("lostpointercapture", (event) => releasePointer(event.pointerId));

  els.canvas.addEventListener(
    "wheel",
    (event) => {
      event.preventDefault();
      runtime.exports?.pointerWheel?.(event.deltaX, event.deltaY);
    },
    { passive: false },
  );

  window.addEventListener("keydown", (event) => {
    const code = GAME_KEYS.get(event.code);
    if (code === undefined || event.isComposing) return;
    // Leave browser and operating-system shortcuts (for example ⌘R) alone.
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    if (!isGameTarget(document.activeElement)) return;
    if (forwardedKeys.has(event.code)) {
      event.preventDefault();
      return;
    }
    if (event.repeat) return;
    event.preventDefault();
    forwardedKeys.add(event.code);
    runtime.exports?.keyEvent?.(code, true);
  });

  window.addEventListener("keyup", (event) => {
    if (!forwardedKeys.has(event.code)) return;
    event.preventDefault();
    forwardedKeys.delete(event.code);
    runtime.exports?.keyEvent?.(GAME_KEYS.get(event.code), false);
  });

  const releaseHeldInput = () => {
    releaseGameKeys();
    releasePointer();
  };
  window.addEventListener("blur", releaseHeldInput);
  window.addEventListener("pagehide", releaseHeldInput);
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) releaseHeldInput();
  });

  window.addEventListener("resize", resizeRuntime);
  if (typeof ResizeObserver === "function") {
    const observer = new ResizeObserver(() => resizeRuntime());
    observer.observe(els.canvas.parentElement);
  }

  els.telemetry.addEventListener("toggle", () => {
    if (els.telemetry.open) {
      runtime.lastTelemetryAt = -Infinity;
      runtime.forceTelemetry = true;
    }
  });
}

function resizeRuntime() {
  const viewport = runtime.renderer.resize();
  setText(els.viewportStat, `${viewport.width} x ${viewport.height} css px`);

  if (!runtime.exports) return;
  if (typeof runtime.exports.resize === "function") {
    runtime.exports.resize(viewport.width, viewport.height);
  } else if (typeof runtime.exports.initRuntime === "function") {
    runtime.exports.initRuntime(viewport.width, viewport.height);
  }
}

function watchDevicePixelRatio() {
  if (typeof window.matchMedia !== "function") return;
  // A window can move to a denser display (or change browser zoom) without
  // changing its CSS width, so a resize observer alone would miss it.
  const query = window.matchMedia(`(resolution: ${window.devicePixelRatio || 1}dppx)`);
  const onResolutionChange = () => {
    resizeRuntime();
    watchDevicePixelRatio();
  };
  if (typeof query.addEventListener === "function") {
    query.addEventListener("change", onResolutionChange, { once: true });
  } else if (typeof query.addListener === "function") {
    query.addListener(onResolutionChange);
  }
}

// ───────────────────────── Module loading + optional audio ─────────────────────────

async function loadRuntime() {
  runtime.failed = false;
  els.runtimePill.dataset.state = "loading";
  setText(els.runtimeStatus, "Loading module...");
  setOverlay(
    "Bootstrapping the runtime",
    "Fetching the Zig-compiled WebAssembly module and checking its exported surface.",
    "loading",
  );

  const response = await fetch("./app.wasm");
  if (!response.ok) {
    throw new Error(`Failed to fetch app.wasm (${response.status})`);
  }

  const bytes = await response.arrayBuffer();
  const imports = WebAssembly.Module.imports(await WebAssembly.compile(bytes));
  const { instance } = await WebAssembly.instantiate(bytes, {});

  runtime.exports = instance.exports;
  runtime.memory = instance.exports.memory ?? null;
  runtime.loaded = true;

  const exportNames = Object.keys(instance.exports).sort();
  listModuleItems(els.exportList, exportNames, "No exports");
  listModuleItems(
    els.importList,
    imports.map((entry) => `${entry.module}.${entry.name}`),
    "No imports",
  );
  setText(els.importStat, `${imports.length} imports`);

  if (!runtime.memory) {
    throw new Error("The module did not export memory.");
  }

  resizeRuntime();
  runtime.lastFrameAt = performance.now();
  syncGameUi();
  connectAudioEvents(new URLSearchParams(window.location.search).get("audio"));

  els.runtimePill.dataset.state = "ready";
  setText(els.runtimeStatus, "Runtime ready");
  setText(els.backendBadge, "Canvas2D reference");
  setOverlay(
    "Runtime ready",
    "The flight deck is live. The arcade is drawing directly from Zig command buffers.",
    "ready",
  );
  els.canvasOverlay.hidden = true;
  logDiagnostic("Runtime loaded successfully.");
}

function connectAudioEvents(url) {
  if (!url || !runtime.exports || !runtime.memory) return;
  const push = runtime.exports.pushAudioEvent;
  const ptrFn = runtime.exports.getAudioEventBufPtr;
  const capFn = runtime.exports.getAudioEventBufCap;
  if (typeof push !== "function" || typeof ptrFn !== "function" || typeof capFn !== "function") return;

  const socket = new WebSocket(url);
  socket.addEventListener("message", (message) => {
    const text = typeof message.data === "string" ? message.data : "";
    const bytes = new TextEncoder().encode(text);
    const cap = Number(capFn());
    if (bytes.length === 0 || bytes.length > cap) return;
    const ptr = Number(ptrFn());
    new Uint8Array(runtime.memory.buffer, ptr, bytes.length).set(bytes);
    push(bytes.length);
  });
  socket.addEventListener("open", () => {
    logDiagnostic(`Audio events connected: ${url}`);
  });
  socket.addEventListener("error", () => {
    logDiagnostic("Audio events socket failed.");
  });
  socket.addEventListener("close", () => {
    logDiagnostic("Audio events socket closed.");
  });
}

// ───────────────────────── Frame loop ─────────────────────────

function drawFrame(now) {
  requestAnimationFrame(drawFrame);

  if (runtime.failed || !runtime.loaded || !runtime.exports || !runtime.memory) {
    return;
  }

  const dt = Math.min(64, now - runtime.lastFrameAt || 16.666);
  runtime.lastFrameAt = now;

  runtime.exports.beginFrame?.(dt);

  const commandsLen = Number(runtime.exports.getCommandsLen?.() ?? 0);
  const textLen = Number(runtime.exports.getTextLen?.() ?? 0);
  const pointsLen = Number(runtime.exports.getPointsLen?.() ?? 0);

  runtime.renderer.render({
    memory: runtime.memory,
    commandsPtr: Number(runtime.exports.getCommandsPtr?.() ?? 0),
    commandsLen,
    textPtr: Number(runtime.exports.getTextPtr?.() ?? 0),
    textLen,
    pointsPtr: Number(runtime.exports.getPointsPtr?.() ?? 0),
    pointsLen,
  });

  // The scoreboard and flight controls always follow the simulation immediately.
  syncGameUi();

  // Frame diagnostics are intentionally lazy: no closed-panel DOM churn.
  if (
    els.telemetry.open &&
    (runtime.forceTelemetry || now - runtime.lastTelemetryAt >= TELEMETRY_INTERVAL_MS)
  ) {
    runtime.forceTelemetry = false;
    runtime.lastTelemetryAt = now;
    setText(els.frameBadge, `${commandsLen} command records`);
    setText(els.deltaStat, `${dt.toFixed(2)} ms`);
    setText(els.fpsStat, `${(1000 / dt).toFixed(1)}`);
    setText(els.commandStat, `${commandsLen} records`);
    setText(els.textStat, `${textLen} bytes`);
    setText(els.pointStat, `${pointsLen} vertices`);
  }
}

bindInput();
watchDevicePixelRatio();

try {
  await loadRuntime();
} catch (error) {
  const message = error instanceof Error ? error.message : String(error);
  runtime.failed = true;
  els.runtimePill.dataset.state = "error";
  setText(els.runtimeStatus, "Runtime failed");
  setText(els.frameBadge, "Initialization error");
  setOverlay("Runtime failed", message, "error");
  logDiagnostic(message);
}

requestAnimationFrame(drawFrame);
