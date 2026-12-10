.pragma library
// The dot logic: which Claude Code state belongs to workspace id n.
//
// Pure functions, no Quickshell, no Hyprland, so they run under node
// (tests/agent-alerts.test.js). AgentAlertState.qml feeds them plain data:
//
//   sessions   agent-alerts.json's "sessions": { sid: {state, at, win: [..], ws: [..]} }
//   toplevels  every window as { address, workspaceId } (workspaceId null while
//              Hyprland is still creating the window)
//   acked      { sid: at }: the done/error record of session sid written at
//              `at` was acknowledged and is hidden until the helper deletes it
//   now        epoch seconds, for the running ceiling; omitted: no ceiling
//
// Workspace ids are Hyprland's global ids (1-10 on the first monitor, 11-20
// on the second, ...). How an id becomes a pill on which bar is the stock
// widget's business, not ours.

var SEVERITY = { input: 4, error: 3, done: 2, running: 1 }
var FALLBACK_YELLOW = "#e0af68"   // Tokyo Night
var FALLBACK_GREEN = "#9ece6a"
// A running record whose at has not moved for this long shows as done: a
// safety net for every "running never ends" path: 60 min without a hook
// event → green. The helper refreshes at on every hook event at least every
// 20 min (REFRESH), so only a turn without any hook event for 60 min, or
// background work that fires none, ends up here.
var RUNNING_CEILING = 3600

// The sessions of a v1.1 state file, or null when the text is not one
// (half-written, foreign, empty): the caller then keeps what it had.
function parseSessions(text) {
  try {
    var parsed = JSON.parse(String(text || ""))
    if (parsed && typeof parsed === "object" && parsed.sessions && typeof parsed.sessions === "object")
      return parsed.sessions
  } catch (e) {}
  return null
}

// Yellow and green from a theme's colors.toml, with the line regex the
// shell's own Color.loadColors uses.
function parseThemeColors(text) {
  var lines = String(text || "").split("\n")
  var yellow = "", green = ""
  for (var i = 0; i < lines.length; i++) {
    var m = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
    if (!m) continue
    if (m[1] === "yellow") yellow = m[2]
    else if (m[1] === "green") green = m[2]
  }
  return { yellow: yellow || FALLBACK_YELLOW, green: green || FALLBACK_GREEN }
}

// The state the bar shows for a record: its own, except a running record
// past the ceiling, which shows as done.
function shownState(rec, now) {
  if (rec.state === "running" && typeof now === "number" && typeof rec.at === "number"
      && now - rec.at >= RUNNING_CEILING) return "done"
  return rec.state
}

function isFinished(rec, now) {
  var state = shownState(rec, now)
  return state === "done" || state === "error"
}

// Where a record shows right now: the workspaces of its live windows. A
// record with addresses but no live window (terminal closed) shows nowhere;
// only a record without addresses falls back to the workspace stored when it
// was written.
function workspacesOf(rec, toplevels) {
  var wins = rec.win
  if (!wins || wins.length === 0) {
    if (Array.isArray(rec.ws)) return rec.ws
    return typeof rec.ws === "number" ? [rec.ws] : []
  }
  var ids = []
  for (var i = 0; i < toplevels.length; i++) {
    var t = toplevels[i]
    if (!t || wins.indexOf(t.address) === -1) continue
    if (t.workspaceId === null || t.workspaceId === undefined) continue
    if (ids.indexOf(t.workspaceId) === -1) ids.push(t.workspaceId)
  }
  return ids
}

function isAcked(rec, sid, acked, now) {
  return isFinished(rec, now) && acked[sid] === rec.at
}

// { byWs: {wsId: state}, input, running }: the most pressing state per
// workspace, and whether any session waits for input or is running (each
// drives one shared pulse animation).
function summarize(sessions, toplevels, acked, now) {
  var byWs = {}, input = false, running = false
  for (var sid in sessions) {
    var rec = sessions[sid]
    if (!rec || SEVERITY[rec.state] === undefined || isAcked(rec, sid, acked, now)) continue
    var state = shownState(rec, now)
    var ids = workspacesOf(rec, toplevels)
    for (var i = 0; i < ids.length; i++) {
      if (state === "input") input = true
      else if (state === "running") running = true
      var cur = byWs[ids[i]]
      if (cur === undefined || SEVERITY[state] > SEVERITY[cur]) byWs[ids[i]] = state
    }
  }
  return { byWs: byWs, input: input, running: running }
}

// "" or the state summarize() found for workspace wsId.
function stateOn(summary, wsId) {
  var state = summary.byWs[wsId]
  return state === undefined ? "" : state
}

// [{sid, at}]: the unacknowledged done/error records shown on workspace wsId,
// i.e. what leaving that workspace acknowledges.
function finishedOn(wsId, sessions, toplevels, acked, now) {
  var out = []
  for (var sid in sessions) {
    var rec = sessions[sid]
    if (!rec || !isFinished(rec, now) || isAcked(rec, sid, acked, now)) continue
    if (workspacesOf(rec, toplevels).indexOf(wsId) === -1) continue
    out.push({ sid: sid, at: rec.at })
  }
  return out
}

// acked without the sessions the file no longer has; the same object when
// nothing goes, so a binding on it does not fire for nothing.
function pruneAcked(acked, sessions) {
  var next = {}, changed = false
  for (var sid in acked) {
    if (sessions[sid] !== undefined) next[sid] = acked[sid]
    else changed = true
  }
  return changed ? next : acked
}

// The workspaces on screen: one per monitor ({name, activeWorkspaceId}). A
// special workspace (negative id, the scratchpad) covers a monitor without
// replacing its workspace, so the monitor keeps the last ordinary one it
// showed, remembered in memory ({monitorName: wsId}). Returns {ids, memory}.
function visibleWorkspaces(monitors, memory) {
  var ids = [], next = {}
  for (var name in memory) next[name] = memory[name]
  for (var i = 0; i < monitors.length; i++) {
    var m = monitors[i]
    if (!m) continue
    var id = m.activeWorkspaceId > 0 ? m.activeWorkspaceId : next[m.name]
    if (id === undefined || id === null) continue
    next[m.name] = id
    if (ids.indexOf(id) === -1) ids.push(id)
  }
  return { ids: ids, memory: next }
}

// The ids in before that are not in after.
function leftScreen(before, after) {
  var out = []
  for (var i = 0; i < before.length; i++)
    if (after.indexOf(before[i]) === -1) out.push(before[i])
  return out
}

if (typeof module !== "undefined") {
  module.exports = {
    SEVERITY: SEVERITY,
    RUNNING_CEILING: RUNNING_CEILING,
    shownState: shownState,
    parseSessions: parseSessions,
    parseThemeColors: parseThemeColors,
    isFinished: isFinished,
    workspacesOf: workspacesOf,
    summarize: summarize,
    stateOn: stateOn,
    finishedOn: finishedOn,
    pruneAcked: pruneAcked,
    visibleWorkspaces: visibleWorkspaces,
    leftScreen: leftScreen,
  }
}
