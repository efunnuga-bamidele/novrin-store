// Copies the website UI into web/ and locks it down for the desktop window.
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const site = join(here, "..", "..", "site");
const web = join(here, "..", "web");
rmSync(web, { recursive: true, force: true });
mkdirSync(web, { recursive: true });
for (const f of ["app.js", "motion.js", "styles.css", "icons"]) cpSync(join(site, f), join(web, f), { recursive: true });
const csp = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' https: data:; connect-src https://efunnuga-bamidele.github.io";
let html = readFileSync(join(site, "index.html"), "utf8")
  .replace('<meta charset="utf-8">', `<meta charset="utf-8">\n  <meta http-equiv="Content-Security-Policy" content="${csp}">`)
  .replace(/\s*<link rel="manifest"[^>]*>/, "");
writeFileSync(join(web, "index.html"), html);
console.log("copied site UI to web/");
