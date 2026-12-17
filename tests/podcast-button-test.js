// 1.19.19: زر بودكاست «تك الخليج» أعلى الصفحة (سياسة موحدة مع حِصن الشبكة).
// فتح/إغلاق، fallback مضمّن عند فشل الجلب المركزي، مشغل <audio> دون تشغيل
// تلقائي، وروابط https من قائمة سماح فقط مع textContent للنصوص البعيدة.
// node tests/podcast-button-test.js
"use strict";
const fs = require("fs"), path = require("path"), assert = require("assert"), vm = require("vm");
const root = path.join(__dirname, "..");
const html = fs.readFileSync(path.join(root, "index.html"), "utf8");
const sw = fs.readFileSync(path.join(root, "sw.js"), "utf8");
let n = 0; const ok = (c, m) => { assert(c, m); n++; };

// إصدار وكاش
ok(html.includes('var APP_VERSION="1.19.19"'), "portal 1.19.19");
ok(html.includes("الإصدار 1.19.19</title>"), "title 1.19.19");
ok(sw.includes("home-net-v1.19.19"), "sw cache bumped");

// زر بسيط أعلى الصفحة: بعد الترويسة (وأزرار الدخول) وقبل المحتوى، خط كبير
ok(html.includes(">▶ تك الخليج — أحدث حلقة</button>"), "exact button label");
ok(html.indexOf('id="authBtns"') < html.indexOf('id="btnPodcast"'), "auth buttons untouched before podcast bar");
ok(html.indexOf('id="btnPodcast"') < html.indexOf('<main class="wrap" id="app">'), "button at top, above main");
ok(html.includes(".podcast-btn{font-size:1.15rem"), "large font button");
ok(html.includes('aria-haspopup="dialog"') && html.includes('aria-expanded="false"'), "dialog aria wiring");
ok(html.includes('id="podcastOverlay" hidden'), "panel hidden until click");
ok(html.includes('role="dialog"') && html.includes('aria-modal="true"'), "panel is a dialog");
ok(html.includes(">✕ إغلاق</button>"), "clear close button");

