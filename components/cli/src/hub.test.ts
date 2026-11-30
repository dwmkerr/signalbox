import { afterEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, writeFileSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { Hub, isLoopbackHost, isLoopbackAddress, validateBindConfig } from "./hub";
import { lanIPv4 } from "./pair";
import * as ev from "./event";
import type { Event, Proc } from "./event";

// A fake Bun server: hub.handle calls timeout() and requestIP() on it. The
// default peer is loopback, so every existing test drives the v0 path (no
// token, loopback-Host check) exactly as before. serverFrom() varies the peer.
function serverFrom(address: string): Bun.Server<undefined> {
  return {
    timeout() {},
    requestIP: () => ({ address, family: "IPv4", port: 54321 }),
  } as unknown as Bun.Server<undefined>;
}
const fakeServer = serverFrom("127.0.0.1");

function newHub(deadProcesses?: (processes: Proc[]) => Proc[]): { hub: Hub; dir: string } {
  const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
  const hub = new Hub(
    dir, "test", "", "127.0.0.1", "", 0, false, 0, undefined, undefined, deadProcesses,
  );
  return { hub, dir };
}

function wireEvent(key: string, eventType: string, extra: Partial<Event> = {}): Event {
  return {
    v: 1, id: crypto.randomUUID(), ts: ev.nowTS(), host: "h", agent: "script",
    event: eventType, session_key: key, ...extra,
  };
}

async function post(hub: Hub, e: unknown, contentType = "application/json"): Promise<Response> {
  const req = new Request("http://127.0.0.1:8377/events", {
    method: "POST",
    headers: { "Content-Type": contentType, Host: "127.0.0.1:8377" },
    body: JSON.stringify(e),
  });
  return (await hub.handle(req, fakeServer))!;
}

function wireCommand(key: string, extra: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    v: 1, id: crypto.randomUUID(), ts: ev.nowTS(), command: "jump",
    session_key: key, target_host: "h", host: "phone", ...extra,
  };
}

async function postCommand(hub: Hub, c: unknown, contentType = "application/json"): Promise<Response> {
  const req = new Request("http://127.0.0.1:8377/command", {
    method: "POST",
    headers: { "Content-Type": contentType, Host: "127.0.0.1:8377" },
    body: JSON.stringify(c),
  });
  return (await hub.handle(req, fakeServer))!;
}

// Opens a live stream and returns its reader. Commands are only ever delivered
// to a connected subscriber, so a command test needs one open first.
async function openStream(hub: Hub, since: number) {
  const req = new Request(`http://127.0.0.1:8377/stream?since=${since}`, {
    headers: { Host: "localhost" },
  });
  const res = (await hub.handle(req, fakeServer))!;
  return { reader: res.body!.getReader(), dec: new TextDecoder() };
}

// Reads the replay up to and including its `: replayed` marker, so a test's
// next read sees only live frames.
async function readReplay(reader: ReadableStreamDefaultReader<Uint8Array>, dec: TextDecoder): Promise<string> {
  let text = "";
  while (!text.includes(": replayed\n\n")) {
    const { value, done } = await reader.read();
    if (done) throw new Error(`stream ended before the replay marker: ${text}`);
    text += dec.decode(value, { stream: true });
  }
  return text;
}

async function getState(hub: Hub): Promise<{ sessions: Event[] }> {
  const req = new Request("http://127.0.0.1:8377/state", { headers: { Host: "127.0.0.1:8377" } });
  const res = (await hub.handle(req, fakeServer))!;
  return res.json();
}

async function postProcessCheck(hub: Hub): Promise<Response> {
  const req = new Request("http://127.0.0.1:8377/process-check", {
    method: "POST",
    headers: { Host: "127.0.0.1:8377" },
  });
  return (await hub.handle(req, fakeServer))!;
}

// `query` is appended after the session param, so callers pass "&limit=2".
async function getExchanges(hub: Hub, key: string, query = "", server = fakeServer): Promise<Response> {
  const req = new Request(
    `http://127.0.0.1:8377/exchanges?session=${encodeURIComponent(key)}${query}`,
    { headers: { Host: "127.0.0.1:8377" } }
  );
  return (await hub.handle(req, server))!;
}

async function getSearchStatus(hub: Hub, server = fakeServer): Promise<Response> {
  return (await hub.handle(
    new Request("http://127.0.0.1:8377/search/status", { headers: { Host: "127.0.0.1:8377" } }),
    server,
  ))!;
}

async function getSearch(hub: Hub, query = "?q=needle", server = fakeServer): Promise<Response> {
  const req = new Request(`http://127.0.0.1:8377/search${query}`, {
    headers: { Host: "127.0.0.1:8377" },
  });
  return (await hub.handle(req, server))!;
}

function searchHub(dir: string, token = "", enabled = true): Hub {
  // The live check is injected so indexing can be exercised without a settings
  // file on disk; production reads it from the user's settings each sweep.
  return track(new Hub(
    dir, "test", token, "127.0.0.1", "", 0, false, 0, 1000, () => enabled,
  ));
}

let hubs: Hub[] = [];
afterEach(() => {
  for (const h of hubs) h.close();
  hubs = [];
});

function track(h: Hub): Hub {
  hubs.push(h);
  return h;
}

describe("ingest and state", () => {
  test("POST assigns monotonic seq; /state orders by engagement", async () => {
    const { hub } = newHub();
    track(hub);
    const r1 = await post(hub, wireEvent("a", ev.Busy));
    const r2 = await post(hub, wireEvent("b", ev.Busy));
    expect((await r1.json()).seq).toBe(1);
    expect((await r2.json()).seq).toBe(2);
    const doc = await getState(hub);
    expect(doc.sessions.map((s) => s.session_key)).toEqual(["b", "a"]);
    expect(doc.sessions[0].engaged_ts).toBeTruthy();
  });

  test("/state serves the older horizon", async () => {
    const { hub } = newHub();
    track(hub);
    const req = new Request("http://127.0.0.1:8377/state", { headers: { Host: "127.0.0.1:8377" } });
    const res = (await hub.handle(req, fakeServer))!;
    expect((await res.json()).older_horizon_seconds).toBe(86400);
  });

  test("ended removes from state", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Done));
    await post(hub, wireEvent("a", ev.Ended));
    expect((await getState(hub)).sessions.length).toBe(0);
  });

  test("seen acks and detail carries over HTTP", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Busy, { prompt: "the prompt" }));
    await post(hub, wireEvent("a", ev.Done));
    await post(hub, ev.newSeen("a"));
    const doc = await getState(hub);
    expect(doc.sessions[0].acked).toBe(true);
    expect(doc.sessions[0].prompt).toBe("the prompt");
  });

  test("hide serializes hidden", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Done));
    await post(hub, ev.newHide("a"));
    expect((await getState(hub)).sessions[0].hidden).toBe(true);
  });

  test("label round-trips over HTTP", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Done));
    await post(hub, ev.newLabel("a", "my name"));
    expect((await getState(hub)).sessions[0].label).toBe("my name");
  });

  test("POST strips client-supplied acked/hidden/pinned/engaged_ts", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Done, { acked: true, hidden: true, pinned: true, engaged_ts: "2030-01-01T00:00:00Z" }));
    const row = (await getState(hub)).sessions[0];
    expect(row.acked).toBeUndefined();
    expect(row.hidden).toBeUndefined();
    expect(row.pinned).toBeUndefined();
    expect(row.engaged_ts).not.toBe("2030-01-01T00:00:00Z");
  });

  test("pin serializes pinned and floats the row; unpin clears it", async () => {
    const { hub } = newHub();
    track(hub);
    // b engaged more recently than a, so b leads before any pin.
    await post(hub, wireEvent("a", ev.Busy, { ts: "2026-07-07T10:00:00Z" }));
    await post(hub, wireEvent("b", ev.Busy, { ts: "2026-07-07T10:05:00Z" }));
    expect((await getState(hub)).sessions.map((s) => s.session_key)).toEqual(["b", "a"]);
    await post(hub, ev.newPin("a"));
    let doc = await getState(hub);
    expect(doc.sessions.map((s) => s.session_key)).toEqual(["a", "b"]);
    expect(doc.sessions[0].pinned).toBe(true);
    expect(doc.sessions[1].pinned).toBeUndefined(); // false is omitted
    await post(hub, ev.newUnpin("a"));
    doc = await getState(hub);
    expect(doc.sessions.map((s) => s.session_key)).toEqual(["b", "a"]);
    expect(doc.sessions.find((s) => s.session_key === "a")?.pinned).toBeUndefined();
  });

  test("show unhides over HTTP", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Done));
    await post(hub, ev.newHide("a"));
    expect((await getState(hub)).sessions[0].hidden).toBe(true);
    await post(hub, ev.newShow("a"));
    expect((await getState(hub)).sessions[0].hidden).toBeUndefined();
  });

  test("hide drops a pin over HTTP", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Done));
    await post(hub, ev.newPin("a"));
    await post(hub, ev.newHide("a"));
    const row = (await getState(hub)).sessions[0];
    expect(row.pinned).toBeUndefined();
    expect(row.hidden).toBe(true);
  });
});

