// Pure helpers for the dashboard plugin. No Qt or networking in here so the
// parsing and state rules can be exercised with node in test/model.test.js.

var MAX_NOTES = 20000
var MAX_TEXT = 200
var MAX_ITEMS = 100
var MAX_REMINDERS = 20
var MAX_NOTIFY = 180

// Control characters have no place in a label, a stored item, or a
// notification. Newlines are kept only for the scratchpad, where they carry
// meaning; tabs are kept there too so indentation survives a save.
function cleanText(value, max, keepLayout) {
  var limit = Math.max(1, Number(max) || MAX_TEXT)
  var text = String(value === undefined || value === null ? "" : value)
  if (keepLayout) {
    text = text.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "")
  } else {
    text = text.replace(/[\u0000-\u001F\u007F]/g, " ").replace(/\s+/g, " ")
  }
  text = text.replace(/^\s+|\s+$/g, "")
  return text.length > limit ? text.slice(0, limit) : text
}

function plainText(value) {
  return cleanText(value, MAX_TEXT, false)
}

function noteText(value) {
  return cleanText(value, MAX_NOTES, true)
}

// Omarchy's notification component owns a Text with the default rich-text
// format, so anything dynamic handed to it is neutralised here first.
function safeNotificationText(value, max) {
  var limit = Math.max(1, Number(max) || MAX_NOTIFY)
  return cleanText(value, limit, false)
    .replace(/</g, "‹")
    .replace(/>/g, "›")
    .replace(/&/g, "and")
    .slice(0, limit)
}

function clampInt(value, min, max, fallback) {
  var number = Math.round(Number(value))
  if (!isFinite(number)) return fallback
  return Math.max(min, Math.min(max, number))
}

function parseKeyValue(text) {
  var result = {}
  String(text || "").split(/\r?\n/).forEach(function(line) {
    var split = line.indexOf("\t")
    if (split <= 0) return
    var key = line.slice(0, split).trim()
    if (key) result[key] = line.slice(split + 1).trim()
  })
  return result
}

function parseMemoryValue(value) {
  var match = /(-?\d+(?:\.\d+)?)\s*([KMGTP]?B)/i.exec(String(value || ""))
  if (!match) return -1
  var amount = Number(match[1])
  var unit = match[2].toUpperCase()
  var scale = {
    B: 1 / 1048576,
    KB: 1 / 1024,
    MB: 1,
    GB: 1024,
    TB: 1048576,
    PB: 1073741824
  }[unit]
  return scale === undefined ? -1 : amount * scale
}

function parseSystemStats(text) {
  var values = parseKeyValue(text)
  var cpuValue = -1
  var cpuMatch = /(-?\d+(?:\.\d+)?)\s*%/.exec(values.cpu || "")
  if (cpuMatch) cpuValue = clampInt(cpuMatch[1], 0, 100, -1)

  var memoryPercent = -1
  var memoryNumbers = /(-?\d+(?:\.\d+)?)\s*([KMGTP]?B)\s*\/\s*(-?\d+(?:\.\d+)?)\s*([KMGTP]?B)/i.exec(values.memory || "")
  if (memoryNumbers) {
    var used = parseMemoryValue(memoryNumbers[1] + memoryNumbers[2])
    var total = parseMemoryValue(memoryNumbers[3] + memoryNumbers[4])
    if (used >= 0 && total > 0) memoryPercent = clampInt((used / total) * 100, 0, 100, -1)
  }

  return {
    cpu: plainText(values.cpu || ""),
    memory: plainText(values.memory || ""),
    cpuValue: cpuValue,
    memoryPercent: memoryPercent
  }
}

function parseDiskUsage(text) {
  var lines = String(text || "").trim().split(/\r?\n/)
  for (var i = 0; i < lines.length; i++) {
    var fields = lines[i].trim().split(/\s+/)
    if (fields.length < 6 || !/^\d+%$/.test(fields[4])) continue
    return {
      capacity: clampInt(fields[4].slice(0, -1), 0, 100, 0),
      usedKb: String(Number(fields[2]) || 0),
      availableKb: String(Number(fields[3]) || 0),
      mount: plainText(fields[5])
    }
  }
  return { capacity: -1, usedKb: "", availableKb: "", mount: "" }
}

function parseNetworkStatus(text) {
  var lines = String(text || "").split(/\r?\n/)
  for (var i = 0; i < lines.length; i++) {
    if (!lines[i].trim()) continue
    var parts = lines[i].split("\t").map(function(part) { return part.trim() })
    return {
      kind: plainText(parts[0] || ""),
      interface: plainText(parts[1] || ""),
      detail: plainText(parts.slice(2).filter(Boolean).join(" · "))
    }
  }
  return { kind: "", interface: "", detail: "" }
}

