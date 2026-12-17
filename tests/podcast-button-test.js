// 1.19.24: زر بودكاست «تك الخليج» يشغّل داخل الصفحة فقط (تصحيح 1.19.18).
// جلب latest.json عند تحميل الصفحة وتجهيز audio دون تشغيل تلقائي، النقرة
// الأولى تشغّل فوراً، إيقاف/استئناف واضح، fallback مضمّن بالحلقة نفسها
// وصوتها، وعند خطأ الصوت رسالة وزر إعادة فقط — لا روابط خارجية إطلاقاً.
// node tests/podcast-button-test.js
"use strict";
const fs = require("fs"), path = require("path"), assert = require("assert"), vm = require("vm");
const root = path.join(__dirname, "..");
const html = fs.readFileSync(path.join(root, "index.html"), "utf8");
const sw = fs.readFileSync(path.join(root, "sw.js"), "utf8");
let n = 0; const ok = (c, m) => { assert(c, m); n++; };
const FALLBACK_AUDIO = "https://anchor.fm/s/11b918a18/podcast/play/131630959/https%3A%2F%2Fd3ctxlq1ktw2nl.cloudfront.net%2Fstaging%2F2026-11-17%2F04701453-fa16-4ddf-999b-43ed8a205d77.mp3";

ok(html.includes('var APP_VERSION="1.19.24"'), "portal 1.19.24");
ok(html.includes("الإصدار 1.19.24</title>"), "title 1.19.24");
ok(sw.includes("home-net-v1.19.24"), "sw cache bumped");
ok(html.includes("assistant/home-agent.bat?v=1.19.24"), "home-agent link bumped");
ok(html.includes("assistant/modem-check.bat?v=1.19.24"), "modem-check link bumped");
ok(html.includes("home-agent-17"), "home-agent-17 from presence merge kept");
ok(html.includes('id="btnPodcast" type="button" aria-pressed="false">▶ تك الخليج — أحدث حلقة</button>'), "exact button label + aria-pressed");
ok(html.indexOf('id="authBtns"') < html.indexOf('id="btnPodcast"'), "auth buttons untouched before podcast bar");
ok(html.indexOf('id="btnPodcast"') < html.indexOf('<main class="wrap" id="app">'), "button at top, above main");
ok(html.includes(".podcast-btn{font-size:1.15rem"), "large font button");
ok(!html.includes("podcastOverlay") && !html.includes("btnPodcastClose"), "no overlay/dialog anymore");