describe("exchanges", () => {
  test("returns the session's exchanges oldest first", async () => {
    const { hub } = newHub();
    track(hub);
    const key = "h:script:1";
    await post(hub, wireEvent(key, ev.Busy, { prompt: "fix the bug" }));
    await post(hub, wireEvent(key, ev.Done, { reply: "fixed" }));

    const body = await (await getExchanges(hub, key)).json();
    expect(body.session_key).toBe(key);
    expect(body.exchanges).toHaveLength(1);
    expect(body.exchanges[0].prompt).toBe("fix the bug");
    expect(body.exchanges[0].reply).toBe("fixed");
  });

  test("limit returns the newest N", async () => {
    const { hub } = newHub();
    track(hub);
    const key = "turns";
    for (let i = 1; i <= 5; i++) {
      await post(hub, wireEvent(key, ev.Busy, { prompt: `prompt ${i}` }));
      await post(hub, wireEvent(key, ev.Done, { reply: `reply ${i}` }));
    }

    const body = await (await getExchanges(hub, key, "&limit=2")).json();
    expect(body.exchanges.map((x: { prompt: string }) => x.prompt)).toEqual(["prompt 4", "prompt 5"]);
  });

  test("before pages backwards", async () => {
    const { hub } = newHub();
    track(hub);
    const key = "turns";
    for (let i = 1; i <= 5; i++) {
      await post(hub, wireEvent(key, ev.Busy, { prompt: `prompt ${i}` }));
      await post(hub, wireEvent(key, ev.Done, { reply: `reply ${i}` }));
    }

    const first = await (await getExchanges(hub, key, "&limit=2")).json();
    const second = await (await getExchanges(hub, key, `&limit=2&before=${first.next_before}`)).json();
    expect(second.exchanges.map((x: { prompt: string }) => x.prompt)).toEqual(["prompt 2", "prompt 3"]);
  });

  test("paging to the start returns an empty list", async () => {
    const { hub } = newHub();
    track(hub);
    const key = "turns";
    await post(hub, wireEvent(key, ev.Busy, { prompt: "prompt 1" }));
    await post(hub, wireEvent(key, ev.Done, { reply: "reply 1" }));

    const first = await (await getExchanges(hub, key)).json();
    const empty = await (await getExchanges(hub, key, `&before=${first.next_before}`)).json();
    expect(empty.exchanges).toEqual([]);
    expect(empty.next_before).toBeNull();
  });

  test("limit is clamped to the history limit", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const hub = track(new Hub(dir, "test", "", "127.0.0.1", "", 0, false, 0, 2));
    const key = "turns";
    for (let i = 1; i <= 5; i++) {
      await post(hub, wireEvent(key, ev.Busy, { prompt: `prompt ${i}` }));
      await post(hub, wireEvent(key, ev.Done, { reply: `reply ${i}` }));
    }

    const body = await (await getExchanges(hub, key, "&limit=100")).json();
    expect(body.exchanges).toHaveLength(2);
    expect(body.exchanges.map((x: { prompt: string }) => x.prompt)).toEqual(["prompt 4", "prompt 5"]);
  });

  test("an unknown session is 404", async () => {
    const { hub } = newHub();
    track(hub);
    expect((await getExchanges(hub, "missing")).status).toBe(404);
  });

  test("a bad limit is 400", async () => {
    const { hub } = newHub();
    track(hub);
    const res = await getExchanges(hub, "missing", "&limit=0");
    expect(res.status).toBe(400);
    expect((await res.json()).error).toBe("limit must be a positive integer");
  });

  test("garbage limit values are 400", async () => {
    const { hub } = newHub();
    track(hub);
    for (const limit of ["20abc", "3.5", "1e2"]) {
      expect((await getExchanges(hub, "missing", `&limit=${limit}`)).status).toBe(400);
    }
  });

  test("a bad before is 400", async () => {
    const { hub } = newHub();
    track(hub);
    const res = await getExchanges(hub, "missing", "&before=-1");
    expect(res.status).toBe(400);
    expect((await res.json()).error).toBe("before must be a non-negative integer seq");
  });

  test("garbage before values are 400", async () => {
    const { hub } = newHub();
    track(hub);
    for (const before of ["5xyz", "1.5"]) {
      expect((await getExchanges(hub, "missing", `&before=${before}`)).status).toBe(400);
    }
  });

  test("a missing session param is 400", async () => {
    const { hub } = newHub();
    track(hub);
    const req = new Request("http://127.0.0.1:8377/exchanges", {
      headers: { Host: "127.0.0.1:8377" },
    });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(400);
    expect((await res.json()).error).toBe("session is required");
  });

  test("a session key containing ':' round-trips through the query param", async () => {
    const { hub } = newHub();
    track(hub);
    const key = "host:tmux:13";
    await post(hub, wireEvent(key, ev.Busy, { prompt: "prompt" }));
    await post(hub, wireEvent(key, ev.Done, { reply: "reply" }));

    const body = await (await getExchanges(hub, key)).json();
    expect(body.session_key).toBe(key);
    expect(body.exchanges).toHaveLength(1);
  });

  test("no-store", async () => {
    const { hub } = newHub();
    track(hub);
    const key = "turns";
    await post(hub, wireEvent(key, ev.Busy));
    const res = await getExchanges(hub, key);
    expect(res.headers.get("Cache-Control")).toBe("no-store");
  });

  test("a non-loopback peer without a bearer is 401", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const hub = track(new Hub(dir, "test", "exchange-token"));
    const key = "turns";
    await post(hub, wireEvent(key, ev.Busy));
    const peer = serverFrom("192.168.1.5");

    const denied = await getExchanges(hub, key, "", peer);
    expect(denied.status).toBe(401);
    const req = new Request(
      `http://127.0.0.1:8377/exchanges?session=${encodeURIComponent(key)}`,
      { headers: { Host: "192.168.1.5:8377", Authorization: "Bearer exchange-token" } }
    );
    const allowed = (await hub.handle(req, peer))!;
    expect(allowed.status).toBe(200);
  });

  test("history survives a hub restart", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const first = track(new Hub(dir, "test"));
    const key = "turns";
    await post(first, wireEvent(key, ev.Busy, { prompt: "before restart" }));
    await post(first, wireEvent(key, ev.Done, { reply: "rebuilt" }));
    first.close();

    const second = track(new Hub(dir, "test"));
    const body = await (await getExchanges(second, key)).json();
    expect(body.exchanges).toHaveLength(1);
    expect(body.exchanges[0].prompt).toBe("before restart");
    expect(body.exchanges[0].reply).toBe("rebuilt");
  });

  test("/state is unchanged by history", async () => {
    const { hub } = newHub();
    track(hub);
    const key = "turns";
    await post(hub, wireEvent(key, ev.Busy, { prompt: "prompt" }));
    await post(hub, wireEvent(key, ev.Done, { reply: "reply" }));

    const row = (await getState(hub)).sessions[0];
    expect(Object.hasOwn(row, "exchanges")).toBe(false);
  });
});

