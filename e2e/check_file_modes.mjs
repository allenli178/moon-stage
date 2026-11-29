// Packaging pre-check: every tracked file that `moon package` will put in the
// archive must be group/world readable (0644, or 0755 for scripts), otherwise a
// restrictive local umask leaks into the published archive's zip metadata.
//
// This is not cosmetic. With a 0600 file the archive's content is still correct,
// so nothing breaks for consumers, but "rebuild from the git tag" and
// "download from mooncakes.io" stop producing byte-identical archives, which
// defeats the point of publishing a reproducible package. See the 0.3.1
// "Fixed" entry in CHANGELOG.md.
//
// Usage:
//   node e2e/check_file_modes.mjs [root]

import { statSync } from "node:fs";
import { join, relative } from "node:path";
import { execFileSync } from "node:child_process";

const root = process.argv[2] ?? process.cwd();

let files;
try {
  files = execFileSync("git", ["ls-files", "-z"], { cwd: root, encoding: "utf8" })
    .split("\0")
    .filter(Boolean);
} catch (error) {
  console.error(`cannot list tracked files under ${root}: ${error.message}`);
  process.exit(2);
}

if (files.length === 0) {
  console.error(`no tracked files under ${root}; not a git worktree?`);
  process.exit(2);
}

const bad = [];
for (const file of files) {
  const path = join(root, file);
  let mode;
  try {
    mode = statSync(path).mode & 0o777;
  } catch (error) {
    console.error(`cannot stat ${relative(root, path)}: ${error.message}`);
    process.exit(2);
  }
  // 0644 and 0755 both have group/other read; anything stricter does not.
  if ((mode & 0o044) !== 0o044) {
    bad.push({ file, mode: mode.toString(8).padStart(4, "0") });
  }
}

if (bad.length > 0) {
  console.error(`${bad.length} tracked file(s) are not group/world readable:`);
  for (const b of bad) console.error(`  ${b.mode}  ${b.file}`);
  console.error("\nfix: chmod 644 the files above (keep 755 for scripts)");
  process.exit(1);
}
console.log(`ok: all ${files.length} tracked files are group/world readable`);