const m = html.match(/\/\*PODCAST_START[\s\S]*?\/\*PODCAST_END\*\//);
ok(m, "podcast block extractable");
const block = m[0];
ok(!block.includes("innerHTML"), "remote text never via innerHTML");
ok(block.includes("textContent"), "textContent rendering present");
ok(!/autoplay/.test(block), "no autoplay anywhere in block");
ok(!block.includes("firebase") && !block.includes("authBtns"), "podcast block does not touch login");
for (const ext of ["instagram", "facebook", "spotify.com", "apple.com", "muse.ai", "_blank"])
  ok(!block.toLowerCase().includes(ext), "no external link surface: " + ext);
ok(block.includes("https://halshuhib.github.io/netguard-pro/podcast/latest.json"), "central latest.json");
ok(block.includes("cache:'no-store'"), "fresh fetch, no stale cache");
ok(block.includes("preload='metadata'"), "audio prepared at load, metadata only");

class El {
  constructor(tag) {
    this.tagName = String(tag || "div").toUpperCase();
    this.children = []; this.listeners = {}; this.attrs = {};
    this.textContent = ""; this.className = ""; this.hidden = false;
    this.controls = false; this.preload = ""; this.src = ""; this.type = "";
    this.paused = true; this.ended = false; this.currentTime = 0;
    this.playCalls = 0; this.loadCalls = 0; this.parentNode = null; this.playImpl = null;
  }
  get firstChild() { return this.children[0] || null; }
  appendChild(c) { c.parentNode = this; this.children.push(c); return c; }
  removeChild(c) { this.children = this.children.filter(x => x !== c); c.parentNode = null; return c; }
  addEventListener(t, fn) { (this.listeners[t] = this.listeners[t] || []).push(fn); }
  dispatch(t, ev) { return (this.listeners[t] || []).map(fn => fn(ev || { target: this })); }
  click() { return Promise.all(this.dispatch("click")); }
  setAttribute(k, v) { this.attrs[k] = v; }
  getAttribute(k) { return this.attrs[k]; }
  play() {
    this.playCalls++;
    if (this.playImpl) return this.playImpl();
    this.paused = false; this.ended = false; this.dispatch("playing");
    return Promise.resolve();
  }
  pause() { this.paused = true; this.dispatch("pause"); }
  load() { this.loadCalls++; }
  querySelector(sel) {
    const tag = sel.toUpperCase();
    const walk = el => {
      for (const c of el.children) { if (c.tagName === tag) return c; const r = walk(c); if (r) return r; }
      return null;
    };
    return walk(this);
  }
  findAll(tag, out) {
    out = out || [];
    for (const c of this.children) { if (c.tagName === tag) out.push(c); c.findAll(tag, out); }
    return out;
  }
}
function makeEnv(fetchImpl) {
  const els = {};
  for (const id of ["btnPodcast", "podcastTitle", "podcastDate", "podcastStatus", "podcastBody"])
    els[id] = new El(id === "btnPodcast" ? "button" : "div");
  const fetchCalls = [];
  const sandbox = {
    console, URL, AbortController, setTimeout, clearTimeout,
    fetch: (url, opts) => { fetchCalls.push([url, opts]); return fetchImpl(url, opts); },
    document: {
      readyState: "complete",
      getElementById: id => els[id] || null,
      createElement: tag => new El(tag),
      addEventListener: () => {},
    },
  };
  sandbox.window = sandbox; sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(block, sandbox);
  return { els, fetchCalls, P: sandbox.window.TakAlkhaleejPodcast };
}

(async () => {
  // ١) تحميل الصفحة: جلب مركزي + تجهيز صوت fallback، دون تشغيل
  let env = makeEnv(async () => { throw new Error("offline"); });
  let P = env.P;
  ok(P, "podcast API exposed");
  ok(env.fetchCalls.length === 1 && env.fetchCalls[0][0] === P.LATEST_URL, "latest.json fetched at page load");
  ok(env.fetchCalls[0][1].cache === "no-store", "fetch no-store");
  ok(P.FALLBACK.date === "2026-12-17", "fallback date");
  ok(P.FALLBACK.title === "أخبار التكنولوجيا اليومية: رقائق ووكلاء ومنافسة", "fallback title = documented latest");
  ok(P.FALLBACK.audioUrl === FALLBACK_AUDIO, "fallback audio = documented enclosure");
  let audio = env.els.podcastBody.findAll("AUDIO")[0];
  ok(audio, "audio element prepared at load");
  ok(audio.controls === true && audio.preload === "metadata", "controls + preload metadata");
  ok(audio.src === FALLBACK_AUDIO, "fallback audio prepared before fetch resolves");
  ok(audio.playCalls === 0 && audio.paused === true, "no autoplay at load");
  ok(env.els.podcastTitle.textContent === P.FALLBACK.title, "fallback title shown at load");
  ok(env.els.podcastDate.textContent.includes("2026-12-17"), "fallback date shown at load");
  ok(env.els.podcastBody.findAll("A").length === 0, "no links at load");

  for (const good of [FALLBACK_AUDIO, "https://anchor.fm/s/x/podcast/play/1/a.mp3",
    "https://d3ctxlq1ktw2nl.cloudfront.net/staging/a.mp3"])
    ok(P.safeUrl(good) === good, "allowed: " + good);
  for (const bad of ["javascript:alert(1)", "data:audio/mpeg;base64,AAAA",
    "http://anchor.fm/a.mp3", "//anchor.fm/a.mp3",
    "https://cloudfront.net/a.mp3", "https://evilcloudfront.net/a.mp3",
    "https://x.cloudfront.net.evil.com/a.mp3", "https://anchor.fm.evil.com/a.mp3",
    "https://evilanchor.fm/a.mp3", "https://www.instagram.com/reel/x/",
    "https://facebook.com/reel/1/", "https://open.spotify.com/episode/1",
    "https://muse.ai/podcasts/ep.mp3", "https://user:pass@anchor.fm/a.mp3",
    "", "   ", null, undefined, 42, {}])
    ok(P.safeUrl(bad) === "", "rejected: " + String(bad));

  const norm = P.normalizeEpisode({
    title: "<img src=x onerror=alert(1)>", date: "2026-12-18",
    audioUrl: "https://anchor.fm/a.mp3",
    instagramUrl: "https://www.instagram.com/reel/x/",
    facebookUrl: "https://facebook.com/reel/1/", spotifyUrl: "https://open.spotify.com/episode/1",
  });
  ok(norm.title === "<img src=x onerror=alert(1)>", "malicious title kept as plain text");
  ok(norm.audioUrl === "https://anchor.fm/a.mp3", "valid audio kept");
  ok(!("instagramUrl" in norm) && !("facebookUrl" in norm) && !("spotifyUrl" in norm), "external link fields dropped");
  ok(P.normalizeEpisode({ title: "بلا صوت", instagramUrl: "https://www.instagram.com/reel/x/" }) === null,
    "episode without valid audio rejected (fallback instead)");
  ok(P.normalizeEpisode(null) === null && P.normalizeEpisode({}) === null, "invalid payload rejected");

  // فشل الجلب: fallback + رسالة، النقرة الأولى تشغّل فوراً، إيقاف/استئناف
  await P.ready;
  ok(env.els.podcastStatus.textContent.includes("تعذّر جلب أحدث حلقة الآن"), "explicit fetch-failure message");
  ok(env.els.podcastTitle.textContent === P.FALLBACK.title, "fallback stays on fetch failure");
  const clickPromise = env.els.btnPodcast.click();
  ok(audio.playCalls === 1, "first click plays immediately, no waiting");
  await clickPromise;
  ok(env.els.btnPodcast.textContent.includes("إيقاف مؤقت"), "clear pause label while playing");
  ok(env.els.btnPodcast.getAttribute("aria-pressed") === "true", "aria-pressed true while playing");
  ok(env.els.podcastStatus.textContent.includes("يعمل الآن داخل الصفحة"), "playing status explicit");
  await env.els.btnPodcast.click();
  ok(audio.paused === true, "second click pauses");
  ok(env.els.btnPodcast.textContent.includes("استئناف"), "clear resume label when paused");
  ok(env.els.btnPodcast.getAttribute("aria-pressed") === "false", "aria-pressed false when paused");
  ok(env.els.podcastStatus.textContent.includes("متوقف مؤقتاً"), "paused status explicit");
  await env.els.btnPodcast.click();
  ok(audio.playCalls === 2 && audio.paused === false, "third click resumes");
  audio.ended = true; audio.paused = true; audio.dispatch("ended");
  ok(env.els.podcastStatus.textContent.includes("انتهت الحلقة"), "ended status explicit");
  await env.els.btnPodcast.click();
  ok(audio.playCalls === 3 && audio.currentTime === 0, "click after end restarts in page");

  // ٢) جلب ناجح بحلقة أحدث قبل النقر
  env = makeEnv(async () => ({ ok: true, json: async () => ({
    title: "حلقة أحدث", date: "2026-12-18",
    audioUrl: "https://d123.cloudfront.net/ep.mp3",
    instagramUrl: "https://www.instagram.com/reel/y/",
  }) }));
  P = env.P; await P.ready;
  audio = env.els.podcastBody.findAll("AUDIO")[0];
  ok(env.els.podcastTitle.textContent === "حلقة أحدث", "central title replaces fallback");
  ok(audio.src === "https://d123.cloudfront.net/ep.mp3", "central audio prepared");
  ok(audio.playCalls === 0, "still no autoplay after fetch");
  ok(env.els.podcastStatus.textContent === "", "no failure message on success");
  await env.els.btnPodcast.click();
  ok(audio.playCalls === 1 && audio.paused === false, "click plays central episode in page");
  ok(env.els.podcastBody.findAll("A").length === 0, "no external links in success path");

  // ٣) حمولة مركزية بلا صوت صالح: fallback بصوته
  env = makeEnv(async () => ({ ok: true, json: async () => ({
    title: "حلقة بروابط فقط", date: "2026-12-19",
    audioUrl: "https://evil.com/x.mp3",
    instagramUrl: "https://www.instagram.com/reel/z/",
  }) }));
  P = env.P; await P.ready;
  audio = env.els.podcastBody.findAll("AUDIO")[0];
  ok(env.els.podcastTitle.textContent === P.FALLBACK.title, "invalid central payload -> fallback");
  ok(audio.src === FALLBACK_AUDIO, "fallback audio kept");
  ok(env.els.podcastBody.findAll("A").length === 0, "external links never rendered");

  // ٤) نقرة قبل اكتمال الجلب: فوري، والجلب المتأخر لا يقطع
  let resolveFetch;
  env = makeEnv(() => new Promise(res => { resolveFetch = res; }));
  P = env.P;
  audio = env.els.podcastBody.findAll("AUDIO")[0];
  const early = env.els.btnPodcast.click();
  ok(audio.playCalls === 1, "click before fetch resolves plays fallback immediately");
  await early;
  resolveFetch({ ok: true, json: async () => ({
    title: "حلقة وصلت متأخرة", date: "2026-12-18",
    audioUrl: "https://d999.cloudfront.net/late.mp3",
  }) });
  await P.ready;
  ok(audio.src === FALLBACK_AUDIO, "late fetch does not swap audio mid-play");
  ok(env.els.podcastTitle.textContent === P.FALLBACK.title, "late fetch does not swap title mid-play");

  // ٥) خطأ صوت: رسالة وزر إعادة فقط
  env = makeEnv(async () => { throw new Error("offline"); });
  P = env.P; await P.ready;
  audio = env.els.podcastBody.findAll("AUDIO")[0];
  audio.dispatch("error");
  ok(env.els.podcastBody.findAll("BUTTON").length === 0, "preload error before click stays silent");
  await env.els.btnPodcast.click();
  audio.paused = true; audio.dispatch("error");
  ok(env.els.podcastStatus.textContent.includes("تعذّر تشغيل الصوت داخل الصفحة"), "explicit audio-error message");
  let buttons = env.els.podcastBody.findAll("BUTTON");
  ok(buttons.length === 1 && buttons[0].textContent.includes("إعادة المحاولة"), "retry button only");
  ok(env.els.podcastBody.findAll("A").length === 0, "no external links on audio error");
  const loadsBefore = audio.loadCalls;
  await buttons[0].click();
  ok(audio.loadCalls === loadsBefore + 1, "retry reloads audio");
  ok(audio.playCalls === 2 && audio.paused === false, "retry plays again in page");
  ok(env.els.podcastBody.findAll("BUTTON").length === 0, "retry button cleared on playing");

  // ٦) رفض play()
  env = makeEnv(async () => { throw new Error("offline"); });
  P = env.P; await P.ready;
  audio = env.els.podcastBody.findAll("AUDIO")[0];
  audio.playImpl = () => Promise.reject(new Error("NotAllowedError"));
  await env.els.btnPodcast.click();
  ok(env.els.podcastStatus.textContent.includes("تعذّر تشغيل الصوت داخل الصفحة"), "play() rejection -> explicit message");
  buttons = env.els.podcastBody.findAll("BUTTON");
  ok(buttons.length === 1 && buttons[0].textContent.includes("إعادة المحاولة"), "play() rejection -> retry only");
  ok(env.els.podcastBody.findAll("A").length === 0, "play() rejection -> no external links");

  console.log("1.19.24 podcast in-page player OK (" + n + " checks)");
})().catch(e => { console.error(e); process.exit(1); });