function parseWeather(text) {
  var summary = plainText(text)
  var temperature = ""
  var wind = ""
  var tempMatch = /Temp\s+(-?\d+(?:\.\d+)?\s*°\s*[CF])/i.exec(summary)
  if (tempMatch) temperature = tempMatch[1]
  var windMatch = /Wind\s+(.+)$/i.exec(summary)
  if (windMatch) wind = windMatch[1]
  return { summary: summary, temperature: temperature, wind: wind }
}

function formatBytes(kilobytes, formatNumber) {
  var value = Number(kilobytes) || 0
  var units = ["KB", "MB", "GB", "TB"]
  var index = 0
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024
    index++
  }
  var digits = index === 0 || value >= 100 ? 0 : value >= 10 ? 1 : 2
  var format = typeof formatNumber === "function"
    ? formatNumber
    : function(number) { return String(number) }
  return format(Number(value.toFixed(digits))) + " " + units[index]
}

function validMinutes(value) {
  var number = Math.round(Number(value))
  if (!isFinite(number) || number < 1 || number > 1440) return 0
  return number
}

function defaultState() {
  return { notes: "", checklist: [], reminders: [] }
}

function normaliseState(raw) {
  var source = raw && typeof raw === "object" ? raw : {}
  var result = defaultState()

  result.notes = noteText(source.notes)

  var checklist = Array.isArray(source.checklist) ? source.checklist : []
  for (var i = 0; i < checklist.length && result.checklist.length < MAX_ITEMS; i++) {
    var entry = checklist[i]
    var text = plainText(entry && entry.text)
    if (!text) continue
    result.checklist.push({ text: text, done: !!(entry && entry.done) })
  }

  var reminders = Array.isArray(source.reminders) ? source.reminders : []
  for (var j = 0; j < reminders.length && result.reminders.length < MAX_REMINDERS; j++) {
    var item = reminders[j]
    var message = plainText(item && item.message)
    var dueAt = Number(item && item.dueAt)
    var minutes = validMinutes(item && item.minutes)
    if (!message || !isFinite(dueAt) || dueAt <= 0 || minutes <= 0) continue
    result.reminders.push({
      id: plainText(item.id) || String(j),
      message: message,
      minutes: minutes,
      dueAt: dueAt
    })
  }
  return result
}

function serialiseState(state) {
  return JSON.stringify(normaliseState(state))
}

function addChecklistItem(state, text) {
  var next = normaliseState(state)
  var item = plainText(text)
  if (!item) return next
  if (next.checklist.length >= MAX_ITEMS) next.checklist.shift()
  next.checklist.push({ text: item, done: false })
  return next
}

function toggleChecklistItem(state, index) {
  var next = normaliseState(state)
  var position = clampInt(index, 0, next.checklist.length - 1, -1)
  if (position < 0) return next
  next.checklist[position].done = !next.checklist[position].done
  return next
}

function removeChecklistItem(state, index) {
  var next = normaliseState(state)
  var position = clampInt(index, 0, next.checklist.length - 1, -1)
  if (position < 0) return next
  next.checklist.splice(position, 1)
  return next
}

function addReminder(state, message, minutes, nowMs) {
  var next = normaliseState(state)
  var text = plainText(message)
  var valid = validMinutes(minutes)
  var now = Number(nowMs) || Date.now()
  if (!text || valid <= 0) return next
  if (next.reminders.length >= MAX_REMINDERS) next.reminders.shift()
  next.reminders.push({
    id: String(now) + "-" + next.reminders.length,
    message: text,
    minutes: valid,
    dueAt: now + valid * 60000
  })
  return next
}

function clearReminders(state) {
  var next = normaliseState(state)
  next.reminders = []
  return next
}

if (typeof module !== "undefined") {
  module.exports = {
    MAX_NOTES: MAX_NOTES,
    MAX_TEXT: MAX_TEXT,
    MAX_ITEMS: MAX_ITEMS,
    MAX_REMINDERS: MAX_REMINDERS,
    MAX_NOTIFY: MAX_NOTIFY,
    cleanText: cleanText,
    plainText: plainText,
    noteText: noteText,
    safeNotificationText: safeNotificationText,
    parseKeyValue: parseKeyValue,
    parseSystemStats: parseSystemStats,
    parseDiskUsage: parseDiskUsage,
    parseNetworkStatus: parseNetworkStatus,
    parseWeather: parseWeather,
    formatBytes: formatBytes,
    validMinutes: validMinutes,
    defaultState: defaultState,
    normaliseState: normaliseState,
    serialiseState: serialiseState,
    addChecklistItem: addChecklistItem,
    toggleChecklistItem: toggleChecklistItem,
    removeChecklistItem: removeChecklistItem,
    addReminder: addReminder,
    clearReminders: clearReminders
  }
}
