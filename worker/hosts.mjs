// Host rules for the Zerm website Worker (index.mjs).
//
// zerm.arcusis.com is the site. zerem.arcusis.com is a misspelt domain that shipped in
// Zerm 2.9.0: those installs read their Sparkle feed (Info.plist SUFeedURL) and the
// announcements feed from it, so it must keep serving both files directly, with a 200
// and the same bytes, for as long as such installs exist. Every other request on the
// legacy host is a person following an old link and gets a permanent redirect.

export const PRIMARY_HOST = "zerm.arcusis.com";
export const LEGACY_HOST = "zerem.arcusis.com";

/** Paths installed apps fetch without a browser. Never redirect these. */
export const FEED_PATHS = new Set(["/appcast.xml", "/announcements.json"]);

export function legacyRedirect(request) {
  const url = new URL(request.url);
  if (url.hostname !== LEGACY_HOST || FEED_PATHS.has(url.pathname)) return null;
  const target = new URL(url.pathname + url.search, `https://${PRIMARY_HOST}`);
  return Response.redirect(target.href, 301);
}
