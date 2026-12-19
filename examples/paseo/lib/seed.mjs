const cdpPort = Number(process.env.SEED_CDP_PORT);
const endpoint = process.env.SEED_ENDPOINT;
const serverId = process.env.SEED_SERVER_ID;
const key = process.env.SEED_KEY;
const deadline = Date.now() + 180_000;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Mirrors the shape normalizeStoredHostProfile accepts (host-connection.ts).
// The connection id must be `direct:<endpoint>` — it is recomputed on load, so
// a mismatch silently orphans preferredConnectionId.
const expression = `(() => {
  const K = ${JSON.stringify(key)};
  try {
    const cur = JSON.parse(localStorage.getItem(K) ?? "[]");
    if (Array.isArray(cur) && cur.length > 0) return "kept";
  } catch {}
  const endpoint = ${JSON.stringify(endpoint)};
  const id = "direct:" + endpoint;
  const now = new Date().toISOString();
  localStorage.setItem(K, JSON.stringify([{
    serverId: ${JSON.stringify(serverId)},
    label: "localhost",
    connections: [{ id, type: "directTcp", endpoint }],
    preferredConnectionId: id,
    createdAt: now,
    updatedAt: now,
  }]));
  return "seeded";
})()`;

async function findPageTarget() {
  const res = await fetch(`http://127.0.0.1:${cdpPort}/json/list`);
  const targets = await res.json();
  // Skip devtools:// targets; we want the app window itself.
  return targets.find(
    (t) => t.type === "page" && typeof t.url === "string" && t.url.startsWith("http"),
  );
}

function evaluate(wsUrl) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(wsUrl);
    const timer = setTimeout(() => {
      ws.close();
      reject(new Error("CDP evaluate timed out"));
    }, 10_000);
    ws.onerror = () => { clearTimeout(timer); reject(new Error("CDP socket error")); };
    ws.onopen = () => {
      ws.send(JSON.stringify({
        id: 1,
        method: "Runtime.evaluate",
        params: { expression, returnByValue: true, awaitPromise: true },
      }));
    };
    ws.onmessage = (event) => {
      const msg = JSON.parse(event.data);
      if (msg.id === 1) {
        const outcome = msg.result?.result?.value;
        // Reload only when something was written: the app reads storage once at
        // boot, so a seed that lands after boot needs a re-read.
        if (outcome === "seeded") {
          ws.send(JSON.stringify({ id: 2, method: "Page.reload", params: {} }));
          return;
        }
        clearTimeout(timer);
        ws.close();
        resolve(outcome);
      } else if (msg.id === 2) {
        clearTimeout(timer);
        ws.close();
        resolve("seeded");
      }
    };
  });
}

while (Date.now() < deadline) {
  try {
    const target = await findPageTarget();
    if (target?.webSocketDebuggerUrl) {
      const outcome = await evaluate(target.webSocketDebuggerUrl);
      if (outcome === "seeded") {
        console.log(`[fork] host ${endpoint} auto-added`);
      } else if (outcome === "kept") {
        console.log("[fork] host registry already populated, left alone");
      }
      if (outcome) process.exit(0);
    }
  } catch {
    // Electron/Metro not up yet, or the window is still loading. Keep waiting.
  }
  await sleep(1000);
}
console.error("[fork] gave up waiting to auto-add the host — add it by hand");
process.exit(1);