describe("search", () => {
  test("an unauthenticated non-loopback request is 401", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-search-"));
    const hub = searchHub(dir, "search-token");
    const res = await getSearch(hub, "?q=needle", serverFrom("192.168.1.20"));
    expect(res.status).toBe(401);
  });

  test("enabled search returns grouped local results with no-store", async () => {
    const root = mkdtempSync(join(tmpdir(), "sbhub-search-"));
    const transcriptRoot = join(root, "codex");
    const sessionUuid = "22222222-2222-4222-8222-222222222222";
    const transcript = join(
      transcriptRoot,
      "2026",
      "08",
      "19",
      `rollout-2026-08-19T10-00-00-${sessionUuid}.jsonl`,
    );
    mkdirSync(dirname(transcript), { recursive: true });
    writeFileSync(transcript, [
      JSON.stringify({ type: "session_meta", payload: { session_id: sessionUuid, cwd: "/work/search" } }),
      JSON.stringify({
        type: "event_msg",
        timestamp: "2026-08-19T10:01:00.000Z",
        payload: { type: "user_message", message: "needle in a transcript" },
      }),
    ].join("\n") + "\n");

    const variables = [
      "SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR",
      "SIGNALBOX_CODEX_TRANSCRIPTS_DIR",
      "SIGNALBOX_CURSOR_TRANSCRIPTS_DIR",
    ] as const;
    const previous = variables.map((name) => process.env[name]);
    process.env.SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR = join(root, "claude");
    process.env.SIGNALBOX_CODEX_TRANSCRIPTS_DIR = transcriptRoot;
    process.env.SIGNALBOX_CURSOR_TRANSCRIPTS_DIR = join(root, "cursor");

    const hub = searchHub(join(root, "state"));
    try {
      await post(hub, wireEvent(`codex:${sessionUuid}`, ev.Done, { transcript }));
      hub.startSearch();
      const res = await getSearch(hub);
      expect(res.status).toBe(200);
      expect(res.headers.get("Cache-Control")).toBe("no-store");
      const body = await res.json();
      expect(body.enabled).toBe(true);
      expect(body.query).toBe("needle");
      expect(body.totalHits).toBe(1);
      expect(body.results).toEqual([{
        sessionUuid,
        agent: "codex",
        cwd: "/work/search",
        snippet: "<mark>needle</mark> in a transcript",
        ts: "2026-08-19T10:01:00.000Z",
        hitCount: 1,
        state: "live",
        sessionKey: `codex:${sessionUuid}`,
      }]);

      const status = (await hub.handle(
        new Request("http://127.0.0.1:8377/search/status", {
          headers: { Host: "127.0.0.1:8377" },
        }),
        fakeServer,
      ))!;
      expect(status.status).toBe(200);
      expect(status.headers.get("Cache-Control")).toBe("no-store");
      expect((await status.json()).status.turnsIndexed).toBe(1);
    } finally {
      hub.close();
      variables.forEach((name, index) => {
        const value = previous[index];
        if (value === undefined) delete process.env[name];
        else process.env[name] = value;
      });
    }
  });

  // Turning the setting off has to stop transcripts being read straight away.
  // Read once at startup, a hub kept indexing until it was restarted while
  // every surface reported the feature as off.
  test("turning search off stops the sweep without a restart", async () => {
    const root = mkdtempSync(join(tmpdir(), "sbsweepoff-"));
    const uuid = "33333333-3333-4333-8333-333333333333";
    const transcript = join(root, "codex", "2026", "08", "19", `rollout-x-${uuid}.jsonl`);
    mkdirSync(dirname(transcript), { recursive: true });
    writeFileSync(transcript, [
      JSON.stringify({ type: "session_meta", payload: { session_id: uuid, cwd: "/work/off" } }),
      JSON.stringify({
        type: "event_msg",
        timestamp: "2026-08-19T10:01:00.000Z",
        payload: { type: "user_message", message: "needle in a transcript" },
      }),
    ].join("\n") + "\n");

    const previousCodex = process.env.SIGNALBOX_CODEX_TRANSCRIPTS_DIR;
    const previousClaude = process.env.SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR;
    const previousCursor = process.env.SIGNALBOX_CURSOR_TRANSCRIPTS_DIR;
    process.env.SIGNALBOX_CODEX_TRANSCRIPTS_DIR = join(root, "codex");
    process.env.SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR = join(root, "claude");
    process.env.SIGNALBOX_CURSOR_TRANSCRIPTS_DIR = join(root, "cursor");

    let enabled = false;
    const hub = track(new Hub(
      join(root, "state"), "test", "", "127.0.0.1", "", 0, false, 0, 1000, () => enabled,
    ));
    try {
      // Off: no index is opened and the route says so.
      hub.startSearch();
      expect((await (await getSearchStatus(hub)).json()).enabled).toBe(false);

      // On: the next sweep opens the index and starts filling it, with no
      // restart. This is what a user ticking the box actually does.
      enabled = true;
      hub.startSearch();
      const onBody = await (await getSearchStatus(hub)).json();
      expect(onBody.enabled).toBe(true);
      expect(onBody.status.turnsIndexed).toBeGreaterThan(0);

      // Off again: it stops serving without needing a restart either.
      enabled = false;
      expect((await (await getSearchStatus(hub)).json()).enabled).toBe(false);
    } finally {
      process.env.SIGNALBOX_CODEX_TRANSCRIPTS_DIR = previousCodex;
      process.env.SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR = previousClaude;
      process.env.SIGNALBOX_CURSOR_TRANSCRIPTS_DIR = previousCursor;
    }
  });

  test("rebuild empties the index and lets the sweep refill it", async () => {
    const root = mkdtempSync(join(tmpdir(), "sbrebuild-"));
    const uuid = "44444444-4444-4444-8444-444444444444";
    const transcript = join(root, "codex", "2026", "08", "19", `rollout-x-${uuid}.jsonl`);
    mkdirSync(dirname(transcript), { recursive: true });
    writeFileSync(transcript, [
      JSON.stringify({ type: "session_meta", payload: { session_id: uuid, cwd: "/work/rb" } }),
      JSON.stringify({
        type: "event_msg",
        timestamp: "2026-08-19T10:01:00.000Z",
        payload: { type: "user_message", message: "needle in a transcript" },
      }),
    ].join("\n") + "\n");

    const previous = process.env.SIGNALBOX_CODEX_TRANSCRIPTS_DIR;
    const previousClaude = process.env.SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR;
    const previousCursor = process.env.SIGNALBOX_CURSOR_TRANSCRIPTS_DIR;
    process.env.SIGNALBOX_CODEX_TRANSCRIPTS_DIR = join(root, "codex");
    process.env.SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR = join(root, "claude");
    process.env.SIGNALBOX_CURSOR_TRANSCRIPTS_DIR = join(root, "cursor");

    const hub = searchHub(join(root, "state"));
    try {
      hub.startSearch();
      expect((await (await getSearchStatus(hub)).json()).status.turnsIndexed).toBeGreaterThan(0);

      const res = (await hub.handle(
        new Request("http://127.0.0.1:8377/search/rebuild", {
          method: "POST", headers: { Host: "127.0.0.1:8377" },
        }),
        fakeServer,
      ))!;
      expect(res.status).toBe(200);
      // Emptied at once, and the caller is told so rather than being made to
      // wait for the refill.
      expect((await res.json()).status.turnsIndexed).toBe(0);

      // The ordinary sweep puts it back; rebuilding is not a separate pipeline.
      hub.startSearch();
      expect((await (await getSearchStatus(hub)).json()).status.turnsIndexed).toBeGreaterThan(0);
    } finally {
      process.env.SIGNALBOX_CODEX_TRANSCRIPTS_DIR = previous;
      process.env.SIGNALBOX_CLAUDE_TRANSCRIPTS_DIR = previousClaude;
      process.env.SIGNALBOX_CURSOR_TRANSCRIPTS_DIR = previousCursor;
    }
  });

  test("disabled search returns a marker rather than an empty result list", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-search-off-"));
    const hub = searchHub(dir, "", false);
    const res = await getSearch(hub);
    expect(res.status).toBe(409);
    expect(res.headers.get("Cache-Control")).toBe("no-store");
    const body = await res.json();
    expect(body).toEqual({ error: "search_disabled", enabled: false });
    expect(Object.hasOwn(body, "results")).toBe(false);
  });

  test("a missing query is 400", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-search-"));
    const hub = searchHub(dir);
    const res = await getSearch(hub, "");
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: "q is required" });
  });

  test("the disabled sweep creates no index now or on the timer cadence", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-search-off-"));
    const hub = searchHub(dir, "", false);
    hub.startSearch();
    await Bun.sleep(300);
    expect(existsSync(join(dir, "search.db"))).toBe(false);
  });
});

