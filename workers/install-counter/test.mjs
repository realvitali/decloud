import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import {
  counterKeys,
  handleInstallCount,
  normalizeArch,
  validateInstallPayload,
} from "./src/index.js";

const VALID = {
  os: "linux",
  arch: "x86_64",
  version: "0.6.1",
  status: "success",
};

function memoryKv(seed = {}) {
  const map = new Map(Object.entries(seed));
  return {
    map,
    async get(key) {
      return map.has(key) ? map.get(key) : null;
    },
    async put(key, value) {
      map.set(key, String(value));
    },
  };
}

function post(body, url = "http://127.0.0.1/install") {
  const init = { method: "POST" };
  if (body !== undefined) init.body = body;
  return new Request(url, init);
}

test("validate accepts the four fields and normalizes arm64", () => {
  const payload = validateInstallPayload({ ...VALID, arch: "arm64" });
  assert.deepEqual(payload, { ...VALID, arch: "aarch64" });
  assert.equal(normalizeArch("arm64"), "aarch64");
  assert.deepEqual(counterKeys(payload).sort(), [
    "arch:aarch64:success",
    "os:linux:success",
    "status:success",
    "version:0.6.1:success",
  ]);
});

test("validate rejects extra fields, missing fields, and lookalikes", () => {
  assert.equal(validateInstallPayload({ ...VALID, host: "box.local" }), null);
  assert.equal(validateInstallPayload({ os: "linux", arch: "x86_64", version: "0.6.1" }), null);
  assert.equal(validateInstallPayload({ ...VALID, status: "error" }), null);
  assert.equal(validateInstallPayload({ ...VALID, os: "Linux" }), null);
  assert.equal(validateInstallPayload({ ...VALID, version: "0.6.1-dirty" }), null);
  assert.equal(validateInstallPayload({ ...VALID, arch: "x86_64/../etc" }), null);
  assert.equal(validateInstallPayload(["linux"]), null);
  assert.equal(validateInstallPayload(null), null);
  const polluted = JSON.parse(
    '{"os":"linux","arch":"x86_64","version":"0.6.1","status":"success","__proto__":{"x":1}}',
  );
  assert.equal(validateInstallPayload(polluted), null);
});

test("accepted ping stores only aggregate counters", async () => {
  const kv = memoryKv();
  const res = await handleInstallCount(post(JSON.stringify(VALID)), {
    INSTALL_COUNTS: kv,
  });
  assert.equal(res.status, 204);
  assert.equal(await res.text(), "");
  assert.deepEqual(
    [...kv.map.keys()].sort(),
    counterKeys(validateInstallPayload(VALID)).sort(),
  );
  assert.equal(kv.map.get("status:success"), "1");
  const again = await handleInstallCount(
    post(JSON.stringify({ ...VALID, status: "fail" })),
    { INSTALL_COUNTS: kv },
  );
  assert.equal(again.status, 204);
  assert.equal(kv.map.get("status:success"), "1");
  assert.equal(kv.map.get("status:fail"), "1");
  assert.equal(kv.map.get("os:linux:fail"), "1");
});

test("rejected requests do not touch KV and do not echo input", async () => {
  const kv = memoryKv();
  const host = "secret-host.internal";
  const cases = [
    post(JSON.stringify({ ...VALID, host }), "http://" + host + "/install?id=abc"),
    post(JSON.stringify({ ...VALID, os: host })),
    post("not-json " + host),
    post("x".repeat(300) + host),
    new Request("http://" + host + "/count", { method: "GET" }),
  ];
  for (const request of cases) {
    const res = await handleInstallCount(request, { INSTALL_COUNTS: kv });
    const text = await res.text();
    assert.notEqual(res.status, 204);
    assert.equal(text.includes(host), false);
  }
  assert.equal(kv.map.size, 0);
});

test("KV errors stay generic", async () => {
  const secret = "secret-binding-path";
  const kv = {
    async get() {
      throw new Error(secret);
    },
    async put() {
      throw new Error(secret);
    },
  };
  const res = await handleInstallCount(post(JSON.stringify(VALID)), {
    INSTALL_COUNTS: kv,
  });
  assert.equal(res.status, 500);
  assert.equal((await res.text()).includes(secret), false);
  const missing = await handleInstallCount(post(JSON.stringify(VALID)), {});
  assert.equal(missing.status, 500);
});

test("source and config do not log request metadata", () => {
  const src = readFileSync(new URL("./src/index.js", import.meta.url), "utf8");
  const toml = readFileSync(new URL("./wrangler.toml", import.meta.url), "utf8");
  for (const token of [
    "console.",
    "request.headers",
    "request.cf",
    "request.url",
    "cf-connecting-ip",
    "x-forwarded",
  ]) {
    assert.equal(src.includes(token), false, token);
  }
  assert.equal(toml.includes("enabled = true"), false);
  assert.match(toml, /\[observability\]\s+enabled = false/);
  assert.match(toml, /\[observability\.logs\]\s+enabled = false/);
  assert.match(toml, /\[observability\.traces\]\s+enabled = false/);
});
