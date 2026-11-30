// Pure formatting, telemetry history, and safety helpers for yosoymario.colab.

var MAX_HISTORY = 24

function sanitize(value, maxLen) {
  var limit = maxLen || 120
  var str = String(value === undefined || value === null ? "" : value)
  str = str.replace(/[\x00-\x1f\x7f]/g, " ").replace(/[<>]/g, "").replace(/\s+/g, " ").trim()
  return str.length > limit ? str.slice(0, limit - 1) + "…" : str
}

function formatMiB(mib) {
  if (typeof mib !== "number" || !isFinite(mib) || mib < 0) return "—"
  if (mib >= 1024) return (mib / 1024).toFixed(1) + " GB"
  return Math.round(mib) + " MB"
}

function formatTokens(n) {
  if (typeof n !== "number" || !isFinite(n) || n < 0) return "—"
  if (n >= 1000000) return (n / 1000000).toFixed(1) + "M"
  if (n >= 1000) return (n / 1000).toFixed(1) + "k"
  return String(Math.round(n))
}

function formatSpeed(tps) {
  if (typeof tps !== "number" || !isFinite(tps) || tps <= 0) return ""
  return (tps >= 100 ? Math.round(tps) : tps.toFixed(1)) + " tok/s"
}

function vramLabel(gpu) {
  if (!gpu) return ""
  var used = typeof gpu.usedMiB === "number" ? (gpu.usedMiB / 1024).toFixed(1) : "—"
  var total = typeof gpu.totalMiB === "number" ? (gpu.totalMiB / 1024).toFixed(1) : "—"
  return used + " / " + total + " GB"
}

function vramPct(gpu) {
  if (!gpu || typeof gpu.usedMiB !== "number" || typeof gpu.totalMiB !== "number" || gpu.totalMiB <= 0) return 0
  return Math.round(Math.max(0, Math.min(100, (gpu.usedMiB / gpu.totalMiB) * 100)))
}

function powerLabel(gpu) {
  if (!gpu || typeof gpu.powerW !== "number") return ""
  var cur = Math.round(gpu.powerW) + "W"
  if (typeof gpu.powerLimitW === "number" && gpu.powerLimitW > 0)
    return cur + " / " + Math.round(gpu.powerLimitW) + "W"
  return cur
}

function ratio(used, total) {
  if (typeof used !== "number" || typeof total !== "number" || total <= 0) return 0
  return Math.max(0, Math.min(1, used / total))
}

function shortAccel(accel) {
  var s = sanitize(accel, 24)
  if (!s || s === "NONE") return "CPU"
  return s.replace(/^NVIDIA\s+/i, "").replace(/^Tesla\s+/i, "")
}

function barLabel(snap, showGpuLabel) {
  if (!showGpuLabel || !snap || !snap.signedIn) return ""
  var sessions = snap.sessions || []
  if (sessions.length === 0) return ""
  var first = shortAccel(sessions[0].accelerator)
  if (sessions.length > 1) return first + " +" + (sessions.length - 1)
  return first
}

function heroMeta(snap, busy) {
  if (busy && !snap) return "CHECKING COLAB…"
  if (!snap) return "NOT CHECKED YET"
  if (!snap.installed) return "COLAB CLI MISSING"
  if (!snap.signedIn) return "SIGN IN REQUIRED"
  var count = (snap.sessions || []).length
  var rate = snap.usage && typeof snap.usage.rateHourly === "number" ? snap.usage.rateHourly : null
  if (count === 0) {
    if (snap.usage && typeof snap.usage.balance === "number")
      return "IDLE · " + snap.usage.balance.toFixed(1) + " CU"
    return "NO ACTIVE SESSIONS"
  }
  var label = count === 1 ? "1 ACTIVE RUNTIME" : count + " ACTIVE RUNTIMES"
  if (rate !== null && rate > 0) label += " · " + rate.toFixed(2) + " CU/HR"
  return label
}

function tooltipSummary(snap) {
  if (!snap) return "Google Colab"
  if (!snap.installed) return "Google Colab · CLI not installed"
  if (!snap.signedIn) return "Google Colab · Click to sign in"
  var sessions = snap.sessions || []
  if (sessions.length === 0) {
    if (snap.usage && typeof snap.usage.balance === "number")
      return "Google Colab · Idle (" + snap.usage.balance.toFixed(1) + " CU)"
    return "Google Colab · No active sessions"
  }
  var s = sessions[0]
  var line = "Google Colab · " + sanitize(s.name, 32) + " (" + shortAccel(s.accelerator) + ")"
  if (s.gpus && s.gpus.length > 0 && typeof s.gpus[0].usedMiB === "number") {
    line += " · " + vramLabel(s.gpus[0])
  }
  return line
}