describe("validation and hardening", () => {
  test("rejects invalid events with 400", async () => {
    const { hub } = newHub();
    track(hub);
    const res = await post(hub, { v: 1, event: "done" });
    expect(res.status).toBe(400);
  });

  test("rejects wrong content type with 415", async () => {
    const { hub } = newHub();
    track(hub);
    const res = await post(hub, wireEvent("a", ev.Done), "text/plain");
    expect(res.status).toBe(415);
  });

  test("rejects non-loopback Host with 403", async () => {
    const { hub } = newHub();
    track(hub);
    const req = new Request("http://127.0.0.1:8377/state", { headers: { Host: "evil.example.com" } });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(403);
  });

  test("isLoopbackHost", () => {
    expect(isLoopbackHost("127.0.0.1:8377")).toBe(true);
    expect(isLoopbackHost("localhost:8377")).toBe(true);
    expect(isLoopbackHost("LOCALHOST")).toBe(true);
    expect(isLoopbackHost("[::1]:8377")).toBe(true);
    expect(isLoopbackHost("evil.example.com")).toBe(false);
    expect(isLoopbackHost("192.168.1.5:8377")).toBe(false);
  });

  test("stream rejects bad since with 400", async () => {
    const { hub } = newHub();
    track(hub);
    const req = new Request("http://127.0.0.1:8377/stream?since=abc", { headers: { Host: "localhost" } });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(400);
  });

  test("healthz reports local mode, address, port, version, and build", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const hub = track(new Hub(dir, "test", "", "127.0.0.1", "", 0, false, 8701));
    const req = new Request("http://127.0.0.1:8377/healthz", { headers: { Host: "localhost" } });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);
    expect(body.version).toBe("test");
    expect(body.build).toBe("");
    expect(typeof body.build).toBe("string");
    expect(body.mode).toBe("local");
    expect(body.bind).toBe("127.0.0.1");
    expect(body.port).toBe(8701);
  });
});

// A non-loopback peer and a helper to build requests from it. Auth is decided
// by the peer address (serverFrom below), never the Host header - so these
// requests deliberately carry a non-loopback Host to prove the loopback-Host
// rebinding check is skipped once the bearer has proved the caller.
const TOKEN = "s3cret-token-123";
const lan = serverFrom("192.168.1.50");

function lanReq(path: string, init: { bearer?: string; method?: string; body?: unknown } = {}): Request {
  const headers: Record<string, string> = { Host: "192.168.1.50:8390" };
  if (init.bearer !== undefined) headers.Authorization = `Bearer ${init.bearer}`;
  let body: string | undefined;
  if (init.body !== undefined) {
    headers["Content-Type"] = "application/json";
    body = JSON.stringify(init.body);
  }
  return new Request(`http://192.168.1.50:8390${path}`, { method: init.method ?? "GET", headers, body });
}

function tokenHub(token = TOKEN): Hub {
  const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
  return track(new Hub(dir, "test", token));
}

describe("bind and bearer auth", () => {
  test("loopback peer, no token configured: serves exactly as today", async () => {
    // The most important regression guard: the default deployment path is
    // unchanged - loopback peer, no token, loopback Host.
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Busy));
    const res = (await hub.handle(
      new Request("http://127.0.0.1:8377/state", { headers: { Host: "127.0.0.1:8377" } }),
      fakeServer
    ))!;
    expect(res.status).toBe(200);
    expect((await res.json()).sessions.length).toBe(1);
  });

  test("non-loopback peer with the correct bearer reaches every route", async () => {
    const hub = tokenHub();
    const state = (await hub.handle(lanReq("/state", { bearer: TOKEN }), lan))!;
    expect(state.status).toBe(200);
    // /state doubles as the clients' liveness probe - it must never be cached.
    expect(state.headers.get("Cache-Control")).toBe("no-store");

    const events = (await hub.handle(
      lanReq("/events", { bearer: TOKEN, method: "POST", body: wireEvent("a", ev.Busy) }),
      lan
    ))!;
    expect(events.status).toBe(200);
    expect((await events.json()).seq).toBe(1);

    const command = (await hub.handle(
      lanReq("/command", { bearer: TOKEN, method: "POST", body: wireCommand("a") }),
      lan
    ))!;
    expect(command.status).toBe(200);

    const stream = (await hub.handle(lanReq("/stream?since=0", { bearer: TOKEN }), lan))!;
    expect(stream.status).toBe(200);
    expect(stream.headers.get("content-type")).toContain("text/event-stream");
    await stream.body!.getReader().cancel();
  });

  test("non-loopback peer with no bearer is 401 with WWW-Authenticate", async () => {
    const hub = tokenHub();
    const res = (await hub.handle(lanReq("/state"), lan))!;
    expect(res.status).toBe(401);
    expect(res.headers.get("www-authenticate")).toBe("Bearer");
  });

  test("non-loopback peer with the wrong bearer is 401", async () => {
    const hub = tokenHub();
    const res = (await hub.handle(lanReq("/state", { bearer: "not-the-token" }), lan))!;
    expect(res.status).toBe(401);
  });

  test("constant-time compare: wrong-length and equal-length wrong tokens both 401", async () => {
    const hub = tokenHub("abcdefgh");
    const wrongLength = (await hub.handle(lanReq("/state", { bearer: "xyz" }), lan))!;
    expect(wrongLength.status).toBe(401);
    const equalLength = (await hub.handle(lanReq("/state", { bearer: "12345678" }), lan))!;
    expect(equalLength.status).toBe(401);
  });

  test("non-loopback peer reaches /healthz with no token", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const hub = track(new Hub(dir, "test", TOKEN, "0.0.0.0", "", 0, false, 8704));
    const res = (await hub.handle(lanReq("/healthz"), lan))!;
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.ok).toBe(true);
    expect(body.mode).toBe("lan");
    expect(body.bind).toBe("0.0.0.0");
    expect(body.port).toBe(8704);
  });

  test("loopback peer with a non-loopback Host is still 403 (rebinding defence)", async () => {
    // A bearer must not buy a loopback peer past the rebinding check: loopback
    // peers are gated by Host, never by the token.
    const hub = tokenHub();
    const res = (await hub.handle(
      new Request("http://127.0.0.1:8377/state", {
        headers: { Host: "evil.example.com", Authorization: `Bearer ${TOKEN}` },
      }),
      fakeServer
    ))!;
    expect(res.status).toBe(403);
  });
});

