const assert = require("node:assert/strict")
const Model = require("../Model.js")

// Markup-shaped text must never reach Omarchy's notification Text as markup.
assert.equal(
  Model.safeNotificationText('<img src="https://example.invalid/tracker"> & check'),
  "‹img src=\"https://example.invalid/tracker\"› and check"
)
assert.equal(Model.safeNotificationText("hello\n<script>alert(1)</script>"), "hello ‹script›alert(1)‹/script›")
assert.ok(Model.safeNotificationText("x".repeat(500)).length <= Model.MAX_NOTIFY)

const stats = Model.parseSystemStats("cpu\t96%\nmemory\t12.4GB / 15GB\n")
assert.equal(stats.cpuValue, 96)
assert.equal(stats.memoryPercent, 83)

const disk = Model.parseDiskUsage("Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sda 1000 600 400 60% /\n")
assert.equal(disk.capacity, 60)
assert.equal(Model.formatBytes(2048, n => String(n)), "2 MB")

const network = Model.parseNetworkStatus("ethernet\tenp1s0\t192.168.1.2/24\n")
assert.equal(network.kind, "ethernet")
assert.equal(network.interface, "enp1s0")

const weather = Model.parseWeather("Githunguri  ·  Temp 25°C  ·  Wind ←13km/h")
assert.equal(weather.temperature, "25°C")
assert.ok(weather.wind.includes("13km/h"))

let state = Model.defaultState()
state = Model.addChecklistItem(state, "<b>plain</b> item")
assert.equal(state.checklist.length, 1)
assert.equal(state.checklist[0].text, "<b>plain</b> item")
state = Model.toggleChecklistItem(state, 0)
assert.equal(state.checklist[0].done, true)
state = Model.removeChecklistItem(state, 0)
assert.equal(state.checklist.length, 0)

state = Model.addReminder(state, "<img src=x> check oven", 5, 1000)
assert.equal(state.reminders.length, 1)
assert.equal(state.reminders[0].dueAt, 301000)
assert.equal(
  Model.safeNotificationText(state.reminders[0].message),
  "‹img src=x› check oven"
)
assert.equal(Model.addReminder(state, "bad", 0, 2000).reminders.length, 1)

const longNote = "<i>" + "x".repeat(Model.MAX_NOTES + 100) + "</i>"
const saved = Model.serialiseState({ notes: longNote, checklist: [], reminders: [] })
const roundTrip = Model.normaliseState(JSON.parse(saved))
assert.equal(roundTrip.notes.length, Model.MAX_NOTES)
assert.equal(roundTrip.checklist.length, 0)

let tooMany = Model.defaultState()
for (let i = 0; i < Model.MAX_ITEMS + 10; i++) tooMany = Model.addChecklistItem(tooMany, "item " + i)
const bounded = Model.normaliseState({ checklist: tooMany.checklist })
assert.equal(bounded.checklist.length, Model.MAX_ITEMS)

console.log("Model tests passed")
