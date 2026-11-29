import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The dashboard's keyboard-driven panel. BarWidget owns the pill and injects
// the bar, settings, and anchor; this item owns every timer, process, and the
// persisted notes state so reopening the panel never rebuilds the data layer.
Panel {
  id: root
  moduleName: "sondiek.dashboard"
  ipcTarget: "sondiek.dashboard"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  readonly property string omarchy: omarchyPath + "/bin/omarchy"
  property string home: Quickshell.env("HOME") || ""
  readonly property string stateDir: home + "/.local/state/omarchy/plugins/sondiek.dashboard"
  readonly property string statePath: stateDir + "/state.json"
  readonly property string notesPath: stateDir + "/notes.txt"

  readonly property color contentForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ---- Data ---------------------------------------------------------------
  property var systemStats: ({ cpu: "", memory: "", cpuValue: -1, memoryPercent: -1 })
  property var diskUsage: ({ capacity: -1, usedKb: "", availableKb: "", mount: "" })
  property var networkStatus: ({ kind: "", interface: "", detail: "" })
  property var weatherReport: ({ summary: "", temperature: "", wind: "" })
  property int lastUpdatedMs: 0

  property var dashboardState: Model.defaultState()
  property string stateText: ""
  property bool stateLoaded: false
  property bool stateDirty: false
  property bool stateWriteQueued: false
  property string notesText: ""
  property bool notesDirty: false
  property bool notesWriteQueued: false

  property bool animationsOff: false
  property bool barOff: false
  property bool nightLightOn: false
  property bool dndOn: false

  property bool weatherEnabled: root.setting("refreshWeather", true) !== false
  property int lastWeatherMs: 0
  readonly property int weatherRefreshIntervalMs: 30 * 60 * 1000

  readonly property string barText: root.systemStats.cpuValue >= 0
    ? Commons.I18n.formatNumber(Math.round(root.systemStats.cpuValue)) + "%"
    : "—"

  readonly property bool editing: !!panel.loadedContent && (
    !!(panel.loadedContent.notesArea && panel.loadedContent.notesArea.activeFocus)
    || !!(panel.loadedContent.checklistInput && panel.loadedContent.checklistInput.activeFocus)
    || !!(panel.loadedContent.reminderInput && panel.loadedContent.reminderInput.activeFocus)
    || !!(panel.loadedContent.reminderMinutes && panel.loadedContent.reminderMinutes.activeFocus)
  )

  property string lastStatus: ""
  property var pendingAction: null
  property string pendingActionId: ""
  property var focusedButton: null

  // ---- Action catalogue. Every command is a fixed argv array; no user text
  //      is ever interpolated into a shell string. -------------------------
  property var systemActions: [
    { id: "lock", label: strings.t("lock"), icon: "󰌾", command: [root.omarchy, "system", "lock"], confirm: false },
    { id: "suspend", label: strings.t("suspend"), icon: "󰅐", command: ["systemctl", "suspend"], confirm: true },
    { id: "reboot", label: strings.t("reboot"), icon: "󰜉", command: [root.omarchy, "system", "reboot"], confirm: true },
    { id: "shutdown", label: strings.t("shutdown"), icon: "󰐥", command: [root.omarchy, "system", "shutdown"], confirm: true },
    { id: "screenshot", label: strings.t("screenshot"), icon: "󰄀", command: [root.omarchy, "screenshot"], confirm: false }
  ]

  property var toggleActions: [
    { id: "animations", label: strings.t("animations"), icon: "󰓅", command: [root.omarchy, "toggle", "animations"], stateKey: "animations" },
    { id: "bar", label: strings.t("bar"), icon: "󰍹", command: [root.omarchy, "toggle", "bar"], stateKey: "bar" },
    { id: "nightlight", label: strings.t("nightLight"), icon: "󰅟", command: [root.omarchy, "toggle", "nightlight"], stateKey: "nightlight" },
    { id: "dnd", label: strings.t("doNotDisturb"), icon: "󰂛", command: [root.omarchy, "toggle", "notification", "silencing"], stateKey: "dnd" }
  ]

  property var appActions: [
    { id: "browser", label: strings.t("browser"), icon: "󰖟", command: [root.omarchy, "launch", "browser"], detached: true },
    { id: "files", label: strings.t("files"), icon: "󰉋", command: [root.omarchy, "launch", "files"], detached: true },
    { id: "editor", label: strings.t("editor"), icon: "󰎞", command: [root.omarchy, "launch", "editor", root.notesPath], detached: true },
    { id: "terminal", label: strings.t("terminal"), icon: "󰆍", command: [root.omarchy, "launch", "terminal"], detached: true }
  ]

  property var snippetActions: [
    { id: "update", label: strings.t("systemUpdate"), icon: "󰚰", command: [root.omarchy, "launch", "terminal", root.omarchy, "update"], confirm: true, detached: true },
    { id: "about", label: strings.t("systemDetails"), icon: "󰋼", command: [root.omarchy, "launch", "about"], confirm: true, detached: true },
    { id: "speedtest", label: strings.t("speedtest"), icon: "󰓅", command: [root.omarchy, "launch", "terminal", root.omarchy, "network", "speedtest", "down"], confirm: true, detached: true },
    { id: "clearReminders", label: strings.t("clearReminders"), icon: "󰂛", command: [root.omarchy, "reminder", "clear"], confirm: true }
  ]

  // ---- Lifecycle ----------------------------------------------------------
  function open() {
    root.controller.show()
    root.refresh()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  function focusKeys() {
    Qt.callLater(function() {
      if (panel.loadedContent) panel.loadedContent.forceActiveFocus()
    })
  }

  onOpenedChanged: if (opened) {
    root.refresh()
    root.focusKeys()
  }

  Component.onCompleted: {
    mkdirProc.running = true
    root.refresh(true)
  }

  function refresh(explicit) {
    if (!statsProc.running) statsProc.running = true
    if (!diskProc.running) diskProc.running = true
    if (!networkProc.running) networkProc.running = true
    if (root.weatherEnabled
      && (explicit === true || Date.now() - root.lastWeatherMs >= root.weatherRefreshIntervalMs)
      && !weatherProc.running) weatherProc.running = true
    root.refreshToggles()
    stateFile.reload()
    notesFile.reload()
    root.lastUpdatedMs = Date.now()
    root.lastStatus = strings.t("updated").arg(root.currentTimeLabel())
  }

  function currentTimeLabel() {
    return new Date().toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), "HH:mm:ss")
  }

  function formatDueAt(value) {
    var date = new Date(Number(value))
    if (isNaN(date.getTime())) return ""
    return date.toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), "HH:mm")
  }

  function updateSystemStats(raw) {
    root.systemStats = Model.parseSystemStats(raw)
  }

  function updateDiskUsage(raw) {
    root.diskUsage = Model.parseDiskUsage(raw)
  }

  function updateNetworkStatus(raw) {
    root.networkStatus = Model.parseNetworkStatus(raw)
  }

  function updateWeather(raw) {
    root.weatherReport = Model.parseWeather(raw)
    root.lastWeatherMs = Date.now()
  }

  function setWeatherEnabled(value) {
    var enabled = value === true
    if (root.weatherEnabled === enabled) return
    root.weatherEnabled = enabled

    var widget = root.hostWidget
    var current = widget && widget.settings ? widget.settings : ({})
    var entry = ({})
    for (var key in current) if (key !== "id") entry[key] = current[key]
    entry.refreshWeather = enabled
    if (widget) widget.settings = entry
    if (widget && widget.bar && widget.bar.shell && typeof widget.bar.shell.updateEntryInline === "function")
      widget.bar.shell.updateEntryInline(root.moduleName, entry)

    root.lastStatus = enabled ? strings.t("weatherRefreshOn") : strings.t("weatherRefreshOff")
    if (enabled && !weatherProc.running) weatherProc.running = true
  }

  function refreshToggles() {
    if (!animationsStatusProc.running) animationsStatusProc.running = true
    if (!nightlightStatusProc.running) nightlightStatusProc.running = true
    barOffFile.reload()
    quietFile.reload()
  }

  function toggleActive(key) {
    if (key === "animations") return !root.animationsOff
    if (key === "bar") return !root.barOff
    if (key === "nightlight") return root.nightLightOn
    if (key === "dnd") return root.dndOn
    return false
  }

  // ---- Persistence --------------------------------------------------------
  function loadState(raw) {
    if (root.stateWriteQueued) return
    var parsed = {}
    try { parsed = JSON.parse(String(raw || "")) } catch (e) { parsed = {} }
    var next = Model.normaliseState(parsed)
    var serial = Model.serialiseState(next)
    if (root.stateLoaded && serial === root.stateText) return
    root.stateLoaded = true
    root.stateText = serial
    root.dashboardState = next
  }

  function loadNotes(raw) {
    if (root.notesWriteQueued) return
    var text = Model.noteText(raw)
    if (text === root.notesText) return
    root.notesText = text
    var content = panel.loadedContent
    if (content && content.notesArea && content.notesArea.text !== text)
      content.notesArea.text = text
  }

  function scheduleStateSave() {
    root.stateDirty = true
    saveTimer.restart()
  }

  function scheduleNotesSave() {
    root.notesDirty = true
    saveTimer.restart()
  }

  function flushWrites() {
    if (!root.stateDirty && !root.notesDirty) return
    mkdirProc.running = true
  }

  function writeState() {
    root.stateText = Model.serialiseState(root.dashboardState)
    root.stateWriteQueued = true
    stateWriteProc.pendingText = root.stateText + "\n"
    stateWriteProc.running = true
  }

  function writeNotes() {
    root.notesWriteQueued = true
    notesWriteProc.pendingText = root.notesText + "\n"
    notesWriteProc.running = true
  }

  function setNote(value) {
    var text = Model.noteText(value)
    if (text === root.notesText) return
    root.notesText = text
    root.scheduleNotesSave()
  }

  function addChecklist() {
    var content = panel.loadedContent
    if (!content || !content.checklistInput) return
    var text = Model.plainText(content.checklistInput.text)
    if (!text) return
    root.dashboardState = Model.addChecklistItem(root.dashboardState, text)
    content.checklistInput.text = ""
    root.scheduleStateSave()
  }

  function toggleChecklist(index) {
    root.dashboardState = Model.toggleChecklistItem(root.dashboardState, index)
    root.scheduleStateSave()
  }

  function removeChecklist(index) {
    root.dashboardState = Model.removeChecklistItem(root.dashboardState, index)
    root.scheduleStateSave()
  }

  function addReminder() {
    var content = panel.loadedContent
    if (!content || !content.reminderInput || !content.reminderMinutes) return
    var minutes = Model.validMinutes(content.reminderMinutes.text)
    var message = Model.plainText(content.reminderInput.text)
    if (minutes <= 0 || !message) {
      root.lastStatus = strings.t("invalidReminder")
      return
    }

    root.dashboardState = Model.addReminder(root.dashboardState, message, minutes, Date.now())
    content.reminderInput.text = ""
    content.reminderMinutes.text = ""
    root.scheduleStateSave()

    // Omarchy's notification component owns its Text format, so the message
    // is neutralised here before it becomes a notification headline.
    Quickshell.execDetached([
      root.omarchy, "reminder", String(minutes), Model.safeNotificationText(message)
    ])
    root.lastStatus = strings.t("reminderAdded").arg(Commons.I18n.formatNumber(minutes))
  }

  function clearLocalReminders() {
    root.dashboardState = Model.clearReminders(root.dashboardState)
    root.scheduleStateSave()
  }

  function focusNotes() {
    root.open()
    panel.ensureContent()
    Qt.callLater(function() {
      var content = panel.loadedContent
      if (!content || !content.notesArea) return
      content.notesArea.forceActiveFocus()
      if (content.flick) content.flick.contentY = Math.max(0, content.notesArea.y - Style.space(20))
    })
  }

  function focusChecklist() {
    root.open()
    panel.ensureContent()
    Qt.callLater(function() {
      var content = panel.loadedContent
      if (!content || !content.checklistInput) return
      content.checklistInput.forceActiveFocus()
      if (content.flick) content.flick.contentY = Math.max(0, content.checklistInput.y - Style.space(20))
    })
  }

  function focusNext(direction) {
    var content = panel.loadedContent
    if (!content) return
    var next = content.nextItemInFocusChain(direction > 0)
    if (next && next !== content) next.forceActiveFocus()
    else content.forceActiveFocus()
  }

  // ---- Action dispatch ----------------------------------------------------
  function requestAction(action) {
    if (!action) return
    if (action.confirm) {
      root.pendingAction = action
      root.pendingActionId = String(action.id || "")
      root.focusKeys()
      Qt.callLater(function() {
        var content = panel.loadedContent
        if (content && content.confirmButton) content.confirmButton.forceActiveFocus()
      })
      return
    }
    root.executeAction(action)
  }

  function confirmPending() {
    var action = root.pendingAction
    root.pendingAction = null
    root.pendingActionId = ""
    if (action) root.executeAction(action)
    root.focusKeys()
  }

  function cancelPending() {
    root.pendingAction = null
    root.pendingActionId = ""
    root.focusKeys()
  }

  function executeAction(action) {
    if (!action || !action.command || action.command.length === 0) return
    root.lastStatus = strings.t("actionStarted").arg(action.label)

    if (action.detached) {
      Quickshell.execDetached(action.command)
      if (action.id === "clearReminders") root.clearLocalReminders()
      root.close()
      return
    }

    actionProc.command = action.command
    actionProc.running = true
  }

  // ---- Readers ------------------------------------------------------------
  Process {
    id: statsProc
    command: [root.omarchy, "system", "stats"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.updateSystemStats(text)
    }
  }

  Process {
    id: diskProc
    command: ["df", "-P", "-k", "/"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.updateDiskUsage(text)
    }
  }

  Process {
    id: networkProc
    command: [root.omarchy, "network", "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.updateNetworkStatus(text)
    }
  }

  Process {
    id: weatherProc
    command: [root.omarchy, "weather", "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.updateWeather(text)
    }
  }

  Process {
    id: animationsStatusProc
    command: [root.omarchyPath + "/bin/omarchy-hyprland-animations-off"]
    onExited: function(code) { root.animationsOff = code === 0 }
  }

  Process {
    id: nightlightStatusProc
    command: [root.omarchy, "toggle", "nightlight", "--status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try { root.nightLightOn = !!(JSON.parse(text).enabled) }
        catch (e) { root.nightLightOn = false }
      }
    }
  }

  FileView {
    id: barOffFile
    path: root.home + "/.local/state/omarchy/toggles/bar-off"
    watchChanges: true
    printErrors: false
    onLoaded: root.barOff = true
    onLoadFailed: root.barOff = false
    onFileChanged: reload()
  }

  FileView {
    id: quietFile
    path: root.home + "/.local/state/omarchy/notifications/quiet.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      try { root.dndOn = !!(JSON.parse(text()).dnd) }
      catch (e) { root.dndOn = false }
    }
    onLoadFailed: root.dndOn = false
    onFileChanged: reload()
  }

  FileView {
    id: stateFile
    path: root.statePath
    watchChanges: true
    printErrors: false
    onLoaded: root.loadState(text())
    onLoadFailed: root.loadState("")
    onFileChanged: reload()
  }

  FileView {
    id: notesFile
    path: root.notesPath
    watchChanges: true
    printErrors: false
    onLoaded: root.loadNotes(text())
    onLoadFailed: root.loadNotes("")
    onFileChanged: reload()
  }

  // ---- Writers ------------------------------------------------------------
  Timer {
    id: saveTimer
    interval: 500
    onTriggered: root.flushWrites()
  }

  Process {
    id: mkdirProc
    command: ["mkdir", "-p", root.stateDir]
    onExited: function(code) {
      if (code !== 0) {
        root.stateDirty = false
        root.notesDirty = false
        root.lastStatus = strings.t("actionFailed").arg(strings.t("saved"))
        return
      }
      if (root.stateDirty) root.writeState()
      if (root.notesDirty) root.writeNotes()
      root.stateDirty = false
      root.notesDirty = false
    }
  }

  Process {
    id: stateWriteProc
    property string pendingText: ""
    command: ["tee", root.statePath]
    stdinEnabled: true
    onStarted: {
      if (pendingText !== "") {
        write(pendingText)
        pendingText = ""
      }
    }
    onExited: function(code) {
      root.stateWriteQueued = false
      if (code !== 0) root.lastStatus = strings.t("actionFailed").arg(strings.t("saved"))
    }
  }

  Process {
    id: notesWriteProc
    property string pendingText: ""
    command: ["tee", root.notesPath]
    stdinEnabled: true
    onStarted: {
      if (pendingText !== "") {
        write(pendingText)
        pendingText = ""
      }
    }
    onExited: function(code) {
      root.notesWriteQueued = false
      if (code !== 0) root.lastStatus = strings.t("actionFailed").arg(strings.t("saved"))
    }
  }

  Process {
    id: actionProc
    onExited: function(code) {
      var id = root.pendingActionId
      root.pendingActionId = ""
      if (code === 0) {
        if (id === "clearReminders") root.clearLocalReminders()
        root.lastStatus = strings.t("actionStarted").arg(id || "")
      } else {
        root.lastStatus = strings.t("actionFailed").arg(id || "")
      }
      root.refreshToggles()
    }
  }

  Timer {
    interval: 5000
    running: true
    repeat: true
    onTriggered: {
      if (!statsProc.running) statsProc.running = true
      if (!diskProc.running) diskProc.running = true
    }
  }

  Timer {
    interval: root.weatherRefreshIntervalMs
    running: root.weatherEnabled
    repeat: true
    onTriggered: if (!weatherProc.running) weatherProc.running = true
  }

  Timer {
    interval: 10000
    running: root.opened
    repeat: true
    onTriggered: root.refreshToggles()
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(620))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias notesArea: notesArea
      property alias checklistInput: checklistInput
      property alias reminderInput: reminderInput
      property alias reminderMinutes: reminderMinutes
      property alias flick: flick
      property alias confirmButton: confirmButton

      anchors.fill: parent
      implicitHeight: flick.implicitHeight
      blocked: root.editing

      onCloseRequested: root.close()
      onMoveRequested: function(dx, dy) {
        if (dy === 0) return
        var max = Math.max(0, flick.contentHeight - flick.height)
        flick.contentY = Math.max(0, Math.min(max, flick.contentY + dy * Style.space(40)))
      }
      onActivateRequested: function(modifiers) {
        if (root.pendingAction) root.confirmPending()
        else if (root.focusedButton && root.focusedButton.activeFocus) root.focusedButton.clicked()
      }
      onTabRequested: function(direction) { root.focusNext(direction) }
      onTextKey: function(text, modifiers) {
        if (text === "r" || text === "R") root.refresh(true)
        else if (text === "e" || text === "E") root.focusNotes()
        else if (text === "c" || text === "C") root.focusChecklist()
      }

      Flickable {
        id: flick
        anchors.fill: parent
        implicitHeight: Math.min(column.implicitHeight, Style.space(620))
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
          id: column
          width: parent.width
          spacing: Style.space(14)

          // ---- Hero --------------------------------------------------------
          Item {
            width: parent.width
            height: Math.max(heroIcon.implicitHeight, heroTexts.implicitHeight)

            Text {
              id: heroIcon
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: "󰓅"
              textFormat: Text.PlainText
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.display
            }

            Column {
              id: heroTexts
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(12)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                width: parent.width
                text: strings.t("name")
                textFormat: Text.PlainText
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.title
                font.bold: true
              }

              Text {
                width: parent.width
                text: root.lastStatus || strings.t("shortcuts")
                textFormat: Text.PlainText
                color: Qt.darker(root.contentForeground, 1.5)
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }
            }
          }

          // ---- Stats -------------------------------------------------------
          PanelSectionHeader {
            text: strings.t("system")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          Row {
            id: statRow
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: [
                { icon: "󰓅", label: strings.t("cpu"), value: root.systemStats.cpu || "—" },
                { icon: "󰍛", label: strings.t("memory"), value: root.systemStats.memoryPercent >= 0 ? Commons.I18n.formatNumber(root.systemStats.memoryPercent) + "%" : (root.systemStats.memory || "—") },
                { icon: "󰋊", label: strings.t("disk"), value: root.diskUsage.capacity >= 0 ? Commons.I18n.formatNumber(root.diskUsage.capacity) + "%" : "—" },
                { icon: "󰛳", label: strings.t("network"), value: root.networkStatus.kind || "—" },
                { icon: "󰅟", label: strings.t("weather"), value: root.weatherReport.temperature || "—" }
              ]

              Rectangle {
                required property var modelData
                width: (statRow.width - statRow.spacing * 4) / 5
                height: Style.space(66)
                radius: Style.cornerRadius
                color: Qt.rgba(root.contentForeground.r, root.contentForeground.g, root.contentForeground.b, 0.06)

                Column {
                  anchors.centerIn: parent
                  spacing: Style.space(2)
                  width: parent.width - Style.space(8)

                  Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: modelData.icon
                    textFormat: Text.PlainText
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.icon
                  }

                  Text {
                    width: parent.width
                    text: modelData.label.toUpperCase()
                    textFormat: Text.PlainText
                    color: Qt.darker(root.contentForeground, 1.6)
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    font.letterSpacing: 1
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                  }

                  Text {
                    width: parent.width
                    text: modelData.value
                    textFormat: Text.PlainText
                    color: root.contentForeground
                    font.family: root.contentFontFamily
                    font.pixelSize: Style.font.bodySmall
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }

          Text {
            width: parent.width
            text: root.diskUsage.capacity >= 0
              ? Model.formatBytes(root.diskUsage.usedKb, Commons.I18n.formatNumber) + " / " + Model.formatBytes(Number(root.diskUsage.usedKb) + Number(root.diskUsage.availableKb), Commons.I18n.formatNumber) + " · " + root.diskUsage.mount
              : ""
            textFormat: Text.PlainText
            visible: text !== ""
            color: Qt.darker(root.contentForeground, 1.5)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            text: root.networkStatus.interface
              ? root.networkStatus.kind + " · " + root.networkStatus.interface + (root.networkStatus.detail ? " · " + root.networkStatus.detail : "")
              : root.weatherReport.summary
            textFormat: Text.PlainText
            visible: text !== ""
            color: Qt.darker(root.contentForeground, 1.5)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Button {
            text: strings.t("weatherRefresh") + " · " + (root.weatherEnabled ? strings.t("on") : strings.t("off"))
            iconText: "󰑐"
            tooltipText: strings.t("weatherRefreshTooltip")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            iconSize: Style.font.icon
            focusable: true
            active: root.weatherEnabled
            onActiveFocusChanged: if (activeFocus) root.focusedButton = this
            onClicked: root.setWeatherEnabled(!root.weatherEnabled)
          }

          // ---- Quick actions ----------------------------------------------
          PanelSectionHeader {
            text: strings.t("actions")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          PanelSectionHeader {
            text: strings.t("system")
            foreground: Qt.darker(root.contentForeground, 1.5)
            fontFamily: root.contentFontFamily
          }

          Grid {
            id: systemGrid
            width: parent.width
            columns: 3
            spacing: Style.space(6)
            Repeater {
              model: root.systemActions
              Button {
                required property var modelData
                width: (systemGrid.width - systemGrid.spacing * (systemGrid.columns - 1)) / systemGrid.columns
                text: modelData.label
                iconText: modelData.icon
                tooltipText: modelData.confirm ? strings.t("confirmTitle").arg(modelData.label) : modelData.label
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
                fontSize: Style.font.bodySmall
                iconSize: Style.font.icon
                focusable: true
                onActiveFocusChanged: if (activeFocus) root.focusedButton = this
                onClicked: root.requestAction(modelData)
              }
            }
          }

          PanelSectionHeader {
            text: strings.t("toggles")
            foreground: Qt.darker(root.contentForeground, 1.5)
            fontFamily: root.contentFontFamily
          }

          Grid {
            id: toggleGrid
            width: parent.width
            columns: 2
            spacing: Style.space(6)
            Repeater {
              model: root.toggleActions
              Button {
                required property var modelData
                width: (toggleGrid.width - toggleGrid.spacing * (toggleGrid.columns - 1)) / toggleGrid.columns
                text: modelData.label + " · " + (root.toggleActive(modelData.stateKey) ? strings.t("on") : strings.t("off"))
                iconText: modelData.icon
                tooltipText: modelData.label
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
                fontSize: Style.font.bodySmall
                iconSize: Style.font.icon
                focusable: true
                active: root.toggleActive(modelData.stateKey)
                onActiveFocusChanged: if (activeFocus) root.focusedButton = this
                onClicked: root.requestAction(modelData)
              }
            }
          }

          PanelSectionHeader {
            text: strings.t("apps")
            foreground: Qt.darker(root.contentForeground, 1.5)
            fontFamily: root.contentFontFamily
          }

          Grid {
            id: appGrid
            width: parent.width
            columns: 2
            spacing: Style.space(6)
            Repeater {
              model: root.appActions
              Button {
                required property var modelData
                width: (appGrid.width - appGrid.spacing * (appGrid.columns - 1)) / appGrid.columns
                text: modelData.label
                iconText: modelData.icon
                tooltipText: modelData.label
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
                fontSize: Style.font.bodySmall
                iconSize: Style.font.icon
                focusable: true
                onActiveFocusChanged: if (activeFocus) root.focusedButton = this
                onClicked: root.requestAction(modelData)
              }
            }
          }

          PanelSectionHeader {
            text: strings.t("snippets")
            foreground: Qt.darker(root.contentForeground, 1.5)
            fontFamily: root.contentFontFamily
          }

          Grid {
            id: snippetGrid
            width: parent.width
            columns: 2
            spacing: Style.space(6)
            Repeater {
              model: root.snippetActions
              Button {
                required property var modelData
                width: (snippetGrid.width - snippetGrid.spacing * (snippetGrid.columns - 1)) / snippetGrid.columns
                text: modelData.label
                iconText: modelData.icon
                tooltipText: modelData.label
                foreground: root.contentForeground
                fontFamily: root.contentFontFamily
                fontSize: Style.font.bodySmall
                iconSize: Style.font.icon
                focusable: true
                onActiveFocusChanged: if (activeFocus) root.focusedButton = this
                onClicked: root.requestAction(modelData)
              }
            }
          }

          // ---- Scratchpad --------------------------------------------------
          PanelSectionHeader {
            text: strings.t("notes")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          Controls.TextArea {
            id: notesArea
            width: parent.width
            height: Style.space(110)
            text: ""
            textFormat: Text.PlainText
            placeholderText: strings.t("notePlaceholder")
            placeholderTextColor: Qt.darker(root.contentForeground, 1.8)
            color: root.contentForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.body
            background: Rectangle {
              radius: Style.cornerRadius
              color: Qt.rgba(root.contentForeground.r, root.contentForeground.g, root.contentForeground.b, 0.06)
            }
            Component.onCompleted: text = root.notesText
            onTextChanged: if (text !== root.notesText) root.setNote(text)
          }

          Button {
            text: strings.t("openEditor")
            iconText: "󰎞"
            tooltipText: root.notesPath
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            focusable: true
            onActiveFocusChanged: if (activeFocus) root.focusedButton = this
            onClicked: {
              Quickshell.execDetached([root.omarchy, "launch", "editor", root.notesPath])
              root.close()
            }
          }

          // ---- Checklist ---------------------------------------------------
          PanelSectionHeader {
            text: strings.t("checklist")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          Column {
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: root.dashboardState.checklist

              Row {
                required property var modelData
                required property int index
                width: parent.width
                spacing: Style.space(6)

                PanelActionButton {
                  iconText: modelData.done ? "󰄲" : "󰄮"
                  tooltipText: strings.t("toggleItem")
                  foreground: root.contentForeground
                  fontFamily: root.contentFontFamily
                  onClicked: root.toggleChecklist(index)
                }

                Text {
                  width: parent.width - Style.space(56)
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.text
                  textFormat: Text.PlainText
                  color: modelData.done ? Qt.darker(root.contentForeground, 1.8) : root.contentForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.body
                  font.strikeout: modelData.done
                  elide: Text.ElideRight
                }

                PanelActionButton {
                  iconText: "󰅖"
                  tooltipText: strings.t("clear")
                  foreground: root.contentForeground
                  fontFamily: root.contentFontFamily
                  onClicked: root.removeChecklist(index)
                }
              }
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(6)

            TextField {
              id: checklistInput
              width: parent.width - addChecklist.implicitWidth - parent.spacing
              placeholderText: strings.t("checklistPlaceholder")
              foreground: root.contentForeground
              font.family: root.contentFontFamily
              Keys.onReturnPressed: root.addChecklist()
            }

            Button {
              id: addChecklist
              text: strings.t("add")
              tooltipText: strings.t("add")
              foreground: root.contentForeground
              fontFamily: root.contentFontFamily
              focusable: true
              onActiveFocusChanged: if (activeFocus) root.focusedButton = this
              onClicked: root.addChecklist()
            }
          }

          // ---- Reminders ---------------------------------------------------
          PanelSectionHeader {
            text: strings.t("reminders")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          Column {
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: root.dashboardState.reminders

              Row {
                required property var modelData
                width: parent.width
                spacing: Style.space(8)

                Text {
                  text: "󰀠"
                  textFormat: Text.PlainText
                  color: root.contentForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.body
                }

                Text {
                  width: parent.width - Style.space(90)
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData.message
                  textFormat: Text.PlainText
                  color: root.contentForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                }

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("dueAt").arg(root.formatDueAt(modelData.dueAt))
                  textFormat: Text.PlainText
                  color: Qt.darker(root.contentForeground, 1.6)
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(6)

            TextField {
              id: reminderMinutes
              width: Style.space(64)
              placeholderText: strings.t("minutesPlaceholder")
              foreground: root.contentForeground
              font.family: root.contentFontFamily
              inputMethodHints: Qt.ImhDigitsOnly
              validator: IntValidator { bottom: 1; top: 1440 }
            }

            TextField {
              id: reminderInput
              width: parent.width - reminderMinutes.width - addReminder.implicitWidth - parent.spacing * 2
              placeholderText: strings.t("reminderPlaceholder")
              foreground: root.contentForeground
              font.family: root.contentFontFamily
              Keys.onReturnPressed: root.addReminder()
            }

            Button {
              id: addReminder
              text: strings.t("add")
              tooltipText: strings.t("add")
              foreground: root.contentForeground
              fontFamily: root.contentFontFamily
              focusable: true
              onActiveFocusChanged: if (activeFocus) root.focusedButton = this
              onClicked: root.addReminder()
            }
          }
        }
      }

      // Inline confirmation keeps destructive commands and snippets from
      // firing on a stray click, without handing shell text to a dialog.
      Rectangle {
        visible: root.pendingAction !== null
        z: 5
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Style.space(6)
        radius: Style.cornerRadius
        color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.16)

        Row {
          anchors.centerIn: parent
          spacing: Style.space(8)

          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("confirmTitle").arg(root.pendingAction ? root.pendingAction.label : "")
            textFormat: Text.PlainText
            color: root.contentForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }

          Button {
            id: confirmButton
            text: strings.t("confirm")
            tooltipText: strings.t("confirm")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            focusable: true
            onActiveFocusChanged: if (activeFocus) root.focusedButton = this
            onClicked: root.confirmPending()
          }

          Button {
            text: strings.t("cancel")
            tooltipText: strings.t("cancel")
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
            focusable: true
            onActiveFocusChanged: if (activeFocus) root.focusedButton = this
            onClicked: root.cancelPending()
          }
        }
      }
    }
  }
}