describe("bind config", () => {
  test("loopback binds never require a token", () => {
    expect(validateBindConfig("127.0.0.1", "")).toBeNull();
    expect(validateBindConfig("localhost", "")).toBeNull();
    expect(validateBindConfig("::1", "")).toBeNull();
    expect(validateBindConfig("127.0.0.5", "")).toBeNull();
  });

  test("non-loopback bind with no token is refused, naming SIGNALBOX_TOKEN", () => {
    expect(validateBindConfig("0.0.0.0", "")).toContain("SIGNALBOX_TOKEN");
    expect(validateBindConfig("192.168.1.5", "")).toContain("SIGNALBOX_TOKEN");
  });

  test("non-loopback bind with a token is allowed", () => {
    expect(validateBindConfig("0.0.0.0", "tok")).toBeNull();
    expect(validateBindConfig("192.168.1.5", "tok")).toBeNull();
  });

  test("isLoopbackAddress covers the loopback forms", () => {
    expect(isLoopbackAddress("127.0.0.1")).toBe(true);
    expect(isLoopbackAddress("::1")).toBe(true);
    expect(isLoopbackAddress("::ffff:127.0.0.1")).toBe(true);
    expect(isLoopbackAddress("127.5.5.5")).toBe(true);
    expect(isLoopbackAddress("localhost")).toBe(true);
    expect(isLoopbackAddress("192.168.1.5")).toBe(false);
    expect(isLoopbackAddress("0.0.0.0")).toBe(false);
    expect(isLoopbackAddress(undefined)).toBe(false);
  });
});

describe("persistence", () => {
  test("rebuild from events.jsonl continues seq", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const first = track(new Hub(dir, "test"));
    await post(first, wireEvent("a", ev.Busy, { prompt: "kept" }));
    await post(first, wireEvent("a", ev.Done));
    first.close();

    const second = track(new Hub(dir, "test"));
    const doc = await getState(second);
    expect(doc.sessions.length).toBe(1);
    expect(doc.sessions[0].event).toBe(ev.Done);
    expect(doc.sessions[0].prompt).toBe("kept");
    const res = await post(second, wireEvent("b", ev.Busy));
    expect((await res.json()).seq).toBe(3);
  });

  test("a pin survives rebuild from events.jsonl", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const first = track(new Hub(dir, "test"));
    await post(first, wireEvent("a", ev.Busy));
    await post(first, wireEvent("b", ev.Busy));
    await post(first, ev.newPin("a"));
    // An agent event after the pin must not drop it - the reducer that replays
    // the log on boot is the same one that carried the pin here.
    await post(first, wireEvent("a", ev.Done));
    first.close();

    const second = track(new Hub(dir, "test"));
    const doc = await getState(second);
    expect(doc.sessions.find((s) => s.session_key === "a")?.pinned).toBe(true);
    expect(doc.sessions[0].session_key).toBe("a"); // still pinned-first
  });

  test("rebuild skips corrupt lines", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const line = JSON.stringify({ ...wireEvent("a", ev.Done), seq: 1 });
    writeFileSync(join(dir, "events.jsonl"), `${line}\n{corrupt\n`);
    const hub = track(new Hub(dir, "test"));
    expect((await getState(hub)).sessions.length).toBe(1);
  });
});

describe("stream", () => {
  test("replays since then delivers live", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("a", ev.Busy));
    await post(hub, wireEvent("b", ev.Busy));

    const req = new Request("http://127.0.0.1:8377/stream?since=1", { headers: { Host: "localhost" } });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toContain("text/event-stream");
    const reader = res.body!.getReader();
    const dec = new TextDecoder();

    // Replay: only seq 2 (b), then the marker a forwarder waits for.
    let text = await readReplay(reader, dec);
    expect(text).toContain('"session_key":"b"');
    expect(text).not.toContain('"session_key":"a"');
    expect(text.endsWith(": replayed\n\n")).toBe(true);

    // Live: a new event arrives on the open stream.
    await post(hub, wireEvent("c", ev.Done));
    text = dec.decode((await reader.read()).value);
    expect(text).toContain('"session_key":"c"');
    await reader.cancel();
  });
});

