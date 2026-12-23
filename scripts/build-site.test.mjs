import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

import { esc, pageHero, productName, releaseAssetUrl, releaseEntry, shell, updateDownloads } from "./build-site.mjs";

const DOCS = new URL("../docs/", import.meta.url);
const read = (path) => readFileSync(new URL(path, DOCS), "utf8");
const RELEASE = "https://github.com/arcusis/Zerm/releases/download/v2.8.8";
const DMG = `${RELEASE}/Zerm_2.8.8_aarch64.dmg`;
const ZIP = `${RELEASE}/Zerm-2.8.8-macos.zip`;

const REJECTED = [
  "http://github.com/arcusis/Zerm/releases/download/v1/a.dmg",
  "javascript:alert(1)",
  "data:text/html,x",
  "https://example.test/arcusis/Zerm/releases/download/v1/a.dmg",
  "https://github.com.example.test/arcusis/Zerm/releases/download/v1/a.dmg",
  "https://github.com@example.test/arcusis/Zerm/releases/download/v1/a.dmg",
  "https://user@github.com/arcusis/Zerm/releases/download/v1/a.dmg",
  "https://github.com/someone/else/releases/download/v1/a.dmg",
  "https://github.com/arcusis/Zerm/releases/download/../../../../x/y/a.dmg",
  "https://github.com/arcusis/Zerm/releases/download/v1/%2e%2e/a.dmg",
  "https://github.com/arcusis/Zerm/releases/download/v1/a.dmg?next=x",
  "https://github.com/arcusis/Zerm/releases/download/v1/a.dmg#x",
  `${RELEASE}/a.dmg" onclick="alert(1)`,
  "",
];

const HOSTILE = `"'><script>alert(1)</script>&`;
const ENCODED = "&quot;&#39;&gt;&lt;script&gt;alert(1)&lt;/script&gt;&amp;";

const release = (overrides = {}) => ({
  tag: "v2.8.8",
  name: "Zerm 2.8.8",
  prerelease: false,
  created: "2026-10-01T00:00:00Z",
  assets: [{ name: "Zerm_2.8.8_aarch64.dmg", size: 39000000, url: DMG }],
  ...overrides,
});

test("esc encodes every character that can leave text or a quoted attribute", () => {
  assert.equal(esc(HOSTILE), ENCODED);
});

test("esc encodes existing entities once, without double processing", () => {
  assert.equal(esc("&quot;<"), "&amp;quot;&lt;");
});

test("page titles and descriptions cannot break out of meta attributes", () => {
  const html = shell({ title: HOSTILE, description: HOSTILE, current: null, hero: "", body: "" });

  assert.ok(!html.includes("<script>alert"));
  assert.ok(html.includes(`<meta name="description" content="${ENCODED}" />`));
  assert.ok(html.includes(`<meta property="og:title" content="${ENCODED}" />`));
  assert.ok(html.includes(`<meta property="og:description" content="${ENCODED}" />`));
});

test("page hero treats every field as plain text", () => {
  const html = pageHero({ eyebrow: HOSTILE, title: HOSTILE, sub: "a <<b>script> c" });

  assert.ok(!html.includes("<script"));
  assert.ok(html.includes('<p class="lede">a &lt;&lt;b&gt;script&gt; c</p>'));
});

test("release tags stay inside their attributes", () => {
  const tag = `v1" onmouseover="alert(1)`;
  const html = releaseEntry(release({ tag, name: tag }), tag, "<p>notes</p>");

  assert.ok(!html.includes('" onmouseover="'));
  assert.ok(html.includes('id="v1&quot; onmouseover=&quot;alert(1)"'));
  assert.ok(html.includes("<p>notes</p>"));
});

test("only HTTPS release downloads of arcusis/Zerm are accepted", () => {
  for (const url of [DMG, ZIP]) assert.equal(releaseAssetUrl(url), url);
  for (const url of REJECTED) assert.equal(releaseAssetUrl(url), null, url);
});

test("a release with an untrusted asset URL gets no download link", () => {
  for (const url of REJECTED) {
    const html = releaseEntry(release({ assets: [{ name: "a.dmg", size: 1, url }] }), "", "");

    assert.ok(html.includes("No build attached"), url);
    assert.ok(!html.includes('class="rel-dl" href'), url);
  }
});

/** Runs docs/site.js against a stub page and a stubbed GitHub API: no network. */
async function hydrate(urls, { offline = false } = {}) {
  const element = (href = "") => ({
    href,
    textContent: "",
    dataset: {},
    classList: { add() {}, toggle() {} },
    querySelector: () => null,
  });
  const card = (platform, href) => ({ ...element(href), getAttribute: () => platform });
  const cards = [card("mac-arm", DMG), card("mac-zip", ZIP)];
  const primary = element(DMG);
  const assets = [
    { name: "Zerm_aarch64.dmg", size: 1, browser_download_url: urls.dmg },
    { name: "Zerm-macos.zip", size: 1, browser_download_url: urls.zip },
  ];
  let settled;
  const done = new Promise((resolve) => (settled = resolve));

  runInNewContext(read("site.js"), {
    URL,
    console: offline ? { warn() {} } : console,
    navigator: { userAgent: "Macintosh", platform: "MacIntel" },
    window: { matchMedia: () => ({ matches: true }) },
    document: {
      readyState: "complete",
      body: element(),
      getElementById: (id) => (id === "primary-download" ? primary : null),
      querySelector: () => null,
      querySelectorAll: (selector) => (selector.includes("download-card") ? cards : []),
    },
    fetch: async () => {
      setImmediate(settled);
      if (offline) throw new TypeError("Offline");
      return { ok: true, json: async () => [{ tag_name: "v9.0.0", assets }] };
    },
  });
  await done;
  return [primary.href, ...cards.map((c) => c.href)];
}

