import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { FEED_PATHS, LEGACY_HOST, PRIMARY_HOST } from "../worker/hosts.mjs";
import worker from "../worker/index.mjs";

const env = {
  ASSETS: { fetch: async (request) => new Response(`asset ${new URL(request.url).pathname}`, { status: 200 }) },
};
const get = (url, init) => worker.fetch(new Request(url, init), env);

test("the primary host serves every path from the assets", async () => {
  for (const path of ["/", "/docs/permissions.html", "/appcast.xml", "/announcements.json"]) {
    const response = await get(`https://${PRIMARY_HOST}${path}`);
    assert.equal(response.status, 200, path);
    assert.equal(await response.text(), `asset ${path}`);
  }
});

test("the legacy host serves the update and announcement feeds directly", async () => {
  for (const path of FEED_PATHS) {
    for (const method of ["GET", "HEAD"]) {
      const response = await get(`https://${LEGACY_HOST}${path}`, { method });
      assert.equal(response.status, 200, `${method} ${path}`);
      assert.equal(response.headers.get("location"), null);
    }
  }
});

test("the legacy host redirects pages to the same path and query on the primary host", async () => {
  const cases = {
    "/": "https://zerm.arcusis.com/",
    "/docs/": "https://zerm.arcusis.com/docs/",
    "/docs/permissions.html?from=app#x": "https://zerm.arcusis.com/docs/permissions.html?from=app",
    "/changelog.html": "https://zerm.arcusis.com/changelog.html",
    "/appcast.xml/": "https://zerm.arcusis.com/appcast.xml/",
  };
  for (const [path, target] of Object.entries(cases)) {
    const response = await get(`https://${LEGACY_HOST}${path}`);
    assert.equal(response.status, 301, path);
    assert.equal(response.headers.get("location"), target);
  }
});

test("wrangler routes both hosts to the worker and the app uses the primary host", () => {
  const config = JSON.parse(
    readFileSync(new URL("../wrangler.jsonc", import.meta.url), "utf8").replace(/^\s*\/\/.*$/gm, "")
  );
  assert.deepEqual(config.routes.map((r) => [r.pattern, r.custom_domain]), [
    [PRIMARY_HOST, true],
    [LEGACY_HOST, true],
  ]);
  assert.equal(config.main, "./worker/index.mjs");
  assert.equal(config.assets.run_worker_first, true);
  assert.equal(config.assets.binding, "ASSETS");
  const plist = readFileSync(new URL("../Zerm/Info.plist", import.meta.url), "utf8");
  assert.match(plist, /<string>https:\/\/zerm\.arcusis\.com\/appcast\.xml<\/string>/);
});
