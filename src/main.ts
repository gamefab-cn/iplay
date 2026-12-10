import { invoke, isTauri } from "@tauri-apps/api/core";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import { open, save } from "@tauri-apps/plugin-dialog";
import "./style.css";

type Mode = "off" | "neural" | "detail";
type Track = { id: number; name: string; selected: boolean };
type Cue = { start: number; end: number; text: string };
type CaptionSettings = { model: string; language: string; translate: boolean };
type Media = { label: string; local: boolean };
type Snapshot = {
  queue: Media[]; active: number | null; loading: boolean; hasVideo: boolean;
  paused: boolean; seekable: boolean; position: number; duration: number;
  volume: number; speed: number; audio: Track[]; subtitles: Track[]; mediaDetails: string;
  quality: Mode; compare: number | null; qualityStatus: string;
  captionsEnabled: boolean; captionsAvailable: boolean; captionStatus: string;
  cueCount: number; transcriptRevision: number; error: string | null;
};
type Status = { player: Snapshot | null; error: string | null; bundledCaptionModel: boolean };
type Action =
  | { type: "open"; paths: string[] }
  | { type: "open_stream"; url: string }
  | { type: "play"; index: number }
  | { type: "toggle" | "next" | "previous" }
  | { type: "seek"; position: number }
  | { type: "volume" | "speed"; value: number }
  | { type: "audio"; id: number }
  | { type: "subtitle"; id: number | null }
  | { type: "add_subtitle" | "export"; path: string }
  | { type: "quality"; mode: Mode; compare: number | null }
  | { type: "captions"; settings: CaptionSettings | null };

function get<T extends HTMLElement = HTMLElement>(id: string): T {
  const element = document.getElementById(id);
  if (!element) throw new Error(`Missing element ${id}`);
  return element as T;
}

const progress = get<HTMLInputElement>("progress");
const volume = get<HTMLInputElement>("volume");
const speed = get<HTMLSelectElement>("speed");
const audio = get<HTMLSelectElement>("audio");
const subtitle = get<HTMLSelectElement>("subtitle");
const quality = get<HTMLSelectElement>("quality");
const compare = get<HTMLInputElement>("compare");
const split = get<HTMLInputElement>("split");
const captions = get<HTMLInputElement>("captions");
const language = get<HTMLSelectElement>("language");
const translate = get<HTMLInputElement>("translate");
const queue = get<HTMLOListElement>("queue");
const transcript = get<HTMLOListElement>("transcript");
const viewport = get("viewport");
const placeholder = get("placeholder");
const status = get("status");

const prefs = readPrefs();
let model = typeof prefs.model === "string" ? prefs.model : "";
let bundledCaptionModel = false;
let snapshot: Snapshot | null = null;
let volumeEditing = false;
let seeking = false;
let initialized = false;
let polling = false;
let visibleBounds = "";
let lastQueue = "";
let lastCueRevision = -1;
let visibleCueLimit = 100;
let transientUntil = 0;
let lastBackendError = "";
let fullscreen = false;

function readPrefs(): Record<string, unknown> {
  try {
    const value: unknown = JSON.parse(localStorage.getItem("prism.preferences") ?? "{}");
    if (value && typeof value === "object" && !Array.isArray(value)) return value as Record<string, unknown>;
  } catch { /* An invalid cache should never prevent startup. */ }
  return {};
}
function savePref(key: string, value: unknown) {
  prefs[key] = value;
  try { localStorage.setItem("prism.preferences", JSON.stringify(prefs)); }
  catch { /* Media remains usable if preference storage is unavailable. */ }
}
function clock(value: number) {
  const whole = Math.max(0, Math.floor(value || 0));
  const hours = Math.floor(whole / 3600);
  const minutes = Math.floor(whole / 60) % 60;
  const seconds = String(whole % 60).padStart(2, "0");
  return hours ? `${hours}:${String(minutes).padStart(2, "0")}:${seconds}`
    : `${String(minutes).padStart(2, "0")}:${seconds}`;
}
function text(id: string, value: string) {
  const target = get(id);
  if (target.textContent !== value) target.textContent = value;
}
function announce(message: unknown, error = false, transient = false) {
  const value = message instanceof Error ? message.message : String(message);
  if (status.textContent !== value) status.textContent = value;
  status.dataset.error = String(error);
  status.title = value;
  if (transient) transientUntil = Date.now() + 4500;
}
async function dispatch(action: Action) {
  try {
    await invoke("player_action", { action });
    return true;
  } catch (error) {
    announce(error, true, true);
    return false;
  }
}
function wire(id: string, operation: () => Promise<unknown>) {
  get(id).addEventListener("click", () => { void operation().catch((error) => announce(error, true, true)); });
}
function setDisabled(id: string, value: boolean) { get<HTMLButtonElement>(id).disabled = value; }

