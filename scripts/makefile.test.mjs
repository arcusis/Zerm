import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const makefile = fileURLToPath(new URL("../Makefile", import.meta.url));

function sandbox(t) {
  const root = mkdtempSync(join(tmpdir(), "zerm build "));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  function clean() {
    execFileSync("make", ["-f", makefile, "clean", "DEPS_DIR=shared", "DEV_DERIVED_DATA=shared"], {
      cwd: root, stdio: "pipe",
    });
  }
  return { root, clean };
}

test("clean removes generated caches and preserves shared dependencies and releases", (t) => {
  const { root, clean } = sandbox(t);
  const caches = [".dev-build/Build", ".local-build/ModuleCache.noindex"];
  const retained = ["shared", ".dev-build/SourcePackages", ".release-build", "Zerm.app"];
  for (const dir of [...caches, ...retained]) {
    mkdirSync(join(root, dir), { recursive: true });
    writeFileSync(join(root, dir, "marker"), "keep");
  }
  clean();
  clean();
  for (const dir of caches) assert.ok(!existsSync(join(root, dir)), dir);
  for (const dir of retained) assert.ok(existsSync(join(root, dir, "marker")), dir);
});

test("clean refuses to traverse a symlinked build directory", (t) => {
  const { root, clean } = sandbox(t);
  const outside = join(root, "shared");
  mkdirSync(join(outside, "Build"), { recursive: true });
  symlinkSync(outside, join(root, ".dev-build"));
  assert.throws(clean, /Refusing to clean symlink/);
  assert.ok(existsSync(join(outside, "Build")));
});

test("release preflight rejects stale native pins and incomplete framework pairs", (t) => {
  const { root } = sandbox(t);
  const frameworks = ["whisper", "sherpa", "llama", "onnx"];
  for (const name of frameworks) {
    mkdirSync(join(root, name));
    writeFileSync(join(root, name, "Info.plist"), "fixture");
    writeFileSync(join(root, name, ".zerm-pinned-commit"), name);
  }
  const verify = () => execFileSync("make", [
    "-f", makefile, "verify-release-deps",
    "FRAMEWORK_PATH=whisper", "WHISPER_COMMIT=whisper",
    "SHERPA_XCFRAMEWORK=sherpa", "SHERPA_COMMIT=sherpa",
    "LLAMA_XCFRAMEWORK=llama", "LLAMA_COMMIT=llama",
    "ONNX_XCFRAMEWORK=onnx",
  ], { cwd: root, stdio: "pipe" });

  verify();
  const stamp = join(root, "sherpa", ".zerm-pinned-commit");
  writeFileSync(stamp, "old");
  assert.throws(verify, /stale sherpa/);
  writeFileSync(stamp, "sherpa");
  rmSync(join(root, "onnx", "Info.plist"));
  assert.throws(verify, /Missing onnx/);
});
