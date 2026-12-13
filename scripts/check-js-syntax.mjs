import { readFile } from "node:fs/promises";
import { Script } from "node:vm";

const targets = [
  "assets/js/core/route-guard.js",
  "assets/js/core/shared-track-import.js",
  "assets/js/core/guest-storage.js",
  "assets/js/pages/auth-pages.js",
  "assets/js/pages/invite-acceptance.js",
  "assets/js/pages/admin.js",
  "pages/app/dashboard.html"
];

let failed = false;
for (const file of targets) {
  const content = await readFile(file, "utf8");
  let source = content;
  if (file.endsWith(".html")) {
    const scripts = [...content.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi)];
    if (!scripts.length) throw new Error("No inline script found in " + file);
    source = scripts[scripts.length - 1][1];
  }
  try {
    new Script(source, { filename: file });
    process.stdout.write("PASS " + file + "\n");
  } catch (error) {
    failed = true;
    process.stderr.write("FAIL " + file + ": " + error.message + "\n");
  }
}
if (failed) process.exitCode = 1;
