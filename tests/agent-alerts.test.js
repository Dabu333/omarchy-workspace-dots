// Unit tests for plugin/AgentAlerts.js, the dot logic without Quickshell.
//
//   node --test tests/agent-alerts.test.js
//
// The module is a QML JavaScript library (first line `.pragma library`),
// which node cannot parse; the loader drops that line and runs the rest as a
// function body (in this realm, so deepEqual compares plain objects), so the
// tests exercise the very file the bar loads.
"use strict"
const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")

function load() {
  const file = path.join(__dirname, "..", "plugin", "AgentAlerts.js")
  const source = fs.readFileSync(file, "utf8").replace(/^\.pragma library\s*$/m, "")
  const module = { exports: {} }
  new Function("module", source)(module)
  return module.exports
}
const A = load()

// A window as the bar sees it: address (Quickshell form) and workspace id.
const win = (address, workspaceId) => ({ address, workspaceId })

test("a session lights the workspace its window is on, in any monitor's block", () => {
  const sessions = {
    s1: { state: "done", at: 1, win: ["aa"] },
    s2: { state: "running", at: 2, win: ["bb"] },
  }
  const r = A.summarize(sessions, [win("aa", 12), win("bb", 14)], {})
  assert.deepEqual(r.byWs, { 12: "done", 14: "running" })
  assert.equal(r.running, true)
  assert.equal(r.input, false)
})

test("a guest workspace (another block, shown on this monitor) is lit like any other", () => {
  // DP-6 unplugged: its ws 13 now visits eDP-1. The dot goes by id alone.
  const r = A.summarize({ s: { state: "input", at: 1, win: ["cc"] } }, [win("cc", 13)], {})
  assert.equal(A.stateOn(r, 13), "input")
  assert.equal(r.input, true)
})

test("the most pressing state wins on a shared workspace: input > error > done > running", () => {
  const tops = [win("a", 3), win("b", 3), win("c", 3), win("d", 3)]
  const all = {
    r: { state: "running", at: 1, win: ["a"] },
    d: { state: "done", at: 1, win: ["b"] },
    e: { state: "error", at: 1, win: ["c"] },
    i: { state: "input", at: 1, win: ["d"] },
  }
  assert.equal(A.stateOn(A.summarize(all, tops, {}), 3), "input")
  delete all.i
  assert.equal(A.stateOn(A.summarize(all, tops, {}), 3), "error")
  delete all.e
  assert.equal(A.stateOn(A.summarize(all, tops, {}), 3), "done")
  delete all.d
  assert.equal(A.stateOn(A.summarize(all, tops, {}), 3), "running")
})

test("no dot: unknown workspace, unknown state, closed window, window still being created", () => {
  const sessions = {
    weird: { state: "sleeping", at: 1, win: ["a"] },
    closed: { state: "done", at: 1, win: ["gone"] },
    fresh: { state: "done", at: 1, win: ["new"] },
  }
  const r = A.summarize(sessions, [win("a", 2), win("new", null)], {})
  assert.deepEqual(r.byWs, {})
  assert.equal(A.stateOn(r, 7), "")
})

test("a record without window addresses falls back to the workspace stored at write time", () => {
  assert.deepEqual(A.workspacesOf({ ws: [4, 15] }, []), [4, 15])
  assert.deepEqual(A.workspacesOf({ ws: 6 }, []), [6])
  assert.deepEqual(A.workspacesOf({}, []), [])
})

test("one session in two windows on two workspaces lights both, each once", () => {
  const ids = A.workspacesOf({ win: ["a", "b", "c"] }, [win("a", 2), win("b", 12), win("c", 2)])
  assert.deepEqual(ids, [2, 12])
})

test("an acknowledged done record is hidden; a newer record of the same session is not", () => {
  const tops = [win("a", 12)]
  assert.equal(A.stateOn(A.summarize({ s: { state: "done", at: 5, win: ["a"] } }, tops, { s: 5 }), 12), "")
  assert.equal(A.stateOn(A.summarize({ s: { state: "done", at: 9, win: ["a"] } }, tops, { s: 5 }), 12), "done")
  // running/input are never acknowledged.
  assert.equal(A.stateOn(A.summarize({ s: { state: "input", at: 5, win: ["a"] } }, tops, { s: 5 }), 12), "input")
})