// A command is a request to a machine, not a fact about a session. Every test
// here guards one half of that: it must reach a listener now, and it must
// leave no trace that could re-deliver it later. A replayed jump moves a
// window hours after the tap, which is why the log must never see one.
describe("commands", () => {
  test("jump reaches a live subscriber on its own frame", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("claude:x", ev.Busy));

    const { reader, dec } = await openStream(hub, 99);
    await readReplay(reader, dec);
    const res = await postCommand(hub, wireCommand("claude:x"));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true, delivered: 1 });

    const text = dec.decode((await reader.read()).value);
    expect(text).toContain("event: command");
    expect(text).toContain('"command":"jump"');
    expect(text).toContain('"session_key":"claude:x"');
    await reader.cancel();
  });

  test("a since far ahead of every seq still delivers a command", async () => {
    // The regression this guards: commands have no seq, so routing them
    // through the event subscriber's replay gate would read them as seq 0 and
    // silently drop every one against any since > 0.
    const { hub } = newHub();
    track(hub);
    const { reader, dec } = await openStream(hub, 1000);
    await readReplay(reader, dec);
    await postCommand(hub, wireCommand("claude:x"));
    expect(dec.decode((await reader.read()).value)).toContain('"command":"jump"');
    await reader.cancel();
  });

  test("a command carries no event field, so an old client cannot decode it", async () => {
    // Load-bearing, and the reason the field is `command` and not `event`:
    // the Swift app decodes `event` as a required field inside a try?, so a
    // command is inert to a client that predates commands. Named `event` it
    // would instead reach the app's default branch and replace a row.
    const { hub } = newHub();
    track(hub);
    const { reader, dec } = await openStream(hub, 0);
    await readReplay(reader, dec);
    await postCommand(hub, wireCommand("claude:x"));
    const frame = dec.decode((await reader.read()).value);
    const payload = JSON.parse(frame.split("data: ")[1]);
    expect(payload.event).toBeUndefined();
    expect(payload.seq).toBeUndefined();
    await reader.cancel();
  });

  test("jump is never persisted, so it can never be replayed", async () => {
    const { hub, dir } = newHub();
    track(hub);
    await post(hub, wireEvent("claude:x", ev.Busy));
    await postCommand(hub, wireCommand("claude:x"));

    expect(readFileSync(join(dir, "events.jsonl"), "utf8")).not.toContain("jump");

    // A client reconnecting from scratch replays the whole log: no jump in it.
    const { reader, dec } = await openStream(hub, 0);
    const text = await readReplay(reader, dec);
    expect(text).toContain('"event":"busy"');
    expect(text).not.toContain("jump");
    await reader.cancel();
  });

  test("jump consumes no seq, so the log stays contiguous", async () => {
    // A seq consumed but not persisted would be reused after a reboot (the hub
    // restarts seq from the highest persisted value), and the app's monotonic
    // guard would then silently drop that real event.
    const { hub } = newHub();
    track(hub);
    expect(await (await post(hub, wireEvent("claude:x", ev.Busy))).json()).toEqual({ seq: 1 });
    await postCommand(hub, wireCommand("claude:x"));
    expect(await (await post(hub, wireEvent("claude:x", ev.Done))).json()).toEqual({ seq: 2 });
  });

  test("jump does not touch session state", async () => {
    const { hub } = newHub();
    track(hub);
    await post(hub, wireEvent("claude:x", ev.Busy));
    await postCommand(hub, wireCommand("claude:x"));
    const doc = await getState(hub);
    expect(doc.sessions).toHaveLength(1);
    expect(doc.sessions[0].event).toBe(ev.Busy);
  });

  test("a jump for a session the hub never saw is still delivered", async () => {
    // The hub does not adjudicate targets: whoever owns the session decides.
    // A phone may hold a row the hub has since expired.
    const { hub } = newHub();
    track(hub);
    await openStream(hub, 0);
    const res = await postCommand(hub, wireCommand("claude:ghost"));
    expect(await res.json()).toEqual({ ok: true, delivered: 1 });
  });

  test("delivered is 0 when no machine is listening", async () => {
    // How the phone says "nothing is listening" at once instead of waiting out
    // a timeout.
    const { hub } = newHub();
    track(hub);
    expect(await (await postCommand(hub, wireCommand("claude:x"))).json()).toEqual({
      ok: true,
      delivered: 0,
    });
  });

  test("jump is still not an event type", async () => {
    // The event allowlist must not gain a door the command path exists to avoid.
    const { hub } = newHub();
    track(hub);
    const res = await post(hub, wireEvent("claude:x", "jump"));
    expect(res.status).toBe(400);
    expect((await res.json()).error).toContain("unknown event type");
  });

  test("commands are validated", async () => {
    const { hub } = newHub();
    track(hub);
    const bad = async (c: unknown, want: string) => {
      const res = await postCommand(hub, c);
      expect(res.status).toBe(400);
      expect((await res.json()).error).toContain(want);
    };
    await bad({ ...wireCommand("claude:x"), command: "rm -rf" }, "unknown command");
    await bad({ ...wireCommand("claude:x"), target_host: "" }, "target_host is required");
    await bad({ ...wireCommand("claude:x"), session_key: "" }, "session_key is required");
    await bad({ ...wireCommand("claude:x"), v: 2 }, "v must be 1");
  });

  test("a stream that closed stops receiving commands", async () => {
    const { hub } = newHub();
    track(hub);
    const { reader } = await openStream(hub, 0);
    await reader.cancel();
    expect(await (await postCommand(hub, wireCommand("claude:x"))).json()).toEqual({
      ok: true,
      delivered: 0,
    });
  });
});

// Pairing. A hub that can mint needs a token AND a non-loopback bind (a
// loopback bind means no phone could reach it), so pairHub sets both. Requests
// to /pair/new and /pair/status accept a loopback peer OR a valid bearer.
// Remote mode drops the loopback half, so even local proxy peers need bearer.
function pairHub(token: string, bind: string): Hub {
  const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
  return track(new Hub(dir, "test", token, bind));
}

// A hub in remote mode (hub --remote): behind a platform proxy, so the peer
// address is never trusted and every request below the auth gate needs bearer.
function remoteHub(token = TOKEN, bind = "0.0.0.0", port = 0): Hub {
  const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
  return track(new Hub(dir, "test", token, bind, "", 0, true, port));
}

function pairNewReq(body: unknown = {}, contentType = "application/json"): Request {
  return new Request("http://127.0.0.1:8377/pair/new", {
    method: "POST",
    headers: { "Content-Type": contentType, Host: "127.0.0.1:8377" },
    body: JSON.stringify(body),
  });
}

function pairReq(body: unknown, contentType = "application/json"): Request {
  return new Request("http://127.0.0.1:8377/pair", {
    method: "POST",
    headers: { "Content-Type": contentType, Host: "127.0.0.1:8377" },
    body: JSON.stringify(body),
  });
}

function pairStatusReq(): Request {
  return new Request("http://127.0.0.1:8377/pair/status", { headers: { Host: "127.0.0.1:8377" } });
}