test("offline visitors keep the static download links", async () => {
  assert.deepEqual(await hydrate({}, { offline: true }), [DMG, DMG, ZIP]);
});

test("site.js links to legitimate release assets", async () => {
  const dmg = DMG.replaceAll("2.8.8", "9.0.0");
  const zip = ZIP.replaceAll("2.8.8", "9.0.0");

  assert.deepEqual(await hydrate({ dmg, zip }), [dmg, dmg, zip]);
});

test("site.js never turns a rejected URL into a link", async () => {
  for (const url of REJECTED) {
    const hrefs = await hydrate({ dmg: url, zip: url });

    assert.ok(!hrefs.includes(url), url);
    assert.ok(hrefs.every((href) => href.startsWith("https://github.com/arcusis/Zerm/releases")), url);
  }
});

test("a normal release keeps its anchor, download link and Latest badge", () => {
  const html = releaseEntry(release(), "v2.8.8", "");

  assert.ok(html.includes('id="v2.8.8"'));
  assert.ok(html.includes('href="#v2.8.8"'));
  assert.ok(html.includes(`href="${DMG}"`));
  assert.ok(html.includes("<h2>2.8.8</h2>"));
  assert.ok(html.includes(">Latest</span>"));
  assert.ok(html.includes("1 October 2026"));
});

const pages = () => [
  ...readdirSync(DOCS).filter((f) => f.endsWith(".html")),
  ...readdirSync(new URL("docs/", DOCS)).filter((f) => f.endsWith(".html")).map((f) => `docs/${f}`),
];

test("every published download link passes the release URL rule", () => {
  for (const page of pages()) {
    for (const [, url] of read(page).matchAll(/class="[^"]*(?:rel-dl|download-card|btn-lg)[^"]*"[^>]*href="(https:[^"]*\.(?:dmg|zip))"/g)) {
      assert.equal(releaseAssetUrl(url), url, `${page}: ${url}`);
    }
  }
});

test("pages load scripts from this site only", () => {
  for (const page of pages()) {
    for (const [, src] of read(page).matchAll(/<script\b[^>]*\bsrc="([^"]*)"/g)) {
      assert.match(src, /^\.\.?\//, `${page}: ${src}`);
    }
  }
});

test("the demo uses no microphone, speech service, or network", () => {
  const source = read("river/demo.js");

  assert.doesNotMatch(
    source,
    /getUserMedia|mediaDevices|MediaRecorder|SpeechRecognition|speechSynthesis|AudioContext|fetch\(|XMLHttpRequest|WebSocket|sendBeacon|https?:/,
  );
});

test("published pages expose one title and a working skip target without scroll effects", () => {
  for (const page of pages()) {
    const html = read(page);
    assert.equal([...html.matchAll(/<h1\b/g)].length, 1, page);
    assert.match(html, /href="#main"/, page);
    assert.match(html, /<main id="main"/, page);
    assert.doesNotMatch(html, /class="[^"]*\breveal\b/, page);
  }
});

test("each demo tab labels its panel and one is initially selected", () => {
  const html = read("index.html");
  const tabs = [...html.matchAll(/<button [^>]*role="tab"[^>]*>/g)];
  assert.equal(tabs.length, 2);
  assert.equal(tabs.filter(([tab]) => tab.includes('aria-selected="true"')).length, 1);
  for (const [tab] of tabs) {
    const id = tab.match(/id="([^"]+)"/)[1];
    const panel = tab.match(/aria-controls="([^"]+)"/)[1];
    const tag = html.match(new RegExp('<div id="' + panel + '"[^>]*>'))[0];
    assert.ok(tag.includes('role="tabpanel"'));
    assert.ok(tag.includes('aria-labelledby="' + id + '"'));
    assert.equal(tag.includes("hidden"), tab.includes('aria-selected="false"'));
  }
});

test("fallback downloads move together and reject incomplete or unpublished releases", () => {
  const html = read("index.html");
  const r = release();
  assert.throws(() => updateDownloads(html, r), /Missing or invalid download/);
  r.assets.push({ name: "Zerm-2.8.8-macos.zip", size: 40000000, url: ZIP });
  const updated = updateDownloads(html, r);
  assert.equal(updated.split(DMG).length - 1, 2);
  assert.ok(updated.includes(ZIP));
  assert.ok(updated.includes("v2.8.8 · Apple Silicon · 37.2&nbsp;MB"));
  assert.equal(updateDownloads(updated, r), updated);
  assert.throws(() => updateDownloads(html, { ...r, draft: true }), /stable release/);
  assert.throws(() => updateDownloads(html, { ...r, prerelease: true }), /stable release/);
  r.assets[0].url = "https://example.com/download.dmg";
  assert.throws(() => updateDownloads(html, r), /Missing or invalid download/);
});

test("generated pages name the product Zerm, including old release notes", () => {
  assert.equal(productName("Zerem 2.9.0 and ZEREM"), "Zerm 2.9.0 and ZERM");
  assert.equal(productName("zerem.arcusis.com Zeremy"), "zerem.arcusis.com Zeremy");
  const html = releaseEntry(release({ name: "Zerem 2.9.0" }), "v2.8.8", "");
  assert.ok(html.includes("<h2>2.9.0</h2>"));
});