async function openMedia() {
  const files = await open({ multiple: true, title: "打开媒体" });
  if (Array.isArray(files) && files.length) await dispatch({ type: "open", paths: files });
}
function showModel() {
  text("model", model ? model.split(/[/\\]/).at(-1) ?? model : bundledCaptionModel ? "内置 Whisper Tiny · 更换模型" : "选择 Whisper 模型");
  get("model").title = model || "选择 Whisper GGML 模型";
  get("default-model").hidden = !(bundledCaptionModel && model);
}
async function updateCaptions(force = false) {
  if (!force && !captions.checked) return;
  const settings = captions.checked
    ? { model, language: language.value, translate: translate.checked } : null;
  if (settings && !settings.model && !bundledCaptionModel) {
    captions.checked = false;
    announce("请先选择 Whisper GGML 模型", true, true);
    return;
  }
  if (!await dispatch({ type: "captions", settings })) captions.checked = snapshot?.captionsEnabled ?? false;
}
async function updateQuality() {
  const mode = quality.value as Mode;
  const fraction = mode === "off" || !compare.checked ? null : split.valueAsNumber / 100;
  if (await dispatch({ type: "quality", mode, compare: fraction })) {
    savePref("quality", mode);
    savePref("compare", fraction);
  }
}
async function flipFullscreen() {
  try {
    fullscreen = await invoke<boolean>("toggle_fullscreen");
    document.body.classList.toggle("fullscreen", fullscreen);
    requestAnimationFrame(pushBounds);
  } catch (error) { announce(error, true, true); }
}
function pushBounds() {
  const rect = viewport.getBoundingClientRect();
  const ratio = window.devicePixelRatio;
  const bounds = {
    x: Math.max(0, Math.round(rect.left * ratio)), y: Math.max(0, Math.round(rect.top * ratio)),
    width: Math.max(0, Math.round(rect.width * ratio)), height: Math.max(0, Math.round(rect.height * ratio)),
    visible: !!snapshot?.hasVideo && !snapshot.loading,
  };
  const key = JSON.stringify(bounds);
  if (key === visibleBounds) return;
  visibleBounds = key;
  void invoke("surface_bounds", { bounds }).catch((error) => {
    visibleBounds = "";
    announce(error, true, true);
  });
}
function renderQueue(player: Snapshot) {
  const next = JSON.stringify([player.queue, player.active]);
  if (next === lastQueue) return;
  lastQueue = next;
  const focused = document.activeElement instanceof HTMLButtonElement
    ? document.activeElement.dataset.queueIndex : undefined;
  queue.replaceChildren();
  text("queue-count", `${player.queue.length} 项`);
  if (!player.queue.length) { empty(queue, "暂无媒体"); return; }
  player.queue.forEach((entry, index) => {
    const item = document.createElement("li");
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.queueIndex = String(index);
    button.textContent = entry.label;
    button.title = entry.label;
    button.setAttribute("aria-current", String(player.active === index));
    button.onclick = () => { void dispatch({ type: "play", index }); };
    item.append(button);
    queue.append(item);
    if (focused === String(index)) button.focus({ preventScroll: true });
  });
}
function empty(list: HTMLOListElement, message: string) {
  const item = document.createElement("li");
  item.className = "empty";
  item.textContent = message;
  list.append(item);
}
function renderTracks(select: HTMLSelectElement, tracks: Track[], optional: boolean) {
  const key = JSON.stringify(tracks);
  if (select.dataset.tracks === key) return;
  select.dataset.tracks = key;
  const options = tracks.map((track) => new Option(track.name, String(track.id), false, track.selected));
  if (optional || !options.length) options.unshift(new Option(optional ? "关闭外挂 / 内置字幕" : "无音轨", ""));
  select.replaceChildren(...options);
  select.value = String(tracks.find((track) => track.selected)?.id ?? "");
  select.disabled = tracks.length === 0;
}
async function loadCues(player: Snapshot) {
  const revision = player.transcriptRevision;
  const pages: Cue[] = [];
  const maximum = Math.min(visibleCueLimit, player.cueCount);
  for (let offset = 0; offset < maximum; offset += 512) {
    const batch = await invoke<Cue[]>("player_transcript", { offset, limit: Math.min(512, maximum - offset) });
    pages.push(...batch);
  }
  if (snapshot?.transcriptRevision !== revision) return;
  const fragment = document.createDocumentFragment();
  for (const cue of pages) {
    const item = document.createElement("li");
    const button = document.createElement("button");
    const time = document.createElement("time");
    const sentence = document.createElement("span");
    time.textContent = clock(cue.start);
    sentence.textContent = cue.text;
    button.append(time, sentence);
    button.onclick = () => { void dispatch({ type: "seek", position: cue.start }); };
    item.append(button);
    fragment.append(item);
  }
  transcript.replaceChildren(fragment);
  if (!pages.length) empty(transcript, "暂无字幕");
  get("more-cues").hidden = pages.length >= player.cueCount;
  lastCueRevision = revision;
}
function render(player: Snapshot) {
  const current = player.active === null ? undefined : player.queue[player.active];
  text("title", current?.label ?? "打开媒体");
  get("title").title = current?.label ?? "";
  text("metadata", player.loading ? "正在打开媒体…" : player.mediaDetails || "播放本地视频或音频");
  get("playing-indicator").hidden = !current || player.paused || player.loading;
  placeholder.hidden = player.hasVideo && !player.loading;
  setDisabled("empty-open", !initialized);
  get("empty-open").hidden = !!current && player.mediaDetails === "音频";
  text("placeholder-text", player.loading ? "正在打开媒体…" :
    player.error ? "无法播放此媒体" : current && player.mediaDetails === "音频" ? "音频播放" : "将媒体文件拖到这里");
  renderQueue(player);
  renderTracks(audio, player.audio, false);
  renderTracks(subtitle, player.subtitles, true);

  progress.disabled = !player.seekable;
  if (!seeking) {
    progress.max = String(Math.max(1, player.duration));
    progress.value = String(player.position);
    text("elapsed", clock(player.position));
  }
  text("duration", clock(player.duration));
  if (!volumeEditing) volume.value = String(player.volume);
  if (document.activeElement !== speed) speed.value = String(player.speed);
  setDisabled("play", !current || player.loading);
  setDisabled("previous", player.active === null || player.active < 1);
  setDisabled("next", player.active === null || player.active + 1 >= player.queue.length);
  setDisabled("back", !player.seekable);
  setDisabled("forward", !player.seekable);
  setDisabled("external", !current || player.loading || !player.mediaDetails);
  text("play", player.paused ? "▶︎" : "Ⅱ");
  get("play").setAttribute("aria-label", player.paused ? "播放" : "暂停");

  if (document.activeElement !== quality) quality.value = player.quality;
  compare.disabled = player.quality === "off";
  compare.checked = player.compare !== null;
  if (player.compare !== null && document.activeElement !== split) split.value = String(Math.round(player.compare * 100));
  get("split-field").hidden = !compare.checked;
  text("quality-status", player.qualityStatus || "画质增强已关闭");
  captions.disabled = !player.captionsAvailable;
  captions.checked = player.captionsEnabled;
  text("caption-status", player.captionsAvailable ? player.captionStatus : "字幕需要 FFmpeg 和 whisper-cli");
  setDisabled("export", player.cueCount === 0);
  pushBounds();
}
async function applyPreferences() {
  if (typeof prefs.volume === "number" && Number.isFinite(prefs.volume)) {
    await dispatch({ type: "volume", value: prefs.volume });
  }
  if (prefs.quality === "neural" || prefs.quality === "detail") {
    await dispatch({
      type: "quality", mode: prefs.quality, compare: typeof prefs.compare === "number" ? prefs.compare : null,
    });
  }
}
async function poll() {
  if (polling) return;
  polling = true;
  try {
    const state = await invoke<Status>("player_status");
    if (!state.player) {
      announce(state.error ?? "等待播放器初始化", state.error !== "播放器尚未初始化");
      return;
    }
    if (bundledCaptionModel !== state.bundledCaptionModel) {
      bundledCaptionModel = state.bundledCaptionModel;
      showModel();
    }
    if (!initialized) {
      initialized = true;
      setDisabled("open", false);
      await applyPreferences();
    }
    snapshot = state.player;
    if (state.player.error !== lastBackendError) {
      lastBackendError = state.player.error ?? "";
      if (lastBackendError) announce(lastBackendError, true, true);
    }
    if (!lastBackendError && Date.now() >= transientUntil) announce("就绪");
    render(state.player);
    if (state.player.transcriptRevision !== lastCueRevision) await loadCues(state.player);
  } catch (error) {
    announce(error, true);
  } finally { polling = false; }
}