describe("pairing", () => {
  test("mint from the hub machine returns a base64url code, expiry, and the bind", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const res = (await hub.handle(pairNewReq(), fakeServer))!;
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.code).toMatch(/^[A-Za-z0-9_-]+$/);
    expect(body.code.length).toBe(22); // 16 bytes, base64url, unpadded
    expect(body.expires_in).toBe(180);
    expect(body.bind).toBe("0.0.0.0");
  });

  test("mint from a LAN peer with a valid bearer succeeds", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const res = (await hub.handle(lanReq("/pair/new", { bearer: TOKEN, method: "POST", body: {} }), lan))!;
    expect(res.status).toBe(200);
    expect((await res.json()).code).toMatch(/^[A-Za-z0-9_-]{22}$/);
  });

  test("mint from a LAN peer with no bearer is 401", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const res = (await hub.handle(lanReq("/pair/new", { method: "POST", body: {} }), lan))!;
    expect(res.status).toBe(401);
    expect(res.headers.get("www-authenticate")).toBe("Bearer");
  });

  test("mint with no token configured is 409", async () => {
    const hub = pairHub("", "0.0.0.0");
    const res = (await hub.handle(pairNewReq(), fakeServer))!;
    expect(res.status).toBe(409);
    expect((await res.json()).error).toContain("SIGNALBOX_TOKEN");
  });

  test("mint while bound to loopback is 409", async () => {
    const hub = pairHub(TOKEN, "127.0.0.1");
    const res = (await hub.handle(pairNewReq(), fakeServer))!;
    expect(res.status).toBe(409);
    expect((await res.json()).error).toContain("127.0.0.1");
  });

  test("mint requires application/json", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const res = (await hub.handle(pairNewReq({}, "text/plain"), fakeServer))!;
    expect(res.status).toBe(415);
  });

  test("a valid code is redeemed once for the token", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const mint = await (await hub.handle(pairNewReq(), fakeServer))!.json();
    const first = (await hub.handle(pairReq({ code: mint.code }), fakeServer))!;
    expect(first.status).toBe(200);
    expect((await first.json()).token).toBe(TOKEN);
    // Second redemption of the same code is refused - single use.
    const second = (await hub.handle(pairReq({ code: mint.code }), fakeServer))!;
    expect(second.status).toBe(401);
    expect((await second.json()).error).toBe("invalid or expired pairing code");
  });

  test("a wrong code is 401", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    await hub.handle(pairNewReq(), fakeServer);
    const res = (await hub.handle(pairReq({ code: "not-the-code" }), fakeServer))!;
    expect(res.status).toBe(401);
  });

  test("an expired code is 401", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const mint = await (await hub.handle(pairNewReq(), fakeServer))!.json();
    // Force the slot into the past rather than wait out 180s. Behavioural: a
    // lapsed code must be refused exactly like a wrong one.
    (hub as unknown as { pairing: { expiresAt: number } }).pairing.expiresAt = Date.now() - 1;
    const res = (await hub.handle(pairReq({ code: mint.code }), fakeServer))!;
    expect(res.status).toBe(401);
  });

  test("a non-string code is 401, never 500", async () => {
    // A number into createHash().update would throw; the handler must fold that
    // into the uniform 401 rather than surface a 500 oracle.
    const hub = pairHub(TOKEN, "0.0.0.0");
    await hub.handle(pairNewReq(), fakeServer);
    const res = (await hub.handle(pairReq({ code: 123 }), fakeServer))!;
    expect(res.status).toBe(401);
  });

  test("redeem requires application/json", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const res = (await hub.handle(pairReq({ code: "x" }, "text/plain"), fakeServer))!;
    expect(res.status).toBe(415);
  });

  test("status walks none -> pending -> redeemed", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    expect((await (await hub.handle(pairStatusReq(), fakeServer))!.json()).status).toBe("none");
    const mint = await (await hub.handle(pairNewReq(), fakeServer))!.json();
    expect((await (await hub.handle(pairStatusReq(), fakeServer))!.json()).status).toBe("pending");
    await hub.handle(pairReq({ code: mint.code }), fakeServer);
    expect((await (await hub.handle(pairStatusReq(), fakeServer))!.json()).status).toBe("redeemed");
  });

  test("status from a LAN peer with a valid bearer is readable", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const res = (await hub.handle(lanReq("/pair/status", { bearer: TOKEN }), lan))!;
    expect(res.status).toBe(200);
    expect((await res.json()).status).toBe("none");
  });

  test("status from a LAN peer with no bearer is 401", async () => {
    const hub = pairHub(TOKEN, "0.0.0.0");
    const res = (await hub.handle(lanReq("/pair/status"), lan))!;
    expect(res.status).toBe(401);
    expect(res.headers.get("www-authenticate")).toBe("Bearer");
  });
});

describe("remote mode", () => {
  test("/stream and /command need the bearer", async () => {
    const hub = remoteHub();
    const stream = (await hub.handle(
      new Request("http://127.0.0.1:8377/stream?since=0", { headers: { Host: "127.0.0.1:8377" } }),
      fakeServer
    ))!;
    expect(stream.status).toBe(401);

    const command = (await hub.handle(
      new Request("http://127.0.0.1:8377/command", {
        method: "POST",
        headers: { "Content-Type": "application/json", Host: "127.0.0.1:8377" },
        body: JSON.stringify(wireCommand("a")),
      }),
      fakeServer
    ))!;
    expect(command.status).toBe(401);
  });

  test("a loopback peer with a non-loopback Host still takes the bearer path", async () => {
    const hub = remoteHub();
    const req = new Request("http://hub.example/state", { headers: { Host: "hub.example" } });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(401);
    expect(res.headers.get("www-authenticate")).toBe("Bearer");
  });

  test("a loopback peer with no bearer is 401", async () => {
    const hub = remoteHub();
    const stateReq = new Request("http://127.0.0.1:8377/state", {
      headers: { Host: "127.0.0.1:8377" },
    });
    const state = (await hub.handle(stateReq, fakeServer))!;
    expect(state.status).toBe(401);
    expect(state.headers.get("www-authenticate")).toBe("Bearer");

    const eventsReq = new Request("http://127.0.0.1:8377/events", {
      method: "POST",
      headers: { "Content-Type": "application/json", Host: "127.0.0.1:8377" },
      body: JSON.stringify(wireEvent("a", ev.Busy)),
    });
    const events = (await hub.handle(eventsReq, fakeServer))!;
    expect(events.status).toBe(401);
    expect(events.headers.get("www-authenticate")).toBe("Bearer");
  });

  test("a loopback peer with the bearer is served", async () => {
    const hub = remoteHub();
    const req = new Request("http://127.0.0.1:8377/state", {
      headers: { Host: "127.0.0.1:8377", Authorization: `Bearer ${TOKEN}` },
    });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(200);
  });

  test("a LAN peer with the bearer is served, without one is 401", async () => {
    const hub = remoteHub();
    const served = (await hub.handle(lanReq("/state", { bearer: TOKEN }), lan))!;
    expect(served.status).toBe(200);
    const denied = (await hub.handle(lanReq("/state"), lan))!;
    expect(denied.status).toBe(401);
  });

  test("/healthz stays open and reports remote mode regardless of bind", async () => {
    const hub = remoteHub(TOKEN, "127.0.0.1", 8702);
    const req = new Request("http://127.0.0.1:8377/healthz", {
      headers: { Host: "127.0.0.1:8377" },
    });
    const res = (await hub.handle(req, fakeServer))!;
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.mode).toBe("remote");
    expect(body.bind).toBe("127.0.0.1");
    expect(body.port).toBe(8702);
  });

  test("minting needs the bearer even from a loopback peer", async () => {
    const hub = remoteHub();
    const denied = (await hub.handle(pairNewReq(), fakeServer))!;
    expect(denied.status).toBe(401);

    const authorizedReq = pairNewReq();
    authorizedReq.headers.set("Authorization", `Bearer ${TOKEN}`);
    const served = (await hub.handle(authorizedReq, fakeServer))!;
    expect(served.status).toBe(200);
  });

  test("the full remote pairing flow works off loopback", async () => {
    const hub = remoteHub();
    const mint = (await hub.handle(
      lanReq("/pair/new", { bearer: TOKEN, method: "POST", body: {} }),
      lan
    ))!;
    expect(mint.status).toBe(200);
    const { code } = await mint.json();

    const pending = (await hub.handle(lanReq("/pair/status", { bearer: TOKEN }), lan))!;
    expect(pending.status).toBe(200);
    expect((await pending.json()).status).toBe("pending");

    const redeem = (await hub.handle(lanReq("/pair", { method: "POST", body: { code } }), lan))!;
    expect(redeem.status).toBe(200);
    expect((await redeem.json()).token).toBe(TOKEN);

    const redeemed = (await hub.handle(lanReq("/pair/status", { bearer: TOKEN }), lan))!;
    expect(redeemed.status).toBe(200);
    expect((await redeemed.json()).status).toBe("redeemed");
  });
});

describe("lanIPv4", () => {
  test("returns a dotted IPv4 or null, and never throws", () => {
    const ip = lanIPv4();
    expect(ip === null || /^(\d{1,3}\.){3}\d{1,3}$/.test(ip)).toBe(true);
  });
});

