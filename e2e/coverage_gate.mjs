// Coverage gate for the backend-agnostic packages.
//
// `moon coverage report -f summary` prints one `path: covered/total` line per
// source file. The js-only runners (`stage`, `fallback`, `driver`) and the
// `cmd/*` demos are exercised by the headless-browser acceptance suite, not by
// `moon test`, so they always read 0 here and are deliberately excluded: this
// gate is about the pure scheduler and geometry math, which is what can be unit
// tested without a browser.
//
// Usage:
//   moon coverage analyze
//   moon coverage report -f summary --source-paths . > coverage-summary.txt
//   node e2e/coverage_gate.mjs coverage-summary.txt [min-percent]

import { readFileSync } from "node:fs";

const PURE_PACKAGES = ["core/", "geom/", "internal/"];
const DEFAULT_MIN_PERCENT = 90;

const path = process.argv[2];
if (!path) {
  console.error("usage: coverage_gate.mjs <coverage-summary.txt> [min-percent]");
  process.exit(2);
}
const minPercent = Number(process.argv[3] ?? DEFAULT_MIN_PERCENT);
if (!Number.isFinite(minPercent) || minPercent < 0 || minPercent > 100) {
  console.error(`min-percent must be a number in 0..100, got ${process.argv[3]}`);
  process.exit(2);
}

const rows = [];
for (const raw of readFileSync(path, "utf8").split("\n")) {
  const line = raw.trim();
  const match = /^(\S+\.mbt): (\d+)\/(\d+)$/.exec(line);
  if (!match) continue;
  const [, file, covered, total] = match;
  if (!PURE_PACKAGES.some((prefix) => file.startsWith(prefix))) continue;
  rows.push({ file, covered: Number(covered), total: Number(total) });
}

if (rows.length === 0) {
  console.error(`no pure-package rows found in ${path}; did coverage run?`);
  process.exit(2);
}

const covered = rows.reduce((sum, r) => sum + r.covered, 0);
const total = rows.reduce((sum, r) => sum + r.total, 0);
if (total === 0) {
  console.error("pure-package coverage has zero trackable lines");
  process.exit(2);
}
const percent = (100 * covered) / total;

rows.sort((a, b) => a.file.localeCompare(b.file));
for (const r of rows) {
  const pct = ((100 * r.covered) / r.total).toFixed(0).padStart(3);
  console.log(`  ${r.file.padEnd(26)} ${String(r.covered).padStart(4)}/${String(r.total).padEnd(5)} ${pct}%`);
}
console.log(`\npure packages: ${covered}/${total} lines (${percent.toFixed(1)}%)`);

// A file that becomes entirely untested is a different failure from a slow
// drift below the average, so call it out explicitly.
const untested = rows.filter((r) => r.covered === 0);
if (untested.length > 0) {
  console.error(
    `\n${untested.length} pure file(s) lost all coverage: ` +
      untested.map((r) => r.file).join(", "),
  );
  process.exit(1);
}

if (percent + 1e-9 < minPercent) {
  console.error(
    `\ncoverage ${percent.toFixed(1)}% is below the ${minPercent}% gate`,
  );
  process.exit(1);
}
console.log(`ok: ${percent.toFixed(1)}% >= ${minPercent}%`);