// كتلة البودكاست مستقلة: لا Firebase/دخول، لا innerHTML، لا autoplay
const m = html.match(/\/\*PODCAST_START[\s\S]*?\/\*PODCAST_END\*\//);
ok(m, "podcast block extractable");
const block = m[0];
ok(!block.includes("innerHTML"), "remote text never via innerHTML (textContent only)");
ok(block.includes("textContent"), "textContent rendering present");
ok(!/autoplay/.test(block.replace(/لا تشغيل تلقائي[^\n]*/g, "")), "no autoplay anywhere in block");
ok(!block.includes("firebase") && !block.includes("authBtns"), "podcast block does not touch login");
ok(block.includes("https://halshuhib.github.io/netguard-pro/podcast/latest.json"), "central latest.json");
ok(block.includes("cache:'no-store'"), "fresh fetch, no stale cache");

// DOM وهمي صغير يكفي لسلوك الفتح/الإغلاق/العرض
class El {
  constructor(tag) {
    this.tagName = String(tag || "div").toUpperCase();
    this.children = []; this.listeners = {}; this.attrs = {};
    this.textContent = ""; this.className = ""; this.hidden = false;
    this.controls = false; this.preload = ""; this.src = ""; this.href = "";
    this.target = ""; this.rel = ""; this.paused = false; this.focused = false;
  }
  get firstChild() { return this.children[0] || null; }
  appendChild(c) { this.children.push(c); return c; }
  removeChild(c) { this.children = this.children.filter(x => x !== c); return c; }
  addEventListener(t, fn) { (this.listeners[t] = this.listeners[t] || []).push(fn); }
  dispatch(t, ev) { return (this.listeners[t] || []).map(fn => fn(ev || { target: this })); }
  click() { return Promise.all(this.dispatch("click")); }
  setAttribute(k, v) { this.attrs[k] = v; }
  getAttribute(k) { return this.attrs[k]; }
  focus() { this.focused = true; }
  pause() { this.paused = true; }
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
const els = {};
for (const id of ["btnPodcast", "podcastOverlay", "btnPodcastClose", "podcastTitle", "podcastDate", "podcastStatus", "podcastBody"])
  els[id] = new El(id === "btnPodcast" || id === "btnPodcastClose" ? "button" : "div");
els.podcastOverlay.hidden = true;
const docListeners = {};
let fetchImpl = async () => { throw new Error("offline"); };
const fetchCalls = [];
const sandbox = {
  console, URL, AbortController, setTimeout, clearTimeout,
  fetch: (url, opts) => { fetchCalls.push([url, opts]); return fetchImpl(url, opts); },
  document: {
    readyState: "complete",
    getElementById: id => els[id] || null,
    createElement: tag => new El(tag),
    addEventListener: (t, fn) => { (docListeners[t] = docListeners[t] || []).push(fn); },
  },
};
sandbox.window = sandbox; sandbox.globalThis = sandbox;
vm.createContext(sandbox);
vm.runInContext(block, sandbox);
const P = sandbox.window.TakAlkhaleejPodcast;
ok(P, "podcast API exposed");
ok(fetchCalls.length === 0, "no fetch on page load (login unaffected)");

// fallback مضمّن حرفياً كما في المواصفة الموحدة
ok(P.FALLBACK.date === "2026-12-17", "fallback date");
ok(P.FALLBACK.title === "دفاع مقيد وثغرة مفتوحة ورقائق عملاقة", "fallback title");
ok(P.FALLBACK.audioUrl === "", "fallback audioUrl empty");
ok(P.FALLBACK.instagramUrl === "https://www.instagram.com/reel/DhCaLt6sP-L/", "fallback instagram");
ok(P.FALLBACK.facebookUrl === "https://facebook.com/reel/1493011012938366/", "fallback facebook");

// قائمة السماح: https فقط ونطاقات معروفة فقط
for (const good of [
  "https://www.instagram.com/reel/x/", "https://instagram.com/reel/x/",
  "https://facebook.com/reel/1/", "https://www.facebook.com/reel/1/",
  "https://muse.ai/podcasts/feed/1/ep.mp3",
  "https://open.spotify.com/episode/1", "https://podcasts.apple.com/us/podcast/id1",
]) ok(P.safeUrl(good) === good, "allowed: " + good);
for (const bad of [
  "javascript:alert(1)", "data:text/html,<script>1</script>",
  "http://www.instagram.com/reel/x/", "//www.instagram.com/reel/x/",
  "https://evil.com/reel/x/", "https://instagram.com.evil.com/reel/x/",
  "https://evilinstagram.com/reel/x/", "https://instagram.com@evil.com/reel/x/",
  "https://user:pass@facebook.com/reel/1/", "", "   ", null, undefined, 42, {},
]) ok(P.safeUrl(bad) === "", "rejected: " + String(bad));

// تطبيع حمولة مركزية: عنوان خبيث يبقى نصاً، وروابط خبيثة تسقط
const evil = P.normalizeEpisode({
  title: "<img src=x onerror=alert(1)>", date: "2026-12-18",
  audioUrl: "javascript:alert(1)",
  instagramUrl: "https://evil.com/x", facebookUrl: "https://facebook.com/reel/9/",
});
ok(evil.title === "<img src=x onerror=alert(1)>", "malicious title kept as plain text for textContent");
ok(evil.audioUrl === "" && evil.instagramUrl === "", "malicious audio/instagram dropped");
ok(evil.facebookUrl === "https://facebook.com/reel/9/", "valid facebook kept");
ok(P.normalizeEpisode(null) === null && P.normalizeEpisode({}) === null, "invalid payload rejected");
ok(P.episodeView(evil).mode === "links", "no audio -> links mode");
ok(P.episodeView({ audioUrl: "https://muse.ai/a.mp3", instagramUrl: "https://instagram.com/x" }).mode === "audio",
  "audioUrl -> player mode (no social buttons)");

(async () => {
  // ١) نقر الزر + فشل الجلب: لوحة مفتوحة، fallback، رسالة صريحة، زرا إنستغرام/فيسبوك
  fetchImpl = async () => { throw new Error("offline"); };
  await els.btnPodcast.click();
  ok(els.podcastOverlay.hidden === false, "panel opens on click");
  ok(els.btnPodcast.getAttribute("aria-expanded") === "true", "aria-expanded true on open");
  ok(fetchCalls.length === 1 && fetchCalls[0][0] === P.LATEST_URL, "central json fetched on click");
  ok(fetchCalls[0][1].cache === "no-store", "fetch no-store");
  ok(els.podcastTitle.textContent === P.FALLBACK.title, "fallback title shown on fetch failure");
  ok(els.podcastDate.textContent.includes("2026-12-17"), "fallback date shown");
  ok(els.podcastStatus.textContent.includes("تعذّر جلب أحدث حلقة الآن"), "explicit fetch-failure message");
  let links = els.podcastBody.findAll("A");
  ok(links.length === 2, "instagram + facebook buttons when no audio");
  ok(links[0].href === P.FALLBACK.instagramUrl && links[0].textContent.includes("إنستغرام"), "instagram button");
  ok(links[1].href === P.FALLBACK.facebookUrl && links[1].textContent.includes("فيسبوك"), "facebook button");
  ok(links.every(a => a.target === "_blank" && a.rel.includes("noopener")), "links open safely");
  ok(els.podcastBody.findAll("AUDIO").length === 0, "no player without audioUrl");

  // ٢) إغلاق واضح
  await els.btnPodcastClose.click();
  ok(els.podcastOverlay.hidden === true, "close button hides panel");
  ok(els.btnPodcast.getAttribute("aria-expanded") === "false", "aria-expanded false on close");

  // ٣) جلب ناجح مع audioUrl: مشغل فقط، دون تشغيل تلقائي، وEscape يغلق ويوقف الصوت
  fetchImpl = async () => ({
    ok: true,
    json: async () => ({
      title: "حلقة جديدة", date: "2026-12-18",
      audioUrl: "https://muse.ai/podcasts/ep.mp3",
      instagramUrl: "https://www.instagram.com/reel/y/",
      facebookUrl: "https://facebook.com/reel/2/",
    }),
  });
  await els.btnPodcast.click();
  ok(els.podcastTitle.textContent === "حلقة جديدة", "central title replaces fallback");
  ok(els.podcastDate.textContent.includes("2026-12-18"), "central date shown");
  ok(els.podcastStatus.textContent === "", "no failure message on success");
  const audios = els.podcastBody.findAll("AUDIO");
  ok(audios.length === 1, "audio player when audioUrl present");
  ok(audios[0].controls === true && audios[0].preload === "none", "controls + preload none");
  ok(audios[0].src === "https://muse.ai/podcasts/ep.mp3", "audio src from central json");
  ok(!("autoplay" in audios[0].attrs) && !audios[0].autoplay, "no autoplay attribute");
  ok(els.podcastBody.findAll("A").length === 0, "no social buttons in audio mode");
  (docListeners.keydown || []).forEach(fn => fn({ key: "Escape" }));
  ok(els.podcastOverlay.hidden === true, "Escape closes panel");
  ok(audios[0].paused === true, "audio paused on close");

  // ٤) حمولة مركزية كل روابطها خبيثة: لا مشغل ولا روابط، رسالة صريحة
  fetchImpl = async () => ({
    ok: true,
    json: async () => ({
      title: "حلقة بروابط خبيثة", date: "2026-12-19",
      audioUrl: "https://evil.com/x.mp3",
      instagramUrl: "javascript:alert(1)", facebookUrl: "http://facebook.com/reel/3/",
    }),
  });
  await els.btnPodcast.click();
  ok(els.podcastBody.findAll("AUDIO").length === 0, "malicious audioUrl never becomes player");
  ok(els.podcastBody.findAll("A").length === 0, "malicious links never rendered");
  ok(els.podcastBody.children[0].textContent.includes("لا يوجد رابط استماع صالح"),
    "explicit no-valid-link message");

  // ٥) رد HTTP فاشل (404 قبل نشر latest.json في حِصن): fallback + رسالة
  fetchImpl = async () => ({ ok: false, status: 404, json: async () => ({}) });
  await els.btnPodcast.click();
  ok(els.podcastTitle.textContent === P.FALLBACK.title, "404 -> fallback episode");
  ok(els.podcastStatus.textContent.includes("تعذّر جلب أحدث حلقة الآن"), "404 -> explicit message");
  await els.btnPodcastClose.click();
  ok(els.podcastOverlay.hidden === true, "panel closes after fallback");

  console.log("1.19.19 podcast button OK (" + n + " checks)");
})().catch(e => { console.error(e); process.exit(1); });