describe("sweeps", () => {
  test("expiry ends stale sessions through the normal ingest path", async () => {
    const { hub, dir } = newHub();
    track(hub);
    const old = wireEvent("stale", ev.Done);
    old.ts = "2020-01-01T00:00:00Z";
    await post(hub, old);
    await post(hub, wireEvent("fresh", ev.Done));
    hub.startExpiry(60 * 60 * 1000, 24 * 60 * 60 * 1000); // sweeps once immediately
    const doc = await getState(hub);
    expect(doc.sessions.map((s) => s.session_key)).toEqual(["fresh"]);
    // The synthetic ended persisted like a real event.
    expect(readFileSync(join(dir, "events.jsonl"), "utf8")).toContain('"expired"');
  });

  test("liveness marks dead processes done with exchange history intact", async () => {
    const { hub } = newHub();
    track(hub);
    for (let i = 1; i <= 2; i++) {
      await post(hub, wireEvent("dead", ev.Busy, { prompt: `prompt ${i}` }));
      await post(hub, wireEvent("dead", ev.Done, { reply: `reply ${i}` }));
    }
    const dead = wireEvent("dead", ev.Busy, {
      host: ev.shortHostname(), machine: "local-machine", agent: "claude",
      proc: { pid: 999999 }, prompt: "unfinished prompt", cwd: "/work/project",
      title: "project", transcript: "/work/transcript.jsonl",
    });
    await post(hub, dead);
    await post(hub, wireEvent("remote", ev.Busy, {
      host: "some-other-host", proc: { pid: 999999 },
    }));
    const before = await getState(hub);
    const history = await (await getExchanges(hub, "dead")).json();
    expect(history.exchanges).toHaveLength(2);

    hub.startLiveness(60 * 60 * 1000);
    const doc = await getState(hub);
    expect(doc.sessions.map((s) => s.session_key).sort()).toEqual(["dead", "remote"]);
    expect(doc.sessions.find((s) => s.session_key === "dead")).toMatchObject({
      event: ev.Done, reason: "exited", proc: dead.proc, host: dead.host,
      machine: dead.machine, agent: dead.agent, cwd: dead.cwd, title: dead.title,
      transcript: dead.transcript, prompt: dead.prompt,
    });
    expect(doc.sessions.find((s) => s.session_key === "remote")).toEqual(
      before.sessions.find((s) => s.session_key === "remote")
    );
    const res = await getExchanges(hub, "dead");
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(history);
  });

  test.each([ev.Done, ev.Attention, ev.Error])("liveness ingests nothing for a %s row with a dead process", async (eventType) => {
    const { hub, dir } = newHub();
    track(hub);
    await post(hub, wireEvent("dead", ev.Busy, {
      host: ev.shortHostname(), proc: { pid: 999999 },
    }));
    await post(hub, wireEvent("dead", eventType, { host: ev.shortHostname() }));
    const before = await getState(hub);
    expect(before.sessions[0].proc).toEqual({ pid: 999999 });
    const log = readFileSync(join(dir, "events.jsonl"), "utf8");

    hub.startLiveness(60 * 60 * 1000);
    hub.startLiveness(60 * 60 * 1000);
    expect(await getState(hub)).toEqual(before);
    expect(readFileSync(join(dir, "events.jsonl"), "utf8")).toBe(log);
  });

  test("liveness leaves a busy row with a live process untouched", async () => {
    const { hub, dir } = newHub();
    track(hub);
    await post(hub, wireEvent("alive", ev.Busy, {
      host: ev.shortHostname(), proc: { pid: process.pid },
    }));
    const before = await getState(hub);
    const log = readFileSync(join(dir, "events.jsonl"), "utf8");

    hub.startLiveness(60 * 60 * 1000);
    expect(await getState(hub)).toEqual(before);
    expect(readFileSync(join(dir, "events.jsonl"), "utf8")).toBe(log);
  });

  test("liveness detects a recycled pid via comm mismatch", async () => {
    const { hub } = newHub();
    track(hub);
    const recycled = wireEvent("recycled", ev.Busy, {
      proc: { pid: process.pid, name: "definitely-not-this-process" },
    });
    recycled.host = ev.shortHostname();
    await post(hub, recycled);
    hub.startLiveness(60 * 60 * 1000);
    const doc = await getState(hub);
    expect(doc.sessions).toHaveLength(1);
    expect(doc.sessions[0]).toMatchObject({
      session_key: "recycled", event: ev.Done, reason: "exited",
    });
  });

  test("open-time process check marks dead idle local sessions, preserving history and hidden or remote rows", async () => {
    const checkedPids: number[] = [];
    const { hub } = newHub((processes) => {
      checkedPids.push(...processes.map((p) => p.pid));
      return processes.filter((p) => p.pid === 999999);
    });
    track(hub);
    const deadProc = { pid: 999999, name: "claude" };
    const local = wireEvent("idle-dead", ev.Busy, {
      host: ev.shortHostname(), proc: deadProc, prompt: "keep this prompt",
    });
    await post(hub, local);
    await post(hub, wireEvent("idle-dead", ev.Done, { host: ev.shortHostname(), reply: "keep this reply" }));
    const hidden = wireEvent("hidden-dead", ev.Busy, {
      host: ev.shortHostname(), proc: deadProc,
    });
    await post(hub, hidden);
    await post(hub, wireEvent("hidden-dead", ev.Done, { host: ev.shortHostname() }));
    await post(hub, wireEvent("hidden-dead", ev.Hide));
    await post(hub, wireEvent("remote-dead", ev.Done, {
      host: "some-other-host", proc: deadProc,
    }));
    const historyBefore = await (await getExchanges(hub, "idle-dead")).json();

    const checked = await postProcessCheck(hub);
    expect(checked.status).toBe(200);
    expect(await checked.json()).toEqual({ checked: true });
    expect(checkedPids).toEqual([999999]);
    const doc = await getState(hub);
    expect(doc.sessions.find((s) => s.session_key === "idle-dead")).toMatchObject({
      event: ev.Done, reason: "exited", host: ev.shortHostname(), proc: deadProc,
    });
    expect(doc.sessions.find((s) => s.session_key === "hidden-dead")).toMatchObject({
      event: ev.Done, hidden: true,
    });
    const remote = doc.sessions.find((s) => s.session_key === "remote-dead")!;
    expect(remote).toMatchObject({ event: ev.Done, host: "some-other-host" });
    expect(remote.reason).toBeUndefined();
    expect(await (await getExchanges(hub, "idle-dead")).json()).toEqual(historyBefore);
  });
});

describe("ingest dedupe", () => {
  test("a redelivered event id is applied exactly once", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const hub = track(new Hub(dir, "test"));
    const key = "dedupe";
    await post(hub, wireEvent(key, ev.Busy, { prompt: "p1" }));
    const done = wireEvent(key, ev.Done, { prompt: "p1-again", reply: "r1" });
    // The forwarder drain is at-least-once: the same event (same id) can be
    // sent twice. Without ingest dedupe the ring would double-commit.
    await post(hub, done);
    await post(hub, { ...done });
    const res = await getExchanges(hub, key);
    const body = await res.json();
    expect(body.exchanges.length).toBe(2);
  });

  test("the dedupe window survives a hub restart via log replay", async () => {
    const dir = mkdtempSync(join(tmpdir(), "sbhub-"));
    const first = track(new Hub(dir, "test"));
    const key = "dedupe-restart";
    const done = wireEvent(key, ev.Done, { prompt: "p", reply: "r" });
    await post(first, done);
    first.close();
    const second = track(new Hub(dir, "test"));
    await post(second, { ...done });
    const res = await getExchanges(second, key);
    const body = await res.json();
    expect(body.exchanges.length).toBe(1);
  });
});
