// Old clients read these feeds directly. Browsers get only a redirect, never a second site.
import { cpSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

const output = process.argv[2];
mkdirSync(output);
for (const feed of ["appcast.xml", "announcements.json"]) {
  cpSync(join("docs", feed), join(output, feed));
}
for (const file of readdirSync("docs", { recursive: true })) {
  if (!file.endsWith(".html")) continue;
  const path = file.replace(/(^|\/)index\.html$/, "$1");
  const target = "https://zerem.arcusis.com/" + path.split("/").map(encodeURIComponent).join("/");
  const destination = join(output, file);
  mkdirSync(dirname(destination), { recursive: true });
  writeFileSync(destination, `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<title>Zerm has moved</title>
<link rel="canonical" href="${target}">
<script>location.replace("${target}" + location.search + location.hash)</script>
<meta http-equiv="refresh" content="0;url=${target}">
</head><body><a href="${target}">Continue to Zerm</a></body></html>
`);
}