function gpuStatsLine(gpu) {
  if (!gpu) return ""
  var parts = []
  if (typeof gpu.utilPct === "number") parts.push(gpu.utilPct + "% util")
  if (typeof gpu.tempC === "number") parts.push(gpu.tempC + "°C")
  var p = powerLabel(gpu)
  if (p) parts.push(p)
  return parts.join(" · ")
}

function modelDetail(m) {
  if (!m) return ""
  var parts = []
  if (m.engine) parts.push(sanitize(m.engine, 24))
  if (typeof m.port === "number" && m.port > 0) parts.push(":" + m.port)
  if (typeof m.contextLen === "number" && m.contextLen > 0) parts.push(Math.round(m.contextLen / 1024) + "k ctx")
  if (typeof m.vramMiB === "number" && m.vramMiB > 0) parts.push(formatMiB(m.vramMiB))
  return parts.join(" · ")
}

function modelMetricsLine(m, computedTps) {
  if (!m) return ""
  var parts = []
  var tps = (typeof m.tokPerSec === "number" && m.tokPerSec > 0) ? m.tokPerSec : computedTps
  if (typeof tps === "number" && tps > 0) parts.push(formatSpeed(tps))
  if (typeof m.runningReqs === "number" && m.runningReqs > 0)
    parts.push(m.runningReqs + (m.runningReqs === 1 ? " req" : " reqs"))
  if (typeof m.genTokens === "number" && m.genTokens > 0)
    parts.push(formatTokens(m.genTokens) + " gen")
  if (typeof m.promptTokens === "number" && m.promptTokens > 0)
    parts.push(formatTokens(m.promptTokens) + " in")
  return parts.join(" · ")
}

function pushBounded(arr, val) {
  var next = Array.isArray(arr) ? arr.slice() : []
  next.push(val)
  if (next.length > MAX_HISTORY) next = next.slice(next.length - MAX_HISTORY)
  return next
}

// Record probed GPU & model telemetry samples into an immutable-style map keyed by session name.
function recordSamples(prevHistory, sessions, nowMs) {
  var next = {}
  var old = prevHistory || {}
  var list = Array.isArray(sessions) ? sessions : []
  var ts = typeof nowMs === "number" ? nowMs : Date.now()

  for (var i = 0; i < list.length; i++) {
    var s = list[i]
    if (!s || !s.name) continue
    var prev = old[s.name] || { util: [], vram: [], temp: [], models: {} }
    var rec = {
      util: prev.util ? prev.util.slice() : [],
      vram: prev.vram ? prev.vram.slice() : [],
      temp: prev.temp ? prev.temp.slice() : [],
      models: {}
    }

    if (s.gpus && s.gpus.length > 0) {
      var g0 = s.gpus[0]
      if (typeof g0.utilPct === "number") rec.util = pushBounded(rec.util, g0.utilPct)
      if (typeof g0.totalMiB === "number" && g0.totalMiB > 0 && typeof g0.usedMiB === "number") {
        rec.vram = pushBounded(rec.vram, vramPct(g0))
      }
      if (typeof g0.tempC === "number") rec.temp = pushBounded(rec.temp, g0.tempC)
    }

    var models = s.models || []
    for (var j = 0; j < models.length; j++) {
      var m = models[j]
      if (!m || !m.id) continue
      var key = m.port + ":" + m.id
      var pm = prev.models && prev.models[key] ? prev.models[key] : null
      var tps = (typeof m.tokPerSec === "number" && m.tokPerSec > 0) ? m.tokPerSec : 0
      if (tps === 0 && pm && typeof m.genTokens === "number" && typeof pm.genTokens === "number" && ts > pm.ts) {
        var deltaTok = m.genTokens - pm.genTokens
        var dtSec = (ts - pm.ts) / 1000
        if (deltaTok > 0 && dtSec >= 0.5 && dtSec <= 300) {
          tps = Math.round((deltaTok / dtSec) * 10) / 10
        }
      }
      var series = pm && Array.isArray(pm.tpsSeries) ? pm.tpsSeries.slice() : []
      if (tps > 0 || series.length > 0) series = pushBounded(series, tps)
      rec.models[key] = {
        ts: ts,
        genTokens: typeof m.genTokens === "number" ? m.genTokens : null,
        tps: tps,
        tpsSeries: series
      }
    }

    next[s.name] = rec
  }
  return next
}