test("finishedOn names exactly the unacknowledged done/error records shown on a workspace", () => {
  const sessions = {
    d: { state: "done", at: 1, win: ["a"] },
    e: { state: "error", at: 2, win: ["b"] },
    r: { state: "running", at: 3, win: ["a"] },
    old: { state: "done", at: 4, win: ["a"] },
    elsewhere: { state: "done", at: 5, win: ["c"] },
  }
  const tops = [win("a", 12), win("b", 12), win("c", 2)]
  const got = A.finishedOn(12, sessions, tops, { old: 4 })
  assert.deepEqual(got, [{ sid: "d", at: 1 }, { sid: "e", at: 2 }])
})

test("pruneAcked forgets sessions the file no longer has and keeps identity when nothing changed", () => {
  const acked = { a: 1, b: 2 }
  assert.equal(A.pruneAcked(acked, { a: {}, b: {} }), acked)
  assert.deepEqual(A.pruneAcked(acked, { b: {} }), { b: 2 })
})

test("parseSessions takes a v1.1 document and rejects anything else", () => {
  assert.deepEqual(A.parseSessions('{"sessions":{"s":{"state":"done"}}}'), { s: { state: "done" } })
  assert.equal(A.parseSessions("{not json"), null)
  assert.equal(A.parseSessions('{"ws":{}}'), null)
  assert.equal(A.parseSessions(""), null)
})

test("parseThemeColors reads yellow and green and falls back to Tokyo Night", () => {
  assert.deepEqual(A.parseThemeColors('yellow = "#111111"\ngreen="#222222"\nred = "#333333"'),
                   { yellow: "#111111", green: "#222222" })
  assert.deepEqual(A.parseThemeColors(""), { yellow: "#e0af68", green: "#9ece6a" })
})

test("visibleWorkspaces: one per monitor; a special workspace keeps the monitor's last one", () => {
  let v = A.visibleWorkspaces([{ name: "eDP-1", activeWorkspaceId: 1 }, { name: "DP-6", activeWorkspaceId: 12 }], {})
  assert.deepEqual(v.ids, [1, 12])
  // Scratchpad over DP-6 (negative id): DP-6 still counts as showing ws 12.
  v = A.visibleWorkspaces([{ name: "eDP-1", activeWorkspaceId: 1 }, { name: "DP-6", activeWorkspaceId: -98 }], v.memory)
  assert.deepEqual(v.ids, [1, 12])
  // A monitor with no workspace yet and no memory adds nothing.
  assert.deepEqual(A.visibleWorkspaces([{ name: "HDMI-A-1", activeWorkspaceId: null }], {}).ids, [])
})

test("leftScreen lists the workspaces that were visible and are not any more", () => {
  assert.deepEqual(A.leftScreen([1, 12], [1, 13]), [12])
  assert.deepEqual(A.leftScreen([1, 12], [12, 1]), [])
})

test("a running record without a hook event for 60 min shows as done (owner's D2, issue #14)", () => {
  const T = 1_000_000
  const sessions = { s: { state: "running", at: T, win: ["aa"] } }
  const tops = [win("aa", 3)]
  assert.equal(A.RUNNING_CEILING, 3600)
  assert.deepEqual(A.summarize(sessions, tops, {}, T + 3599).byWs, { 3: "running" })
  const capped = A.summarize(sessions, tops, {}, T + 3600)
  assert.deepEqual(capped.byWs, { 3: "done" })
  assert.equal(capped.running, false)
  // Leaving the workspace acknowledges it like any finished record ...
  assert.deepEqual(A.finishedOn(3, sessions, tops, {}, T + 3600), [{ sid: "s", at: T }])
  assert.deepEqual(A.finishedOn(3, sessions, tops, {}, T + 10), [])
  assert.deepEqual(A.summarize(sessions, tops, { s: T }, T + 3600).byWs, {})
  // ... and a new write (newer at) shows it again.
  const later = { s: { state: "running", at: T + 4000, win: ["aa"] } }
  assert.deepEqual(A.summarize(later, tops, { s: T }, T + 4001).byWs, { 3: "running" })
  // input waits for a human: never capped. Without a clock nothing is capped.
  assert.deepEqual(A.summarize({ s: { state: "input", at: T, win: ["aa"] } }, tops, {}, T + 99999).byWs, { 3: "input" })
  assert.deepEqual(A.summarize(sessions, tops, {}).byWs, { 3: "running" })
})