function installTabs() {
  const tabs = Array.from(document.querySelectorAll<HTMLButtonElement>('[role="tab"]'));
  function selectTab(active: HTMLButtonElement, focus = false) {
    for (const tab of tabs) {
      const selected = tab === active;
      tab.setAttribute("aria-selected", String(selected));
      tab.tabIndex = selected ? 0 : -1;
      get(tab.getAttribute("aria-controls") ?? "").hidden = !selected;
    }
    if (focus) active.focus();
  }
  tabs.forEach((tab, index) => {
    tab.onclick = () => selectTab(tab);
    tab.onkeydown = (event) => {
      const target = event.key === "ArrowLeft" ? (index + tabs.length - 1) % tabs.length :
        event.key === "ArrowRight" ? (index + 1) % tabs.length :
        event.key === "Home" ? 0 : event.key === "End" ? tabs.length - 1 : -1;
      const next = tabs[target];
      if (next) { event.preventDefault(); selectTab(next, true); }
    };
  });
}
function relative(delta: number) {
  return snapshot?.seekable
    ? dispatch({ type: "seek", position: snapshot.position + delta }) : Promise.resolve(false);
}
function wireDesktop() {
  wire("open", openMedia);
  wire("empty-open", openMedia);
  wire("previous", () => dispatch({ type: "previous" }));
  wire("next", () => dispatch({ type: "next" }));
  wire("play", () => dispatch({ type: "toggle" }));
  wire("back", () => relative(-10));
  wire("forward", () => relative(10));
  wire("full", flipFullscreen);
  wire("external", async () => {
    const path = await open({ title: "选择外挂字幕", filters: [{ name: "字幕", extensions: ["srt", "ass", "ssa", "vtt"] }] });
    if (typeof path === "string") await dispatch({ type: "add_subtitle", path });
  });
  wire("model", async () => {
    const path = await open({ title: "选择 Whisper GGML 模型", filters: [{ name: "GGML", extensions: ["bin"] }] });
    if (typeof path === "string") { model = path; savePref("model", model); showModel(); await updateCaptions(); }
  });
  wire("default-model", async () => {
    model = "";
    savePref("model", model);
    showModel();
    await updateCaptions();
  });
  wire("export", async () => {
    const path = await save({ title: "导出 SRT", defaultPath: "Prism.srt", filters: [{ name: "SubRip", extensions: ["srt"] }] });
    if (path && await dispatch({ type: "export", path })) announce("已导出 SRT", false, true);
  });
  wire("more-cues", async () => {
    visibleCueLimit += 100;
    if (snapshot) await loadCues(snapshot);
  });
  get<HTMLFormElement>("stream-form").onsubmit = (event) => {
    event.preventDefault();
    const field = get<HTMLInputElement>("stream-url");
    void dispatch({ type: "open_stream", url: field.value.trim() }).then((ok) => {
      if (ok) field.value = "";
    });
  };
  progress.oninput = () => { seeking = true; text("elapsed", clock(progress.valueAsNumber)); };
  progress.onchange = () => {
    void dispatch({ type: "seek", position: progress.valueAsNumber }).finally(() => { seeking = false; });
  };
  progress.onblur = () => { seeking = false; };
  volume.oninput = () => { volumeEditing = true; };
  volume.onchange = () => {
    const value = volume.valueAsNumber;
    void dispatch({ type: "volume", value }).then((ok) => {
      volumeEditing = false;
      if (ok) savePref("volume", value);
    });
  };
  volume.onblur = () => { volumeEditing = false; };
  speed.onchange = () => { void dispatch({ type: "speed", value: Number(speed.value) }); };
  audio.onchange = () => { if (audio.value) void dispatch({ type: "audio", id: Number(audio.value) }); };
  subtitle.onchange = () => { void dispatch({ type: "subtitle", id: subtitle.value ? Number(subtitle.value) : null }); };
  quality.onchange = compare.onchange = split.onchange = () => { void updateQuality(); };
  captions.onchange = () => { void updateCaptions(true); };
  language.onchange = translate.onchange = () => { void updateCaptions(); };
  document.addEventListener("keydown", (event) => {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "o") {
      event.preventDefault();
      void openMedia().catch((error) => announce(error, true, true));
    } else if (event.key === "F11" || (event.key === "Escape" && fullscreen)) {
      event.preventDefault();
      void flipFullscreen();
    } else if (!event.ctrlKey && !event.metaKey && !(event.target instanceof Element &&
        event.target.closest("input, select, button, textarea"))) {
      if (event.code === "Space" && snapshot?.active !== null && snapshot) {
        event.preventDefault();
        void dispatch({ type: "toggle" });
      } else if (event.key === "ArrowLeft" || event.key === "ArrowRight") {
        event.preventDefault();
        void relative(event.key === "ArrowLeft" ? -10 : 10);
      }
    }
  });
  new ResizeObserver(pushBounds).observe(viewport);
  window.addEventListener("resize", pushBounds);
  void getCurrentWebview().onDragDropEvent((event) => {
    if (event.payload.type === "drop") void dispatch({ type: "open", paths: event.payload.paths });
  }).catch((error) => announce(error, true, true));
}

installTabs();
showModel();
setDisabled("open", true);
setDisabled("empty-open", true);
if (isTauri()) {
  wireDesktop();
  void poll();
  setInterval(() => { void poll(); }, 150);
} else {
  announce("请从 Prism 桌面应用启动播放器", true);
}
