import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "NlpParser.js" as Nlp

Panel {
  id: root
  moduleName: "olo.tasks"
  ipcTarget: "olo.tasks"

  function withAlpha(c, a) {
    return Qt.rgba(c.r, c.g, c.b, a)
  }

  function escapeHtml(str) {
    return String(str || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
  }

  function formatPlainChunk(chunk) {
    var esc = escapeHtml(chunk)
    esc = esc.replace(/\*\*([^*\n]+)\*\*/g, "<b>$1</b>")
    esc = esc.replace(/\r?\n/g, "<br/>")
    return esc
  }

  function normalizeLinkTarget(raw) {
    var u = String(raw || "").trim()
    if (/^https?:\/\//i.test(u) || /^file:\/\//i.test(u) || /^mailto:/i.test(u)) return u
    if (/^www\./i.test(u)) return "https://" + u
    if (u.indexOf("~/") === 0) return "file:///home/olo/" + u.slice(2)
    if (u.indexOf("queue/proposals/") === 0) return "file:///home/olo/truth/" + u
    return u
  }

  function stripTrailingPunct(url) {
    var u = url
    var trail = ""
    while (u.length > 0) {
      var ch = u.charAt(u.length - 1)
      if (ch === "." || ch === "," || ch === ";" || ch === ":" || ch === "!" || ch === "?" || ch === "]" || ch === "}" || ch === "'" || ch === "\"") {
        trail = ch + trail
        u = u.slice(0, -1)
      } else if (ch === ")") {
        var opens = (u.match(/\(/g) || []).length
        var closes = (u.match(/\)/g) || []).length
        if (closes > opens) {
          trail = ch + trail
          u = u.slice(0, -1)
        } else {
          break
        }
      } else {
        break
      }
    }
    return { url: u, trail: trail }
  }

  function linkifyPlainText(str) {
    var s = String(str || "")
    if (s.length === 0) return ""
    var re = /\[([^\]]+)\]\((https?:\/\/[^\s)]+|www\.[^\s)]+|~\/[^\s)]+)\)|(https?:\/\/[^\s<>"]+)|(\bwww\.[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^\s<>"]*)|(~\/[A-Za-z0-9._\/-]+)|(\bqueue\/proposals\/[A-Za-z0-9._\/-]+)/g
    var out = ""
    var lastIdx = 0
    var m
    while ((m = re.exec(s)) !== null) {
      if (m.index > lastIdx) {
        out += formatPlainChunk(s.slice(lastIdx, m.index))
      }
      if (m[1] !== undefined && m[2] !== undefined) {
        var mdHref = escapeHtml(normalizeLinkTarget(m[2]))
        var mdLabel = escapeHtml(m[1])
        out += '<a href="' + mdHref + '">' + mdLabel + '</a>'
      } else {
        var rawTok = m[3] || m[4] || m[5] || m[6] || ""
        var split = stripTrailingPunct(rawTok)
        if (split.url.length > 0) {
          var href = escapeHtml(normalizeLinkTarget(split.url))
          out += '<a href="' + href + '">' + escapeHtml(split.url) + '</a>'
        }
        if (split.trail.length > 0) {
          out += formatPlainChunk(split.trail)
        }
      }
      lastIdx = re.lastIndex
    }
    if (lastIdx < s.length) {
      out += formatPlainChunk(s.slice(lastIdx))
    }
    return out
  }

  function openLink(link) {
    var url = String(link || "").trim()
    if (!url) return
    linkOpener.command = ["/usr/bin/python3", root.bridgePath, "open_url", url]
    linkOpener.running = true
  }

  readonly property color foreground: (bar && bar.foreground) ? bar.foreground : (Color.foreground ? Color.foreground : Qt.color("#e5e7eb"))
  readonly property color urgent: (bar && bar.urgent) ? bar.urgent : (Color.urgent ? Color.urgent : Qt.color("#ef4444"))
  readonly property color dim: withAlpha(foreground, 0.58)
  readonly property color subtleBg: withAlpha(foreground, 0.08)
  readonly property color hoverBg: withAlpha(foreground, 0.14)
  readonly property color borderCol: withAlpha(foreground, 0.18)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string screenName: {
    if (root.QsWindow && root.QsWindow.window && root.QsWindow.window.screen && root.QsWindow.window.screen.name)
      return root.QsWindow.window.screen.name
    if (bar && bar.screen && bar.screen.name)
      return bar.screen.name
    if (bar && bar.modelData && bar.modelData.name)
      return bar.modelData.name
    if (panel && panel.screen && panel.screen.name)
      return panel.screen.name
    return "default"
  }
  readonly property string bridgePath: decodeURIComponent(Qt.resolvedUrl("tasks_bridge.py").toString().replace(/^file:\/\//, ""))

  property var allTasks: []
  property var completedTasks: []
  property var lastJustCompleted: null
  property string todayStr: ""
  property string updatedAt: ""
  property string errorText: ""
  property bool loading: false
  property bool muted: false
  property var agentMeta: ({})
  property int nowEpoch: Math.floor(Date.now() / 1000)

  readonly property int nextDrainSec: {
    var nextEp = Number(agentMeta && agentMeta.nextDrainEpoch ? agentMeta.nextDrainEpoch : 0)
    if (nextEp <= 0) return -1
    var diff = nextEp - nowEpoch
    if (diff >= 0) return diff
    var iv = Number(agentMeta && agentMeta.drainIntervalSec ? agentMeta.drainIntervalSec : 180)
    if (iv > 0) {
      var mod = ((-diff) % iv)
      return mod === 0 ? 0 : (iv - mod)
    }
    return 0
  }

  function formatCountdown(sec) {
    if (sec < 0) return "—"
    if (sec <= 2) return "za chwilę…"
    var m = Math.floor(sec / 60)
    var s = sec % 60
    if (m > 0) return m + "m " + (s < 10 ? "0" : "") + s + "s"
    return s + "s"
  }

  // Filters & view state
  property string scopeFilter: "inbox" // inbox | due | nodate | opportunities | done
  property var selectedLabels: []      // multi-label filter (Click = single, Ctrl+Click = multi)
  property string labelMatchMode: "or" // "or" (LUB) | "and" (I)
  property bool showSomeday: false
  property bool quickAddOpen: false
  property string expandedUid: ""
  property var collapsedGroups: ({ "p4": true })

  // Quick-add state
  property string newPriority: "p2"
  property var newLabels: []
  property string newDueDate: ""
  property string newDueTime: ""
  property bool quickDatePickerOpen: false
  property var quickIgnoredTokens: []

  // Right-click (PPM) Edit Task state
  property var editingTask: null
  property string editPriority: "p2"
  property var editLabels: []
  property string editDueDate: ""
  property string editDueTime: ""
  property bool editDatePickerOpen: false
  property var editIgnoredTokens: []

  readonly property var knownLabels: ["dom", "tech", "studia", "erasmus", "finanse", "konkurs", "projekt", "czeka", "zdrowie", "rodzina", "praca", "sprzedaz", "agent", "gotowy-szkic"]
  readonly property var agentStateLabels: ["agent", "gotowy-szkic", "potrzebuje-info"]

  function agentColor(state) {
    if (state === "working") return Qt.color("#14b8a6")
    if (state === "ready") return Qt.color("#10b981")
    if (state === "needs_info") return Qt.color("#f59e0b")
    return root.dim
  }

  function visibleCardLabels(lbls) {
    var out = []
    if (!lbls) return out
    for (var i = 0; i < lbls.length; i++) {
      if (agentStateLabels.indexOf(lbls[i]) === -1) out.push(lbls[i])
    }
    return out
  }

  // Live NLP parsing for Quick Add & Edit Task
  readonly property var quickNlp: Nlp.parseTaskInput(quickTitle ? quickTitle.text : "", root.todayStr, root.quickIgnoredTokens)
  readonly property var editNlp: Nlp.parseTaskInput(editTitleField ? editTitleField.text : "", root.todayStr, root.editIgnoredTokens)

  readonly property string effectiveNewDue: quickNlp.dueDate !== "" ? quickNlp.dueDate : newDueDate
  readonly property string effectiveNewTime: quickNlp.dueTime !== "" ? quickNlp.dueTime : newDueTime
  readonly property string effectiveNewPri: quickNlp.priority !== "" ? quickNlp.priority : newPriority
  readonly property string effectiveEditDue: editNlp.dueDate !== "" ? editNlp.dueDate : editDueDate
  readonly property string effectiveEditTime: editNlp.dueTime !== "" ? editNlp.dueTime : editDueTime
  readonly property string effectiveEditPri: editNlp.priority !== "" ? editNlp.priority : editPriority

  function mergeUnique(a, b) {
    var out = []
    for (var i = 0; i < a.length; i++) if (a[i] && out.indexOf(a[i]) === -1) out.push(a[i])
    for (var j = 0; j < b.length; j++) if (b[j] && out.indexOf(b[j]) === -1) out.push(b[j])
    return out
  }

  function toggleInArray(arr, item) {
    var next = arr.slice()
    var idx = next.indexOf(item)
    if (idx === -1) next.push(item)
    else next.splice(idx, 1)
    return next
  }

  function addUnique(arr, item) {
    if (!item || arr.indexOf(item) !== -1) return arr
    var next = arr.slice()
    next.push(item)
    return next
  }

  function dismissAllDateTokens(nlpObj, currentIgnored) {
    var next = currentIgnored.slice()
    for (var i = 0; i < nlpObj.tokens.length; i++) {
      var tok = nlpObj.tokens[i]
      if (tok.kind === "date" || tok.kind === "time") {
        var low = tok.text.toLowerCase()
        if (next.indexOf(low) === -1) next.push(low)
      }
    }
    return next
  }

  function clickFilterLabel(lbl, ctrlPressed) {
    if (ctrlPressed) {
      selectedLabels = toggleInArray(selectedLabels, lbl)
    } else {
      if (selectedLabels.length === 1 && selectedLabels[0] === lbl) selectedLabels = []
      else selectedLabels = [lbl]
    }
  }

  readonly property var editorLabelChoices: {
    var base = knownLabels.slice()
    if (editingTask && editingTask.labels) base = mergeUnique(base, editingTask.labels)
    return mergeUnique(base, availableLabels)
  }

  readonly property var quickAddDayTasks: {
    if (!quickAddOpen || effectiveNewDue === "") return []
    var out = []
    for (var i = 0; i < allTasks.length; i++) {
      var t = allTasks[i]
      if (t.collection !== "inbox") continue
      if (t.dueDate === effectiveNewDue) out.push(t)
    }
    var priRank = { p1: 1, p2: 2, p3: 3, p4: 4 }
    out.sort(function(a, b) {
      var ta = a.dueTime || "99:99"
      var tb = b.dueTime || "99:99"
      if (ta !== tb) return ta < tb ? -1 : 1
      return (priRank[a.priority] || 4) - (priRank[b.priority] || 4)
    })
    return out
  }

  readonly property var inboxTasks: {
    var out = []
    for (var i = 0; i < allTasks.length; i++) {
      if (allTasks[i].collection === "inbox") out.push(allTasks[i])
    }
    return out
  }

  readonly property int p1Count: {
    var c = 0
    for (var i = 0; i < inboxTasks.length; i++) {
      var t = inboxTasks[i]
      if (t.priority === "p1" && t.labels.indexOf("someday") === -1) c++
    }
    return c
  }

  readonly property int agentTaskCount: {
    var c = 0
    for (var i = 0; i < inboxTasks.length; i++) {
      if ((inboxTasks[i].agentState || "") !== "") c++
    }
    return c
  }

  readonly property int agentReadyCount: {
    var c = 0
    for (var i = 0; i < inboxTasks.length; i++) {
      if ((inboxTasks[i].agentState || "") === "ready") c++
    }
    return c
  }

  readonly property int agentNeedsInfoCount: {
    var c = 0
    for (var i = 0; i < inboxTasks.length; i++) {
      if ((inboxTasks[i].agentState || "") === "needs_info") c++
    }
    return c
  }

  readonly property int agentWorkingCount: {
    var c = 0
    for (var i = 0; i < inboxTasks.length; i++) {
      if ((inboxTasks[i].agentState || "") === "working") c++
    }
    return c
  }

  readonly property color barAgentColor: {
    if (root.muted) return root.dim
    if (agentNeedsInfoCount > 0) return Qt.color("#f59e0b")
    if (agentReadyCount > 0) return Qt.color("#22c55e")
    return Qt.color("#14b8a6")
  }

  readonly property var availableLabels: {
    var counts = {}
    for (var i = 0; i < allTasks.length; i++) {
      var t = allTasks[i]
      if (scopeFilter === "opportunities" && t.collection !== "opportunities") continue
      if (scopeFilter !== "opportunities" && t.collection !== "inbox") continue
      for (var j = 0; j < t.labels.length; j++) {
        var l = t.labels[j]
        if (l === "someday" || agentStateLabels.indexOf(l) !== -1) continue
        counts[l] = (counts[l] || 0) + 1
      }
    }
    var keys = Object.keys(counts)
    keys.sort(function(a, b) { return counts[b] - counts[a] })
    return keys
  }

  readonly property var filteredTasks: {
    if (scopeFilter === "done") return []
    var qRaw = (searchField ? searchField.text : "").trim()
    var qTerms = qRaw.length > 0 ? qRaw.split(/\s+/) : []
    var out = []
    for (var i = 0; i < allTasks.length; i++) {
      var t = allTasks[i]
      if (scopeFilter === "opportunities") {
        if (t.collection !== "opportunities") continue
      } else {
        if (t.collection !== "inbox") continue
        if (scopeFilter === "agent") {
          if ((t.agentState || "") === "") continue
        } else {
          if (!showSomeday && t.labels.indexOf("someday") !== -1) continue
          if (scopeFilter === "due" && !t.dueDate) continue
          if (scopeFilter === "nodate" && t.dueDate) continue
        }
      }
      if (selectedLabels.length > 0) {
        if (labelMatchMode === "and") {
          var allMatch = true
          for (var a = 0; a < selectedLabels.length; a++) {
            if (t.labels.indexOf(selectedLabels[a]) === -1) { allMatch = false; break }
          }
          if (!allMatch) continue
        } else {
          var anyMatch = false
          for (var o = 0; o < selectedLabels.length; o++) {
            if (t.labels.indexOf(selectedLabels[o]) !== -1) { anyMatch = true; break }
          }
          if (!anyMatch) continue
        }
      }
      if (qTerms.length > 0) {
        var hay = Nlp.foldPl(
          (t.summary || "") + " " + (t.description || "") + " " +
          (t.parentSummary || "") + " " + (t.dueDate || "") + " " +
          (t.dueTime || "") + " " + (t.labels || []).join(" ")
        )
        var qOk = true
        for (var q = 0; q < qTerms.length; q++) {
          var term = qTerms[q]
          var low = term.toLowerCase()
          if (low.charAt(0) === "#" && low.length > 1) {
            var wantTag = Nlp.foldPl(low.slice(1))
            var tagHit = false
            for (var li = 0; li < t.labels.length; li++) {
              if (Nlp.foldPl(t.labels[li]).indexOf(wantTag) !== -1) { tagHit = true; break }
            }
            if (!tagHit) { qOk = false; break }
          } else if (/^p[1-4]$/.test(low)) {
            if (t.priority !== low) { qOk = false; break }
          } else {
            if (hay.indexOf(Nlp.foldPl(low)) === -1) { qOk = false; break }
          }
        }
        if (!qOk) continue
      }
      out.push(t)
    }
    return out
  }

  function orderWithSubtasks(items) {
    var inGroup = {}
    for (var i = 0; i < items.length; i++) inGroup[items[i].uid] = true

    var childrenByParent = {}
    var roots = []
    for (var j = 0; j < items.length; j++) {
      var it = items[j]
      if (it.parentId && inGroup[it.parentId]) {
        if (!childrenByParent[it.parentId]) childrenByParent[it.parentId] = []
        childrenByParent[it.parentId].push(it)
      } else {
        roots.push(it)
      }
    }

    var ordered = []
    for (var r = 0; r < roots.length; r++) {
      var rootItem = roots[r]
      var isCrossSub = !!(rootItem.parentId && !inGroup[rootItem.parentId])
      ordered.push(Object.assign({}, rootItem, {
        isSubtask: false,
        showParentHint: isCrossSub && !!(rootItem.parentSummary)
      }))
      var kids = childrenByParent[rootItem.uid]
      if (kids) {
        for (var k = 0; k < kids.length; k++) {
          ordered.push(Object.assign({}, kids[k], {
            isSubtask: true,
            showParentHint: false
          }))
        }
      }
    }
    return ordered
  }

  readonly property var priorityGroups: {
    var defs = [
      { key: "p1", title: "P1 · PILNE", raw: [] },
      { key: "p2", title: "P2 · WAŻNE", raw: [] },
      { key: "p3", title: "P3 · NORMALNE", raw: [] },
      { key: "p4", title: "P4 · NISKI", raw: [] }
    ]
    var map = { p1: defs[0], p2: defs[1], p3: defs[2], p4: defs[3] }
    for (var i = 0; i < filteredTasks.length; i++) {
      var t = filteredTasks[i]
      var g = map[t.priority] || defs[3]
      g.raw.push(t)
    }
    var visible = []
    for (var k = 0; k < defs.length; k++) {
      if (defs[k].raw.length > 0) {
        visible.push({
          key: defs[k].key,
          title: defs[k].title,
          items: orderWithSubtasks(defs[k].raw)
        })
      }
    }
    return visible
  }

  function priorityColor(pri) {
    if (pri === "p1") return root.urgent
    if (pri === "p2") return Qt.color("#f59e0b")
    if (pri === "p3") return Qt.color("#60a5fa")
    return root.dim
  }

  function isCollapsed(key) {
    return collapsedGroups[key] === true
  }

  function toggleGroup(key) {
    var next = Object.assign({}, collapsedGroups)
    next[key] = !next[key]
    collapsedGroups = next
  }

  function applyPayload(raw) {
    try {
      var d = JSON.parse(raw)
      if (d && d.ok) {
        if (Array.isArray(d.tasks)) root.allTasks = d.tasks
        if (Array.isArray(d.completed)) root.completedTasks = d.completed
        if (typeof d.muted === "boolean") root.muted = d.muted
        if (d.agentMeta && typeof d.agentMeta === "object") root.agentMeta = d.agentMeta
        root.nowEpoch = Math.floor(Date.now() / 1000)
        if (d.today) root.todayStr = d.today
        if (d.updatedAt) root.updatedAt = d.updatedAt
        root.errorText = ""
      } else if (d && d.error) {
        root.errorText = String(d.error)
      }
    } catch (e) {
      root.errorText = "JSON parse error"
    }
  }

  function toggleMute() {
    root.muted = !root.muted
    muteSaver.command = ["/usr/bin/python3", root.bridgePath, "mute", root.muted ? "on" : "off"]
    muteSaver.running = true
  }

  function openQuickAddFromShortcut() {
    if (root.opened && root.quickAddOpen) {
      root.close()
      return
    }
    root.openQuickAdd()
    if (!root.opened) root.open()
    Qt.callLater(function() { quickTitle.forceActiveFocus() })
  }

  function syncNow() {
    if (worker.running) return
    root.loading = true
    worker.command = ["/usr/bin/python3", root.bridgePath, "fetch"]
    worker.running = true
  }

  function loadCachedThenSync() {
    if (cacheLoader.running) return
    cacheLoader.command = ["/usr/bin/python3", root.bridgePath, "cached"]
    cacheLoader.running = true
  }

  function completeTask(taskObj) {
    var col = taskObj.collection
    var uid = taskObj.uid
    if (editingTask && editingTask.uid === uid) closeEditor()
    lastJustCompleted = taskObj
    var hist = [taskObj]
    for (var h = 0; h < completedTasks.length && hist.length < 25; h++) {
      if (completedTasks[h].uid !== uid) hist.push(completedTasks[h])
    }
    completedTasks = hist

    var next = []
    for (var i = 0; i < allTasks.length; i++) {
      if (!(allTasks[i].uid === uid && allTasks[i].collection === col)) next.push(allTasks[i])
    }
    allTasks = next
    if (expandedUid === uid) expandedUid = ""
    runMutation(["/usr/bin/python3", root.bridgePath, "complete", col, uid])
  }

  function undoCompleteTask(taskObj) {
    var col = taskObj.collection
    var uid = taskObj.uid
    if (lastJustCompleted && lastJustCompleted.uid === uid) lastJustCompleted = null
    var hist = []
    for (var h = 0; h < completedTasks.length; h++) {
      if (completedTasks[h].uid !== uid) hist.push(completedTasks[h])
    }
    completedTasks = hist

    var next = allTasks.slice()
    next.push(taskObj)
    allTasks = next
    if (scopeFilter === "done" && completedTasks.length === 0) scopeFilter = "inbox"
    runMutation(["/usr/bin/python3", root.bridgePath, "uncomplete", col, uid])
  }

  function setTaskPriority(col, uid, pri) {
    var next = []
    for (var i = 0; i < allTasks.length; i++) {
      var t = Object.assign({}, allTasks[i])
      if (t.uid === uid && t.collection === col) t.priority = pri
      next.push(t)
    }
    allTasks = next
    runMutation(["/usr/bin/python3", root.bridgePath, "priority", col, uid, pri])
  }

  function toggleAgentTask(taskObj) {
    var col = taskObj.collection
    var uid = taskObj.uid
    var turningOn = (taskObj.agentState || "") === ""
    var next = []
    for (var i = 0; i < allTasks.length; i++) {
      var t = Object.assign({}, allTasks[i])
      if (t.uid === uid && t.collection === col) {
        var lbls = (t.labels || []).slice()
        if (turningOn) {
          lbls = lbls.filter(function(x) { return x !== "gotowy-szkic" && x !== "potrzebuje-info" })
          if (lbls.indexOf("agent") === -1) lbls.push("agent")
          t.labels = lbls
          t.agentState = "working"
          t.agentStatus = "W kolejce — przekazano agentowi"
          t.agentQueueStatus = "queued"
        } else {
          t.labels = lbls.filter(function(x) { return agentStateLabels.indexOf(x) === -1 })
          t.agentState = ""
          t.agentStatus = ""
          t.agentQueueStatus = ""
        }
      }
      next.push(t)
    }
    allTasks = next
    runMutation(["/usr/bin/python3", root.bridgePath, "agent", col, uid, turningOn ? "on" : "off"])
  }

  function openAgentSession(sessionId, title) {
    if (!sessionId || sessionId.length === 0) return
    sessionOpener.command = ["/usr/bin/python3", root.bridgePath, "open_session", sessionId, String(title || "")]
    sessionOpener.running = true
    root.close()
  }

  function replyToAgentTask(taskObj) {
    if (!taskObj) return
    sessionOpener.command = [
      "/usr/bin/python3",
      root.bridgePath,
      "reply_task",
      String(taskObj.uid || ""),
      String(taskObj.summary || ""),
      String(taskObj.agentSessionId || ""),
      String(taskObj.agentStatus || "")
    ]
    sessionOpener.running = true
    root.close()
  }

  function triggerDrainNow() {
    var jid = (root.agentMeta && root.agentMeta.drainJobId) ? String(root.agentMeta.drainJobId) : "85d17550c1e6"
    runMutation(["/usr/bin/python3", root.bridgePath, "drain_now", jid])
  }

  function openQuickAdd() {
    editingTask = null
    editDatePickerOpen = false
    quickAddOpen = true
    quickIgnoredTokens = []
    if (newLabels.length === 0 && selectedLabels.length > 0) {
      newLabels = selectedLabels.slice()
    }
    Qt.callLater(function() { quickTitle.forceActiveFocus() })
  }

  function closeQuickAdd() {
    quickAddOpen = false
    quickDatePickerOpen = false
    quickIgnoredTokens = []
    Qt.callLater(function() { searchField.forceActiveFocus() })
  }

  function submitQuickAdd() {
    var parsed = quickNlp
    var title = parsed.cleanTitle || quickTitle.text.trim()
    if (!title) return
    var col = scopeFilter === "opportunities" ? "opportunities" : "inbox"
    var due = parsed.dueDate !== "" ? parsed.dueDate : newDueDate
    var dueTime = parsed.dueTime !== "" ? parsed.dueTime : newDueTime
    var pri = parsed.priority !== "" ? parsed.priority : newPriority
    var lbls = mergeUnique(newLabels, parsed.labels)

    // Optimistic local insert so the day preview reflects the new task immediately
    var next = allTasks.slice()
    next.push({
      uid: "tmp-" + Date.now(),
      collection: col,
      summary: title,
      description: "",
      priority: pri,
      dueDate: due || null,
      dueTime: dueTime || null,
      overdue: false,
      dueToday: !!(due && root.todayStr && due === root.todayStr),
      labels: lbls,
      parentId: null,
      parentSummary: ""
    })
    allTasks = next

    quickTitle.text = ""
    newDueDate = ""
    newDueTime = ""
    newLabels = []
    quickDatePickerOpen = false
    quickIgnoredTokens = []
    runMutation(["/usr/bin/python3", root.bridgePath, "add", col, title, pri, lbls.join(","), due, dueTime])
  }

  function openEditor(taskObj) {
    quickAddOpen = false
    quickDatePickerOpen = false
    editingTask = taskObj
    editTitleField.text = taskObj.summary || ""
    editDescField.text = taskObj.description || ""
    editPriority = taskObj.priority || "p4"
    editDueDate = taskObj.dueDate || ""
    editDueTime = taskObj.dueTime || ""
    editLabels = (taskObj.labels || []).slice()
    editDatePickerOpen = false
    editIgnoredTokens = []
    editDatePicker.syncViewToSelected()
    Qt.callLater(function() {
      editTitleField.forceActiveFocus()
      editTitleField.cursorPosition = editTitleField.text.length
    })
  }

  function closeEditor() {
    editingTask = null
    editDatePickerOpen = false
    editIgnoredTokens = []
    Qt.callLater(function() { searchField.forceActiveFocus() })
  }

  function saveEdit() {
    if (!editingTask) return
    var parsed = editNlp
    var title = parsed.cleanTitle || editTitleField.text.trim()
    if (!title) return
    var col = editingTask.collection
    var uid = editingTask.uid
    var due = parsed.dueDate !== "" ? parsed.dueDate : editDueDate
    var dueTime = parsed.dueTime !== "" ? parsed.dueTime : editDueTime
    if (dueTime && !due) due = root.todayStr
    if (!due) dueTime = ""
    var pri = parsed.priority !== "" ? parsed.priority : editPriority
    var lbls = mergeUnique(editLabels, parsed.labels)
    var desc = editDescField.text

    // Optimistic local update
    var next = []
    for (var i = 0; i < allTasks.length; i++) {
      var t = Object.assign({}, allTasks[i])
      if (t.uid === uid && t.collection === col) {
        t.summary = title
        t.description = desc
        t.priority = pri
        t.dueDate = due || null
        t.dueTime = dueTime || null
        t.overdue = !!(due && root.todayStr && due < root.todayStr)
        t.dueToday = !!(due && root.todayStr && due === root.todayStr)
        t.labels = lbls
      }
      next.push(t)
    }
    allTasks = next

    var payload = JSON.stringify({
      summary: title,
      description: desc,
      priority: pri,
      dueDate: due,
      dueTime: dueTime,
      labels: lbls
    })
    closeEditor()
    runMutation(["/usr/bin/python3", root.bridgePath, "edit", col, uid, payload])
  }

  property var pendingQueue: []
  function runMutation(cmd) {
    if (worker.running) {
      var q = pendingQueue.slice()
      q.push(cmd)
      pendingQueue = q
      return
    }
    root.loading = true
    worker.command = cmd
    worker.running = true
  }

  implicitWidth: barBtn.implicitWidth
  implicitHeight: barBtn.implicitHeight

  Component.onCompleted: {
    loadCachedThenSync()
    syncNow()
  }

  onOpenedChanged: if (opened) {
    syncNow()
    if (quickAddOpen) Qt.callLater(function() { quickTitle.forceActiveFocus() })
    else if (!editingTask) Qt.callLater(function() { searchField.forceActiveFocus() })
  } else {
    quickAddOpen = false
    quickDatePickerOpen = false
    editingTask = null
    editDatePickerOpen = false
    if (searchField) searchField.text = ""
  }

  Process {
    id: cacheLoader
    stdout: StdioCollector {
      onStreamFinished: if (text.trim().length > 0) root.applyPayload(text)
    }
  }

  Process {
    id: muteSaver
  }

  Process {
    id: sessionOpener
  }

  Process {
    id: linkOpener
  }

  Timer {
    id: agentTickTimer
    interval: 1000
    running: root.opened && root.agentTaskCount > 0
    repeat: true
    onTriggered: root.nowEpoch = Math.floor(Date.now() / 1000)
  }

  Timer {
    id: agentPollTimer
    interval: 15000
    running: root.opened && root.agentTaskCount > 0
    repeat: true
    onTriggered: root.syncNow()
  }

  IpcHandler {
    enabled: root.screenName !== "default"
    target: "olo.tasks." + root.screenName
    function open(): void {
      root.quickAddOpen = false
      root.open()
      Qt.callLater(function() { searchField.forceActiveFocus() })
    }
    function close(): void { root.close() }
    function toggle(): void {
      if (root.opened && root.quickAddOpen) {
        root.quickAddOpen = false
        Qt.callLater(function() { searchField.forceActiveFocus() })
      } else {
        root.quickAddOpen = false
        root.toggle()
        if (root.opened) Qt.callLater(function() { searchField.forceActiveFocus() })
      }
    }
    function quickAdd(): void { root.openQuickAddFromShortcut() }
    function toggleMute(): void { root.toggleMute() }
  }

  Process {
    id: worker
    stdout: StdioCollector {
      onStreamFinished: if (text.trim().length > 0) root.applyPayload(text)
    }
    onExited: {
      root.loading = false
      if (root.pendingQueue.length > 0) {
        var next = root.pendingQueue[0]
        root.pendingQueue = root.pendingQueue.slice(1)
        Qt.callLater(function() { root.runMutation(next) })
      }
    }
  }

  Timer {
    interval: Math.max(30, Number(root.setting("refreshSeconds", 120))) * 1000
    running: true
    repeat: true
    onTriggered: root.syncNow()
  }

  // Ultra-compact single-button indicator: crisp check tick hugging the count
  // with only a hairline gap, so the whole mark reads as one tight pill.
  WidgetButton {
    id: barBtn
    anchors.left: parent.left
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    width: implicitWidth
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: barContentRow.implicitWidth + Style.space(10)
    active: !root.muted && root.p1Count > 0
    dimmed: root.inboxTasks.length === 0 || root.muted
    tooltipText: "Zadania (LPM = lista · PPM = dodaj" + (root.muted ? " · wyciszone" : "") + "): "
      + root.p1Count + " pilnych (P1) · " + root.inboxTasks.length + " aktywnych"
      + (root.agentReadyCount > 0 ? (" · " + root.agentReadyCount + " wykonane przez agenta") : "")
      + (root.agentNeedsInfoCount > 0 ? (" · " + root.agentNeedsInfoCount + " czeka na info") : "")
      + (root.agentWorkingCount > 0 ? (" · " + root.agentWorkingCount + " agent pracuje") : "")

    Row {
      id: barContentRow
      anchors.centerIn: parent
      spacing: Style.space(3)

      Canvas {
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(12)
        height: Style.space(12)
        property color strokeCol: (!root.muted && root.p1Count > 0) ? root.urgent : (root.muted ? root.dim : barBtn.foreground)
        onStrokeColChanged: requestPaint()
        onPaint: {
          var ctx = getContext("2d")
          ctx.clearRect(0, 0, width, height)
          ctx.strokeStyle = strokeCol
          ctx.lineWidth = 1.85
          ctx.lineCap = "round"
          ctx.lineJoin = "round"
          ctx.beginPath()
          ctx.moveTo(1.8, 6.3)
          ctx.lineTo(4.9, 9.4)
          ctx.lineTo(10.3, 2.8)
          ctx.stroke()
        }
      }

      Text {
        id: barCountText
        visible: root.inboxTasks.length > 0
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: String(root.p1Count > 0 ? root.p1Count : root.inboxTasks.length)
        color: (!root.muted && root.p1Count > 0) ? root.urgent : (root.muted ? root.dim : barBtn.foreground)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        font.weight: root.muted ? Font.Normal : Font.DemiBold
      }
    }

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) {
        root.openQuickAddFromShortcut()
      } else {
        if (root.opened && root.quickAddOpen) root.quickAddOpen = false
        else { root.quickAddOpen = false; root.toggle() }
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: barBtn
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(450))
    contentHeight: panel.fittedContentHeight(
      root.quickAddOpen
        ? (headerCol.implicitHeight + Style.space(20))
        : (headerCol.implicitHeight + Math.min(Style.space(520), Math.max(Style.space(170), listCol.implicitHeight + Style.space(16))) + Style.space(28)),
      panel.screenH > 0 ? panel.screenH * 0.85 : Style.space(680)
    )

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: {
        if (root.editingTask) root.closeEditor()
        else if (root.quickAddOpen) root.closeQuickAdd()
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (quickTitle.activeFocus || editTitleField.activeFocus || editDescField.activeFocus || searchField.activeFocus) return
        if (t === "r" || t === "R") root.syncNow()
        else if (t === "m" || t === "M") root.toggleMute()
        else if (t === "u" || t === "U") {
          if (root.lastJustCompleted) root.undoCompleteTask(root.lastJustCompleted)
          else if (root.completedTasks.length > 0) root.undoCompleteTask(root.completedTasks[0])
        } else if (t === "n" || t === "N" || t === "+") {
          root.openQuickAdd()
        }
      }

      Column {
        id: headerCol
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Style.space(8)

        PanelHero {
          width: parent.width
          title: root.quickAddOpen ? "Nowe zadanie" : "Zadania"
          iconComponent: Component {
            Item {
              width: Style.font.display
              height: Style.font.display
              Canvas {
                anchors.centerIn: parent
                width: Style.space(15)
                height: Style.space(15)
                property color strokeCol: root.p1Count > 0 && !root.muted ? root.urgent : root.foreground
                onStrokeColChanged: requestPaint()
                onPaint: {
                  var ctx = getContext("2d")
                  ctx.clearRect(0, 0, width, height)
                  ctx.strokeStyle = strokeCol
                  ctx.lineWidth = 1.9
                  ctx.lineCap = "round"
                  ctx.lineJoin = "round"
                  ctx.beginPath()
                  ctx.moveTo(2.2, 7.9)
                  ctx.lineTo(6.1, 11.8)
                  ctx.lineTo(13.0, 3.4)
                  ctx.stroke()
                }
              }
            }
          }
          meta: root.quickAddOpen
            ? (root.effectiveNewDue !== ""
                ? ("Termin: " + Nlp.humanDateLabel(root.effectiveNewDue, root.todayStr, root.effectiveNewTime))
                : "Wpisz np. jut o 18 p1 #dom")
            : (root.loading ? "Synchronizacja…" : (root.p1Count + " pilnych · " + root.filteredTasks.length + " widocznych" + (root.updatedAt ? " · " + root.updatedAt : "")))
          foreground: root.foreground
          fontFamily: root.fontFamily
          trailingControl: Component {
            Row {
              spacing: Style.space(6)
              PanelActionButton {
                iconText: root.quickAddOpen ? "≡" : "+"
                foreground: root.quickAddOpen ? root.urgent : root.foreground
                fontFamily: root.fontFamily
                tooltipText: root.quickAddOpen ? "Pokaż wszystkie zadania" : "Dodaj zadanie (N / PPM)"
                onClicked: {
                  if (root.quickAddOpen) root.closeQuickAdd()
                  else root.openQuickAdd()
                }
              }
              PanelActionButton {
                iconText: root.muted ? "󰓵" : "󰓴"
                foreground: root.muted ? root.dim : root.foreground
                fontFamily: root.fontFamily
                tooltipText: root.muted ? "Włącz czerwony alert na pasku (M)" : "Wycisz czerwony alert na pasku (M)"
                onClicked: root.toggleMute()
              }
              PanelActionButton {
                iconText: "↻"
                foreground: root.foreground
                fontFamily: root.fontFamily
                tooltipText: "Odśwież z Radicale (R)"
                onClicked: root.syncNow()
              }
            }
          }
        }

        // Instant Search & Filter bar (auto-focused on Super+Alt+T / LPM)
        Rectangle {
          visible: !root.quickAddOpen && root.editingTask === null && root.scopeFilter !== "done"
          width: parent.width
          height: Style.space(29)
          radius: height / 2
          color: searchField.activeFocus ? root.withAlpha(root.foreground, 0.10) : root.withAlpha(root.foreground, 0.06)
          border.width: 1
          border.color: searchField.activeFocus ? Color.accent : root.borderCol

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(6)
            spacing: Style.space(4)

            Text {
              text: "⌕"
              color: searchField.activeFocus ? root.foreground : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body + 1
            }

            TextField {
              id: searchField
              Layout.fillWidth: true
              placeholderText: "Szukaj… (np. erasmus, #studia, p1)"
              placeholderTextColor: root.dim
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              background: null
              leftPadding: Style.space(2)
              rightPadding: Style.space(2)
              topPadding: 0
              bottomPadding: 0
              selectByMouse: true
              Keys.onEscapePressed: {
                if (text.length > 0) text = ""
                else root.close()
              }
              Keys.onPressed: function(ev) {
                if (ev.modifiers & Qt.ControlModifier) {
                  if (ev.key === Qt.Key_N) { ev.accepted = true; root.openQuickAdd() }
                  else if (ev.key === Qt.Key_R) { ev.accepted = true; root.syncNow() }
                  else if (ev.key === Qt.Key_M) { ev.accepted = true; root.toggleMute() }
                  else if (ev.key === Qt.Key_U) {
                    ev.accepted = true
                    if (root.lastJustCompleted) root.undoCompleteTask(root.lastJustCompleted)
                    else if (root.completedTasks.length > 0) root.undoCompleteTask(root.completedTasks[0])
                  }
                }
              }
            }

            Rectangle {
              visible: searchField.text.length > 0
              width: Style.space(18)
              height: Style.space(18)
              radius: height / 2
              color: clrSrchArea.containsMouse ? root.withAlpha(root.foreground, 0.16) : "transparent"
              Text {
                anchors.centerIn: parent
                text: "×"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.weight: Font.Bold
              }
              MouseArea {
                id: clrSrchArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { searchField.text = ""; searchField.forceActiveFocus() }
              }
            }
          }
        }

        // Instant Undo banner right after checking off a task
        Rectangle {
          visible: !root.quickAddOpen && root.lastJustCompleted !== null && root.scopeFilter !== "done"
          width: parent.width
          height: Style.space(28)
          radius: Style.space(6)
          color: root.withAlpha(root.foreground, 0.12)
          border.width: 1
          border.color: root.borderCol

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(6)
            spacing: Style.space(6)

            Text {
              Layout.fillWidth: true
              text: "✓ " + (root.lastJustCompleted ? root.lastJustCompleted.summary : "")
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Rectangle {
              width: undoTxt.implicitWidth + Style.space(12)
              height: Style.space(20)
              radius: Style.space(4)
              color: root.withAlpha(root.urgent, 0.22)
              border.width: 1
              border.color: root.urgent
              Text {
                id: undoTxt
                anchors.centerIn: parent
                text: "Cofnij"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption - 1
                font.weight: Font.DemiBold
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.lastJustCompleted) root.undoCompleteTask(root.lastJustCompleted)
              }
            }
          }
        }

        // =================== QUICK ADD BOX (NLP + Highlight + Date Picker) ===================
        Rectangle {
          visible: root.quickAddOpen
          width: parent.width
          implicitHeight: quickAddInner.implicitHeight + Style.space(14)
          radius: Style.space(8)
          color: root.subtleBg
          border.width: 1
          border.color: root.borderCol

          Column {
            id: quickAddInner
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(7)
            spacing: Style.space(6)

            NlpTitleField {
              id: quickTitle
              width: parent.width
              nlpTokens: root.quickNlp.tokens
              foreground: root.foreground
              urgent: root.urgent
              borderCol: root.borderCol
              fontFamily: root.fontFamily
              placeholderText: "np. Wysłać wniosek jut o 14:30 p1 #erasmus  (Enter = dodaj)"
              onTextEdited: if (text.trim().length === 0) root.quickIgnoredTokens = []
              onTokenDismissed: function(tok) { root.quickIgnoredTokens = root.addUnique(root.quickIgnoredTokens, tok) }
              Keys.onReturnPressed: root.submitQuickAdd()
              Keys.onEscapePressed: root.closeQuickAdd()
            }

            // Live NLP parsed chips preview
            Flow {
              visible: root.quickNlp.tokens.length > 0
              width: parent.width
              spacing: Style.space(4)

              Rectangle {
                visible: root.quickNlp.dueDate !== ""
                width: qnDueTxt.implicitWidth + Style.space(12)
                height: Style.space(19)
                radius: Style.space(4)
                color: root.withAlpha(root.urgent, 0.20)
                border.width: 1
                border.color: root.withAlpha(root.urgent, 0.65)
                Text {
                  id: qnDueTxt
                  anchors.centerIn: parent
                  text: "📅 " + root.quickNlp.dueHuman + " (" + root.quickNlp.dueDate + (root.quickNlp.dueTime ? (" " + root.quickNlp.dueTime) : "") + ") ×"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption - 2
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.quickIgnoredTokens = root.dismissAllDateTokens(root.quickNlp, root.quickIgnoredTokens)
                }
              }

              Rectangle {
                visible: root.quickNlp.priority !== ""
                width: qnPriTxt.implicitWidth + Style.space(10)
                height: Style.space(19)
                radius: Style.space(4)
                color: root.withAlpha(root.priorityColor(root.quickNlp.priority), 0.22)
                border.width: 1
                border.color: root.priorityColor(root.quickNlp.priority)
                Text {
                  id: qnPriTxt
                  anchors.centerIn: parent
                  text: "⚑ " + root.quickNlp.priority.toUpperCase()
                  color: root.priorityColor(root.quickNlp.priority)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption - 2
                  font.weight: Font.DemiBold
                }
              }

              Repeater {
                model: root.quickNlp.labels
                Rectangle {
                  required property string modelData
                  width: qnLblTxt.implicitWidth + Style.space(10)
                  height: Style.space(19)
                  radius: Style.space(4)
                  color: root.withAlpha(Qt.color("#a78bfa"), 0.22)
                  border.width: 1
                  border.color: Qt.color("#a78bfa")
                  Text {
                    id: qnLblTxt
                    anchors.centerIn: parent
                    text: "#" + modelData
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption - 2
                  }
                }
              }
            }

            // Priority + Date Picker toggle + Submit
            RowLayout {
              width: parent.width
              spacing: Style.space(5)

              Row {
                spacing: Style.space(4)
                Repeater {
                  model: ["p1", "p2", "p3", "p4"]
                  Rectangle {
                    required property string modelData
                    readonly property bool active: root.effectiveNewPri === modelData
                    width: pLbl.implicitWidth + Style.space(10)
                    height: Style.space(22)
                    radius: Style.space(5)
                    color: active ? root.withAlpha(root.priorityColor(modelData), 0.25) : "transparent"
                    border.width: 1
                    border.color: active ? root.priorityColor(modelData) : root.borderCol
                    Text {
                      id: pLbl
                      anchors.centerIn: parent
                      text: modelData.toUpperCase()
                      color: active ? root.priorityColor(modelData) : root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption - 1
                      font.weight: Font.DemiBold
                    }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.newPriority = modelData
                    }
                  }
                }
              }

              // Date Picker button
              Rectangle {
                width: qDateBtnTxt.implicitWidth + Style.space(12)
                height: Style.space(22)
                radius: Style.space(5)
                color: (root.quickDatePickerOpen || root.effectiveNewDue !== "")
                  ? root.withAlpha(root.urgent, 0.20)
                  : "transparent"
                border.width: 1
                border.color: (root.quickDatePickerOpen || root.effectiveNewDue !== "")
                  ? root.urgent
                  : root.borderCol
                Text {
                  id: qDateBtnTxt
                  anchors.centerIn: parent
                  text: root.effectiveNewDue !== ""
                    ? ("📅 " + Nlp.humanDateLabel(root.effectiveNewDue, root.todayStr, root.effectiveNewTime))
                    : "📅 Termin"
                  color: root.effectiveNewDue !== "" ? root.foreground : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption - 1
                  font.weight: root.effectiveNewDue !== "" ? Font.DemiBold : Font.Normal
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.quickDatePickerOpen = !root.quickDatePickerOpen
                    if (root.quickDatePickerOpen) quickDatePicker.syncViewToSelected()
                  }
                }
              }

              Item { Layout.fillWidth: true }

              Rectangle {
                width: addBtnTxt.implicitWidth + Style.space(16)
                height: Style.space(22)
                radius: Style.space(5)
                color: root.withAlpha(root.foreground, 0.18)
                Text {
                  id: addBtnTxt
                  anchors.centerIn: parent
                  text: "Dodaj"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.weight: Font.DemiBold
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.submitQuickAdd()
                }
              }
            }

            // Interactive Calendar Date + Time Picker for Quick Add
            DatePickerCard {
              id: quickDatePicker
              visible: root.quickDatePickerOpen
              width: parent.width
              selectedDate: root.effectiveNewDue
              selectedTime: root.effectiveNewTime
              todayStr: root.todayStr
              foreground: root.foreground
              urgent: root.urgent
              dim: root.dim
              borderCol: root.borderCol
              fontFamily: root.fontFamily
              onDatePicked: function(isoDate) {
                root.newDueDate = isoDate
                if (isoDate === "") {
                  root.newDueTime = ""
                  root.quickIgnoredTokens = root.dismissAllDateTokens(root.quickNlp, root.quickIgnoredTokens)
                }
              }
              onTimePicked: function(hhmm) {
                root.newDueTime = hhmm
              }
              onDoneClicked: root.quickDatePickerOpen = false
            }

            // Multi-select labels for Quick Add
            Flow {
              width: parent.width
              spacing: Style.space(4)
              Repeater {
                model: root.knownLabels
                Rectangle {
                  required property string modelData
                  readonly property bool active: root.newLabels.indexOf(modelData) !== -1 || root.quickNlp.labels.indexOf(modelData) !== -1
                  width: nlTxt.implicitWidth + Style.space(10)
                  height: Style.space(20)
                  radius: Style.space(4)
                  color: active ? root.withAlpha(root.foreground, 0.22) : "transparent"
                  border.width: 1
                  border.color: active ? root.foreground : root.borderCol
                  Text {
                    id: nlTxt
                    anchors.centerIn: parent
                    text: "#" + modelData
                    color: active ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption - 1
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.newLabels = root.toggleInArray(root.newLabels, modelData)
                  }
                }
              }
            }
          }
        }

        // Day schedule preview in Quick Add mode (ONLY tasks for the chosen day!)
        Rectangle {
          visible: root.quickAddOpen && root.effectiveNewDue !== ""
          width: parent.width
          implicitHeight: dayPrevCol.implicitHeight + Style.space(14)
          radius: Style.space(8)
          color: root.withAlpha(root.foreground, 0.05)
          border.width: 1
          border.color: root.borderCol

          Column {
            id: dayPrevCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(7)
            spacing: Style.space(4)

            RowLayout {
              width: parent.width
              Text {
                Layout.fillWidth: true
                text: "Na " + Nlp.humanDateLabel(root.effectiveNewDue, root.todayStr) + " (" + root.effectiveNewDue + ")"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.weight: Font.DemiBold
              }
              Text {
                text: String(root.quickAddDayTasks.length)
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.weight: Font.DemiBold
              }
            }

            Text {
              visible: root.quickAddDayTasks.length === 0
              width: parent.width
              text: "Wolny dzień — brak zaplanowanych zadań."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Flickable {
              visible: root.quickAddDayTasks.length > 0
              width: parent.width
              height: Math.min(Style.space(180), dayItemsCol.implicitHeight)
              contentWidth: width
              contentHeight: dayItemsCol.implicitHeight
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

              Column {
                id: dayItemsCol
                width: parent.width
                spacing: Style.space(3)

                Repeater {
                  model: root.quickAddDayTasks
                  Rectangle {
                    required property var modelData
                    width: dayItemsCol.width
                    implicitHeight: dRow.implicitHeight + Style.space(8)
                    radius: Style.space(5)
                    color: root.subtleBg

                    RowLayout {
                      id: dRow
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.top: parent.top
                      anchors.margins: Style.space(4)
                      spacing: Style.space(6)

                      Rectangle {
                        width: Style.space(7)
                        height: Style.space(7)
                        radius: Style.space(4)
                        color: root.priorityColor(modelData.priority)
                      }

                      Text {
                        visible: !!(modelData.dueTime)
                        text: modelData.dueTime || ""
                        color: Qt.color("#14b8a6")
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption - 1
                        font.weight: Font.DemiBold
                      }

                      Text {
                        Layout.fillWidth: true
                        text: modelData.summary
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // =================== RIGHT-CLICK (PPM) EDIT TASK PANEL ===================
        Rectangle {
          visible: root.editingTask !== null
          width: parent.width
          implicitHeight: editInner.implicitHeight + Style.space(14)
          radius: Style.space(8)
          color: root.withAlpha(root.foreground, 0.11)
          border.width: 1.5
          border.color: root.urgent

          Column {
            id: editInner
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(8)
            spacing: Style.space(6)

            RowLayout {
              width: parent.width
              Text {
                Layout.fillWidth: true
                text: "✎ Edycja zadania"
                color: root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.weight: Font.Bold
              }
              Text {
                text: "Enter = zapisz · Esc = anuluj"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption - 2
              }
            }

            NlpTitleField {
              id: editTitleField
              width: parent.width
              nlpTokens: root.editNlp.tokens
              foreground: root.foreground
              urgent: root.urgent
              borderCol: root.borderCol
              fontFamily: root.fontFamily
              placeholderText: "Tytuł zadania (możesz dopisać np. jut 14:30, p1, #tag)"
              onTokenDismissed: function(tok) { root.editIgnoredTokens = root.addUnique(root.editIgnoredTokens, tok) }
              Keys.onReturnPressed: root.saveEdit()
              Keys.onEscapePressed: root.closeEditor()
            }

            // Live NLP preview while editing
            Flow {
              visible: root.editNlp.tokens.length > 0
              width: parent.width
              spacing: Style.space(4)

              Rectangle {
                visible: root.editNlp.dueDate !== ""
                width: enDueTxt.implicitWidth + Style.space(12)
                height: Style.space(19)
                radius: Style.space(4)
                color: root.withAlpha(root.urgent, 0.20)
                border.width: 1
                border.color: root.withAlpha(root.urgent, 0.65)
                Text {
                  id: enDueTxt
                  anchors.centerIn: parent
                  text: "📅 " + root.editNlp.dueHuman + " (" + root.editNlp.dueDate + (root.editNlp.dueTime ? (" " + root.editNlp.dueTime) : "") + ") ×"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption - 2
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.editIgnoredTokens = root.dismissAllDateTokens(root.editNlp, root.editIgnoredTokens)
                }
              }

              Rectangle {
                visible: root.editNlp.priority !== ""
                width: enPriTxt.implicitWidth + Style.space(10)
                height: Style.space(19)
                radius: Style.space(4)
                color: root.withAlpha(root.priorityColor(root.editNlp.priority), 0.22)
                border.width: 1
                border.color: root.priorityColor(root.editNlp.priority)
                Text {
                  id: enPriTxt
                  anchors.centerIn: parent
                  text: "⚑ " + root.editNlp.priority.toUpperCase()
                  color: root.priorityColor(root.editNlp.priority)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption - 2
                  font.weight: Font.DemiBold
                }
              }

              Repeater {
                model: root.editNlp.labels
                Rectangle {
                  required property string modelData
                  width: enLblTxt.implicitWidth + Style.space(10)
                  height: Style.space(19)
                  radius: Style.space(4)
                  color: root.withAlpha(Qt.color("#a78bfa"), 0.22)
                  border.width: 1
                  border.color: Qt.color("#a78bfa")
                  Text {
                    id: enLblTxt
                    anchors.centerIn: parent
                    text: "#" + modelData
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption - 2
                  }
                }
              }
            }

            // Description TextArea
            Rectangle {
              width: parent.width
              height: Math.min(Style.space(84), Math.max(Style.space(44), editDescField.contentHeight + Style.space(12)))
              radius: Style.space(5)
              color: root.withAlpha(root.foreground, 0.06)
              border.width: 1
              border.color: editDescField.activeFocus ? root.urgent : root.borderCol
              clip: true

              Flickable {
                anchors.fill: parent
                contentWidth: width
                contentHeight: editDescField.contentHeight + Style.space(10)
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                TextArea {
                  id: editDescField
                  width: parent.width
                  placeholderText: "Opis / notatki… (Ctrl+Enter = zapisz)"
                  placeholderTextColor: root.dim
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: TextArea.Wrap
                  selectByMouse: true
                  background: null
                  padding: Style.space(6)
                  Keys.onEscapePressed: root.closeEditor()
                  Keys.onReturnPressed: function(ev) {
                    if (ev.modifiers & Qt.ControlModifier) {
                      ev.accepted = true
                      root.saveEdit()
                    } else {
                      ev.accepted = false
                    }
                  }
                }
              }
            }

            // Priority + Date Picker toggle
            RowLayout {
              width: parent.width
              spacing: Style.space(5)

              Row {
                spacing: Style.space(4)
                Repeater {
                  model: ["p1", "p2", "p3", "p4"]
                  Rectangle {
                    required property string modelData
                    readonly property bool active: root.effectiveEditPri === modelData
                    width: epLbl.implicitWidth + Style.space(10)
                    height: Style.space(22)
                    radius: Style.space(5)
                    color: active ? root.withAlpha(root.priorityColor(modelData), 0.26) : "transparent"
                    border.width: 1
                    border.color: active ? root.priorityColor(modelData) : root.borderCol
                    Text {
                      id: epLbl
                      anchors.centerIn: parent
                      text: modelData.toUpperCase()
                      color: active ? root.priorityColor(modelData) : root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption - 1
                      font.weight: Font.DemiBold
                    }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.editPriority = modelData
                    }
                  }
                }
              }

              Rectangle {
                width: eDateBtnTxt.implicitWidth + Style.space(12)
                height: Style.space(22)
                radius: Style.space(5)
                color: (root.editDatePickerOpen || root.effectiveEditDue !== "")
                  ? root.withAlpha(root.urgent, 0.20)
                  : "transparent"
                border.width: 1
                border.color: (root.editDatePickerOpen || root.effectiveEditDue !== "")
                  ? root.urgent
                  : root.borderCol
                Text {
                  id: eDateBtnTxt
                  anchors.centerIn: parent
                  text: root.effectiveEditDue !== ""
                    ? ("📅 " + Nlp.humanDateLabel(root.effectiveEditDue, root.todayStr, root.effectiveEditTime))
                    : "📅 Brak terminu"
                  color: root.effectiveEditDue !== "" ? root.foreground : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption - 1
                  font.weight: root.effectiveEditDue !== "" ? Font.DemiBold : Font.Normal
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.editDatePickerOpen = !root.editDatePickerOpen
                    if (root.editDatePickerOpen) editDatePicker.syncViewToSelected()
                  }
                }
              }

              Item { Layout.fillWidth: true }
            }

            // Interactive Calendar Date + Time Picker for Edit
            DatePickerCard {
              id: editDatePicker
              visible: root.editDatePickerOpen
              width: parent.width
              selectedDate: root.effectiveEditDue
              selectedTime: root.effectiveEditTime
              todayStr: root.todayStr
              foreground: root.foreground
              urgent: root.urgent
              dim: root.dim
              borderCol: root.borderCol
              fontFamily: root.fontFamily
              onDatePicked: function(isoDate) {
                root.editDueDate = isoDate
                if (isoDate === "") {
                  root.editDueTime = ""
                  root.editIgnoredTokens = root.dismissAllDateTokens(root.editNlp, root.editIgnoredTokens)
                }
              }
              onTimePicked: function(hhmm) {
                root.editDueTime = hhmm
              }
              onDoneClicked: root.editDatePickerOpen = false
            }

            // Multi-select labels for Edit
            Flow {
              width: parent.width
              spacing: Style.space(4)
              Repeater {
                model: root.editorLabelChoices
                Rectangle {
                  required property string modelData
                  readonly property bool active: root.editLabels.indexOf(modelData) !== -1 || root.editNlp.labels.indexOf(modelData) !== -1
                  width: elTxt.implicitWidth + Style.space(10)
                  height: Style.space(20)
                  radius: Style.space(4)
                  color: active ? root.withAlpha(root.foreground, 0.22) : "transparent"
                  border.width: 1
                  border.color: active ? root.foreground : root.borderCol
                  Text {
                    id: elTxt
                    anchors.centerIn: parent
                    text: "#" + modelData
                    color: active ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption - 1
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.editLabels = root.toggleInArray(root.editLabels, modelData)
                  }
                }
              }
            }

            // Action buttons (Save / Cancel / Complete)
            RowLayout {
              width: parent.width
              spacing: Style.space(6)

              Rectangle {
                width: eDoneTxt.implicitWidth + Style.space(12)
                height: Style.space(23)
                radius: Style.space(5)
                color: "transparent"
                border.width: 1
                border.color: root.borderCol
                Text {
                  id: eDoneTxt
                  anchors.centerIn: parent
                  text: "✓ Ukończ"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption - 1
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: if (root.editingTask) root.completeTask(root.editingTask)
                }
              }

              Item { Layout.fillWidth: true }

              Rectangle {
                width: eCancelTxt.implicitWidth + Style.space(14)
                height: Style.space(23)
                radius: Style.space(5)
                color: "transparent"
                border.width: 1
                border.color: root.borderCol
                Text {
                  id: eCancelTxt
                  anchors.centerIn: parent
                  text: "Anuluj"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.closeEditor()
                }
              }

              Rectangle {
                width: eSaveTxt.implicitWidth + Style.space(16)
                height: Style.space(23)
                radius: Style.space(5)
                color: root.withAlpha(root.urgent, 0.28)
                border.width: 1
                border.color: root.urgent
                Text {
                  id: eSaveTxt
                  anchors.centerIn: parent
                  text: "Zapisz"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.weight: Font.DemiBold
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.saveEdit()
                }
              }
            }
          }
        }

        // Scope filter pills
        Flow {
          visible: !root.quickAddOpen
          width: parent.width
          spacing: Style.space(6)
          Repeater {
            model: [
              { id: "inbox", label: "Inbox" },
              { id: "due", label: "Z datą" },
              { id: "nodate", label: "Bez daty" },
              { id: "opportunities", label: "Opportunities" }
            ]
            Rectangle {
              id: scPill
              required property var modelData
              readonly property bool sel: root.scopeFilter === modelData.id
              width: scTxt.implicitWidth + Style.space(16)
              height: Style.space(24)
              radius: height / 2
              color: scPill.sel ? root.withAlpha(root.foreground, 0.22)
                : (scArea.containsMouse ? root.withAlpha(root.foreground, 0.08) : "transparent")
              border.width: 1
              border.color: scPill.sel ? root.withAlpha(root.foreground, 0.55) : root.borderCol
              Text {
                id: scTxt
                anchors.centerIn: parent
                text: scPill.modelData.label
                color: scPill.sel ? root.foreground : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.weight: scPill.sel ? Font.DemiBold : Font.Normal
              }
              MouseArea {
                id: scArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.scopeFilter = modelData.id
                  root.selectedLabels = []
                }
              }
            }
          }

          Rectangle {
            id: agScPill
            visible: root.agentTaskCount > 0
            readonly property bool sel: root.scopeFilter === "agent"
            width: agScTxt.implicitWidth + Style.space(14)
            height: Style.space(24)
            radius: height / 2
            color: agScPill.sel ? root.withAlpha(Qt.color("#14b8a6"), 0.26)
              : (agScArea.containsMouse ? root.withAlpha(Qt.color("#14b8a6"), 0.14) : root.withAlpha(Qt.color("#14b8a6"), 0.08))
            border.width: 1
            border.color: agScPill.sel ? Qt.color("#14b8a6") : root.withAlpha(Qt.color("#14b8a6"), 0.45)
            Text {
              id: agScTxt
              anchors.centerIn: parent
              text: "⊙ Agent (" + root.agentTaskCount + ")"
              color: agScPill.sel ? root.foreground : Qt.color("#14b8a6")
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.weight: Font.DemiBold
            }
            MouseArea {
              id: agScArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.scopeFilter = (root.scopeFilter === "agent" ? "inbox" : "agent")
                root.selectedLabels = []
              }
            }
          }

          Rectangle {
            visible: root.scopeFilter !== "opportunities" && root.scopeFilter !== "done" && root.scopeFilter !== "agent"
            width: sdTxt.implicitWidth + Style.space(14)
            height: Style.space(24)
            radius: height / 2
            color: root.showSomeday ? root.withAlpha(root.foreground, 0.22)
              : (sdArea.containsMouse ? root.withAlpha(root.foreground, 0.08) : "transparent")
            border.width: 1
            border.color: root.showSomeday ? root.withAlpha(root.foreground, 0.55) : root.borderCol
            Text {
              id: sdTxt
              anchors.centerIn: parent
              text: "+someday"
              color: root.showSomeday ? root.foreground : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
            MouseArea {
              id: sdArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.showSomeday = !root.showSomeday
            }
          }

          Rectangle {
            width: dnTxt.implicitWidth + Style.space(14)
            height: Style.space(24)
            radius: height / 2
            color: root.scopeFilter === "done" ? root.withAlpha(root.foreground, 0.22)
              : (dnArea.containsMouse ? root.withAlpha(root.foreground, 0.08) : "transparent")
            border.width: 1
            border.color: root.scopeFilter === "done" ? root.withAlpha(root.foreground, 0.55) : root.borderCol
            Text {
              id: dnTxt
              anchors.centerIn: parent
              text: "Cofnij (" + root.completedTasks.length + ")"
              color: root.scopeFilter === "done" ? root.foreground : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.weight: root.scopeFilter === "done" ? Font.DemiBold : Font.Normal
            }
            MouseArea {
              id: dnArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.scopeFilter = (root.scopeFilter === "done" ? "inbox" : "done")
            }
          }
        }

        // Live Agent Drain status & countdown strip (visible whenever any agent task exists)
        Rectangle {
          id: drainBanner
          readonly property bool isRunning: !!(root.agentMeta && root.agentMeta.hasRunning)
          readonly property bool isQueued: !!(root.agentMeta && root.agentMeta.hasQueued)
          readonly property string activeSid: (root.agentMeta && root.agentMeta.activeSessionId) ? String(root.agentMeta.activeSessionId) : ""
          readonly property int activeSteps: Number(root.agentMeta && root.agentMeta.activeSteps ? root.agentMeta.activeSteps : 0)
          readonly property string activeModel: (root.agentMeta && root.agentMeta.activeModel) ? String(root.agentMeta.activeModel) : ""
          visible: !root.quickAddOpen && root.agentTaskCount > 0
          width: parent.width
          height: drainRow.implicitHeight + Style.space(10)
          radius: Style.space(7)
          color: drainBanner.isRunning
            ? root.withAlpha(Qt.color("#14b8a6"), 0.14)
            : root.withAlpha(root.foreground, 0.06)
          border.width: 1
          border.color: drainBanner.isRunning
            ? root.withAlpha(Qt.color("#14b8a6"), 0.45)
            : root.borderCol

          RowLayout {
            id: drainRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            spacing: Style.space(6)

            Rectangle {
              width: Style.space(7)
              height: Style.space(7)
              radius: width / 2
              color: drainBanner.isRunning ? Qt.color("#14b8a6") : (drainBanner.isQueued ? Qt.color("#f59e0b") : root.dim)
            }

            Text {
              Layout.fillWidth: true
              elide: Text.ElideRight
              text: {
                var cd = root.formatCountdown(root.nextDrainSec)
                if (drainBanner.isRunning) {
                  var detail = drainBanner.activeSteps > 0 ? (" · " + drainBanner.activeSteps + " kroków") : ""
                  if (drainBanner.activeModel !== "") detail += " · " + drainBanner.activeModel
                  return "Agent pracuje" + detail
                }
                if (drainBanner.isQueued) {
                  return "W kolejce · następny drain za " + cd
                }
                return "Następny drain za " + cd + " · pytania → Telegram"
              }
              color: drainBanner.isRunning ? Qt.color("#14b8a6") : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption - 1
              font.weight: drainBanner.isRunning ? Font.DemiBold : Font.Normal
            }

            Rectangle {
              id: bannerOpenBtn
              visible: drainBanner.activeSid !== ""
              width: bannerOpenTxt.implicitWidth + Style.space(10)
              height: Style.space(20)
              radius: Style.space(5)
              color: bannerOpenArea.containsMouse ? root.withAlpha(Qt.color("#14b8a6"), 0.28) : root.withAlpha(Qt.color("#14b8a6"), 0.16)
              border.width: 1
              border.color: root.withAlpha(Qt.color("#14b8a6"), 0.55)
              Text {
                id: bannerOpenTxt
                anchors.centerIn: parent
                text: "Sesja ↗"
                color: Qt.color("#14b8a6")
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption - 1
                font.weight: Font.DemiBold
              }
              MouseArea {
                id: bannerOpenArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openAgentSession(drainBanner.activeSid)
              }
            }

            Rectangle {
              id: drainNowBtn
              visible: !drainBanner.isRunning && drainBanner.isQueued
              width: drainNowTxt.implicitWidth + Style.space(10)
              height: Style.space(20)
              radius: Style.space(5)
              color: drainNowArea.containsMouse ? root.withAlpha(Qt.color("#f59e0b"), 0.28) : root.withAlpha(Qt.color("#f59e0b"), 0.15)
              border.width: 1
              border.color: root.withAlpha(Qt.color("#f59e0b"), 0.55)
              Text {
                id: drainNowTxt
                anchors.centerIn: parent
                text: "⚡ Teraz"
                color: Qt.color("#f59e0b")
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption - 1
                font.weight: Font.DemiBold
              }
              MouseArea {
                id: drainNowArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.triggerDrainNow()
              }
            }
          }
        }

        // Multi-label filter pills (Click = single, Ctrl+Click = combine multiple!)
        Flow {
          visible: !root.quickAddOpen && root.availableLabels.length > 0 && root.scopeFilter !== "done"
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: root.availableLabels
            Rectangle {
              required property string modelData
              readonly property bool selected: root.selectedLabels.indexOf(modelData) !== -1
              width: lfTxt.implicitWidth + Style.space(10)
              height: Style.space(21)
              radius: Style.space(5)
              color: selected ? root.withAlpha(root.urgent, 0.24) : root.subtleBg
              border.width: 1
              border.color: selected ? root.urgent : "transparent"
              Text {
                id: lfTxt
                anchors.centerIn: parent
                text: "#" + modelData
                color: selected ? root.foreground : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption - 1
                font.weight: selected ? Font.DemiBold : Font.Normal
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: function(mouse) {
                  var isMulti = (mouse.modifiers & Qt.ControlModifier) || (mouse.modifiers & Qt.ShiftModifier)
                  root.clickFilterLabel(modelData, isMulti)
                }
              }
            }
          }

          // Mode toggle (LUB / I) + clear when multiple labels are active
          Rectangle {
            visible: root.selectedLabels.length > 1
            width: modeTxt.implicitWidth + Style.space(10)
            height: Style.space(21)
            radius: Style.space(5)
            color: root.withAlpha(root.foreground, 0.16)
            border.width: 1
            border.color: root.borderCol
            Text {
              id: modeTxt
              anchors.centerIn: parent
              text: root.labelMatchMode === "or" ? "LUB" : "I"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption - 2
              font.weight: Font.Bold
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.labelMatchMode = (root.labelMatchMode === "or" ? "and" : "or")
            }
          }

          Rectangle {
            visible: root.selectedLabels.length > 0
            width: clrTxt.implicitWidth + Style.space(10)
            height: Style.space(21)
            radius: Style.space(5)
            color: "transparent"
            border.width: 1
            border.color: root.borderCol
            Text {
              id: clrTxt
              anchors.centerIn: parent
              text: "×"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption - 1
              font.weight: Font.Bold
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.selectedLabels = []
            }
          }
        }

        Text {
          visible: root.errorText !== ""
          width: parent.width
          text: "Błąd: " + root.errorText
          color: root.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
        }
      }

      // Main scrollable area (hidden in focused Quick Add mode)
      Flickable {
        id: listView
        visible: !root.quickAddOpen
        anchors.top: headerCol.bottom
        anchors.topMargin: Style.space(10)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        contentWidth: width
        contentHeight: listCol.implicitHeight + Style.space(8)
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick

        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: listCol
          width: listView.width
          spacing: Style.space(10)

          // Completed / Undo list synced from Radicale
          Column {
            visible: root.scopeFilter === "done"
            width: parent.width
            spacing: Style.space(5)

            Text {
              visible: root.completedTasks.length === 0
              width: parent.width
              text: "Brak ukończonych zadań do przywrócenia."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
              topPadding: Style.space(16)
            }

            Repeater {
              model: root.completedTasks
              Rectangle {
                required property var modelData
                width: listCol.width
                implicitHeight: doneRow.implicitHeight + Style.space(10)
                radius: Style.space(6)
                color: root.subtleBg

                RowLayout {
                  id: doneRow
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(6)
                  spacing: Style.space(8)

                  Text {
                    Layout.fillWidth: true
                    text: modelData.summary
                    textFormat: Text.PlainText
                    font.strikeout: true
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.Wrap
                  }

                  Rectangle {
                    width: rTxt.implicitWidth + Style.space(12)
                    height: Style.space(22)
                    radius: Style.space(5)
                    color: root.withAlpha(root.foreground, 0.16)
                    Text {
                      id: rTxt
                      anchors.centerIn: parent
                      text: "Przywróć"
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.weight: Font.DemiBold
                    }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.undoCompleteTask(modelData)
                    }
                  }
                }
              }
            }
          }

          Text {
            visible: root.scopeFilter !== "done" && root.priorityGroups.length === 0 && !root.loading
            width: parent.width
            text: "Brak zadań w tym filtrze."
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            horizontalAlignment: Text.AlignHCenter
            topPadding: Style.space(20)
          }

          // Priority-grouped tasks (P1 -> P2 -> P3 -> P4) with indented subtasks
          Repeater {
            model: root.scopeFilter === "done" ? [] : root.priorityGroups
            Column {
              id: grpCol
              required property var modelData
              width: listCol.width
              spacing: Style.space(4)

              // Group header (clickable collapse/expand)
              Rectangle {
                width: parent.width
                height: Style.space(24)
                radius: Style.space(5)
                color: root.withAlpha(root.priorityColor(grpCol.modelData.key), 0.14)

                RowLayout {
                  anchors.fill: parent
                  anchors.leftMargin: Style.space(8)
                  anchors.rightMargin: Style.space(8)

                  Text {
                    text: (root.isCollapsed(grpCol.modelData.key) ? "▸ " : "▾ ") + grpCol.modelData.title
                    color: root.priorityColor(grpCol.modelData.key)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.weight: Font.Bold
                    Layout.fillWidth: true
                  }

                  Text {
                    text: String(grpCol.modelData.items.length)
                    color: root.priorityColor(grpCol.modelData.key)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.weight: Font.DemiBold
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.toggleGroup(grpCol.modelData.key)
                }
              }

              // Tasks in this priority group
              Repeater {
                model: root.isCollapsed(grpCol.modelData.key) ? [] : grpCol.modelData.items
                Item {
                  id: taskWrap
                  required property var modelData
                  readonly property bool isSub: modelData.isSubtask === true
                  readonly property bool isBeingEdited: root.editingTask !== null && root.editingTask.uid === modelData.uid
                  readonly property int indentPx: isSub ? Style.space(16) : 0
                  width: grpCol.width
                  implicitHeight: taskCard.implicitHeight

                  // Subtle left vertical guide bar for indented subtasks
                  Rectangle {
                    visible: taskWrap.isSub
                    x: Style.space(6)
                    y: Style.space(2)
                    width: 2
                    height: Math.max(0, taskCard.implicitHeight - Style.space(4))
                    radius: 1
                    color: root.withAlpha(root.priorityColor(taskWrap.modelData.priority), 0.38)
                  }

                  Rectangle {
                    id: taskCard
                    property bool expanded: root.expandedUid === taskWrap.modelData.uid
                    x: taskWrap.indentPx
                    width: taskWrap.width - taskWrap.indentPx
                    implicitHeight: rowCol.implicitHeight + Style.space(10)
                    radius: Style.space(6)
                    color: taskWrap.isBeingEdited
                      ? root.withAlpha(root.urgent, 0.14)
                      : (cardHover.containsMouse ? root.hoverBg : (taskWrap.isSub ? root.withAlpha(root.foreground, 0.05) : root.subtleBg))
                    border.width: taskWrap.isBeingEdited ? 1 : 0
                    border.color: root.urgent

                    MouseArea {
                      id: cardHover
                      anchors.fill: parent
                      z: -1
                      hoverEnabled: true
                      acceptedButtons: Qt.LeftButton | Qt.RightButton
                      cursorShape: Qt.PointingHandCursor
                      onClicked: function(mouse) {
                        if (mouse.button === Qt.RightButton) {
                          root.openEditor(taskWrap.modelData)
                        } else {
                          root.expandedUid = (taskCard.expanded ? "" : taskWrap.modelData.uid)
                        }
                      }
                    }

                    Column {
                      id: rowCol
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.top: parent.top
                      anchors.margins: Style.space(6)
                      spacing: Style.space(4)

                      RowLayout {
                        width: parent.width
                        spacing: Style.space(8)

                        // Clickable checkbox (turns into concentric ⊙ radar while Agent owns the task!)
                        Rectangle {
                          readonly property string aState: taskWrap.modelData.agentState || ""
                          Layout.alignment: Qt.AlignTop
                          Layout.topMargin: Style.space(2)
                          width: taskWrap.isSub ? Style.space(14) : Style.space(16)
                          height: taskWrap.isSub ? Style.space(14) : Style.space(16)
                          radius: aState !== "" ? width / 2 : Style.space(4)
                          color: cbArea.containsMouse
                            ? root.withAlpha(aState !== "" ? root.agentColor(aState) : root.priorityColor(taskWrap.modelData.priority), 0.30)
                            : "transparent"
                          border.width: 1.5
                          border.color: aState !== "" ? root.agentColor(aState) : root.priorityColor(taskWrap.modelData.priority)

                          // Ben Louis-style pulsing center dot while agent is working / ready
                          Rectangle {
                            visible: parent.aState !== "" && !cbArea.containsMouse
                            anchors.centerIn: parent
                            width: Style.space(6)
                            height: Style.space(6)
                            radius: width / 2
                            color: root.agentColor(parent.aState)

                            SequentialAnimation on opacity {
                              running: parent.parent.aState === "working"
                              loops: Animation.Infinite
                              NumberAnimation { from: 1.0; to: 0.25; duration: 750; easing.type: Easing.InOutSine }
                              NumberAnimation { from: 0.25; to: 1.0; duration: 750; easing.type: Easing.InOutSine }
                            }
                          }

                          Text {
                            anchors.centerIn: parent
                            visible: cbArea.containsMouse
                            text: "✓"
                            color: parent.aState !== "" ? root.agentColor(parent.aState) : root.priorityColor(taskWrap.modelData.priority)
                            font.pixelSize: Style.font.caption - 1
                            font.weight: Font.Bold
                          }

                          MouseArea {
                            id: cbArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.completeTask(taskWrap.modelData)
                          }
                        }

                        Column {
                          Layout.fillWidth: true
                          spacing: Style.space(2)

                          Text {
                            visible: taskWrap.modelData.showParentHint === true
                            width: parent.width
                            text: "↳ " + (taskWrap.modelData.parentSummary || "")
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: root.dim
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption - 1
                          }

                          Text {
                            width: parent.width
                            text: root.linkifyPlainText(taskWrap.modelData.summary)
                            textFormat: Text.StyledText
                            linkColor: Qt.color("#38bdf8")
                            onLinkActivated: function(link) { root.openLink(link) }
                            color: root.foreground
                            font.family: root.fontFamily
                            font.pixelSize: taskWrap.isSub ? Style.font.body - 1 : Style.font.body
                            wrapMode: Text.Wrap
                          }

                          // Ben Louis-style 1-line live Agent status right under title
                          Text {
                            readonly property string aState: taskWrap.modelData.agentState || ""
                            readonly property string aStatus: taskWrap.modelData.agentStatus || ""
                            readonly property string aQueue: taskWrap.modelData.agentQueueStatus || ""
                            visible: aState !== ""
                            width: parent.width
                            text: {
                              if (aState === "working") {
                                if (aQueue === "queued" && root.nextDrainSec >= 0) {
                                  return root.escapeHtml("⊙ W kolejce · drain za " + root.formatCountdown(root.nextDrainSec))
                                }
                                return root.linkifyPlainText("⊙ " + (aStatus || "Agent pracuje…"))
                              }
                              if (aState === "ready") return root.linkifyPlainText("✓ " + (aStatus || "Gotowy szkic — sprawdź"))
                              if (aState === "needs_info") return root.linkifyPlainText("❓ " + (aStatus || "Pytanie — sprawdź sesję / Telegram"))
                              return root.linkifyPlainText("⊙ " + aStatus)
                            }
                            textFormat: Text.StyledText
                            linkColor: Qt.color("#38bdf8")
                            onLinkActivated: function(link) { root.openLink(link) }
                            elide: Text.ElideRight
                            maximumLineCount: 2
                            wrapMode: Text.Wrap
                            color: root.agentColor(aState || "ready")
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption - 1
                            font.weight: Font.DemiBold
                          }

                          Flow {
                            width: parent.width
                            spacing: Style.space(5)
                            visible: !!taskWrap.modelData.dueDate || root.visibleCardLabels(taskWrap.modelData.labels).length > 0

                            Text {
                              visible: !!taskWrap.modelData.dueDate
                              text: (taskWrap.modelData.overdue ? "! " : "") + Nlp.humanDateLabel(taskWrap.modelData.dueDate || "", root.todayStr, taskWrap.modelData.dueTime || "")
                              color: (taskWrap.modelData.overdue || taskWrap.modelData.dueToday) ? root.urgent : root.dim
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption - 1
                              font.weight: (taskWrap.modelData.overdue || taskWrap.modelData.dueToday) ? Font.DemiBold : Font.Normal
                            }

                            Repeater {
                              model: root.visibleCardLabels(taskWrap.modelData.labels)
                              Text {
                                required property string modelData
                                text: "#" + modelData
                                color: root.dim
                                font.family: root.fontFamily
                                font.pixelSize: Style.font.caption - 1
                              }
                            }
                          }
                        }

                        // Direct "TUI ↗" (while working) or "Odpowiedz ↗" (opens interactive Hermes TUI chat when ready/needs_info)
                        Rectangle {
                          id: sesPill
                          readonly property string sid: taskWrap.modelData.agentSessionId || ""
                          readonly property string aState: taskWrap.modelData.agentState || ""
                          readonly property bool needsInfo: aState === "needs_info"
                          readonly property bool isInteractiveReply: aState === "needs_info" || aState === "ready"
                          readonly property bool isWorkingNoSid: aState === "working" && sid === ""
                          visible: sesPill.sid !== "" || sesPill.isInteractiveReply || sesPill.isWorkingNoSid
                          Layout.alignment: Qt.AlignTop
                          Layout.preferredWidth: sesPillTxt.implicitWidth + Style.space(10)
                          Layout.preferredHeight: Style.space(20)
                          radius: Style.space(5)
                          color: sesPill.needsInfo
                            ? (sesBtnArea.containsMouse ? root.withAlpha(Qt.color("#f59e0b"), 0.30) : root.withAlpha(Qt.color("#f59e0b"), 0.18))
                            : (sesBtnArea.containsMouse ? root.withAlpha(Qt.color("#14b8a6"), 0.28) : root.withAlpha(Qt.color("#14b8a6"), 0.15))
                          border.width: 1
                          border.color: sesPill.needsInfo ? Qt.color("#f59e0b") : root.withAlpha(Qt.color("#14b8a6"), 0.65)

                          Text {
                            id: sesPillTxt
                            anchors.centerIn: parent
                            text: sesPill.sid !== "" ? "Sesja ↗" : "TUI ↗"
                            color: sesPill.needsInfo ? Qt.color("#f59e0b") : Qt.color("#14b8a6")
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption - 1
                            font.weight: Font.DemiBold
                          }

                          MouseArea {
                            id: sesBtnArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                              if (sesPill.sid !== "") {
                                root.openAgentSession(sesPill.sid, taskWrap.modelData.summary || "")
                              } else {
                                root.replyToAgentTask(taskWrap.modelData)
                              }
                            }
                          }
                        }

                        // Zero-reflow "⊙ Agent" quick-delegate button (fixed slot width; GPU-only opacity fade prevents hover lag)
                        Rectangle {
                          id: agPill
                          readonly property bool isWorking: (taskWrap.modelData.agentState || "") === "working"
                          readonly property bool shown: cardHover.containsMouse || agBtnArea.containsMouse || agPill.isWorking
                          Layout.alignment: Qt.AlignTop
                          Layout.preferredWidth: agPill.isWorking ? Style.space(34) : Style.space(22)
                          Layout.preferredHeight: Style.space(20)
                          radius: Style.space(5)
                          opacity: agPill.shown ? 1.0 : 0.0
                          Behavior on opacity { NumberAnimation { duration: 90 } }
                          color: agPill.isWorking
                            ? root.withAlpha(Qt.color("#14b8a6"), 0.26)
                            : (agBtnArea.containsMouse ? root.withAlpha(Qt.color("#14b8a6"), 0.22) : root.withAlpha(root.foreground, 0.08))
                          border.width: 1
                          border.color: (agPill.isWorking || agBtnArea.containsMouse) ? Qt.color("#14b8a6") : root.borderCol

                          Text {
                            id: agPillTxt
                            anchors.centerIn: parent
                            text: agPill.isWorking ? "⊙ …" : "⊙"
                            color: (agPill.isWorking || agBtnArea.containsMouse) ? Qt.color("#14b8a6") : root.dim
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption - 1
                            font.weight: Font.Bold
                          }

                          MouseArea {
                            id: agBtnArea
                            anchors.fill: parent
                            enabled: agPill.shown
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleAgentTask(taskWrap.modelData)
                          }
                        }
                      }

                      // Expanded details + quick priority switcher + Edit button
                      Column {
                        visible: taskCard.expanded
                        width: parent.width
                        leftPadding: Style.space(24)
                        spacing: Style.space(5)

                        Text {
                          visible: (taskWrap.modelData.description || "").length > 0
                          width: parent.width - Style.space(24)
                          text: root.linkifyPlainText(taskWrap.modelData.description || "")
                          textFormat: Text.StyledText
                          linkColor: Qt.color("#38bdf8")
                          onLinkActivated: function(link) { root.openLink(link) }
                          color: root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          wrapMode: Text.Wrap
                        }

                        RowLayout {
                          width: parent.width - Style.space(24)
                          spacing: Style.space(4)

                          Text {
                            text: "Priorytet:"
                            color: root.dim
                            font.family: root.fontFamily
                            font.pixelSize: Style.font.caption - 1
                          }
                          Repeater {
                            model: ["p1", "p2", "p3", "p4"]
                            Rectangle {
                              required property string modelData
                              width: qpTxt.implicitWidth + Style.space(10)
                              height: Style.space(19)
                              radius: Style.space(4)
                              color: taskWrap.modelData.priority === modelData ? root.withAlpha(root.priorityColor(modelData), 0.28) : "transparent"
                              border.width: 1
                              border.color: taskWrap.modelData.priority === modelData ? root.priorityColor(modelData) : root.borderCol
                              Text {
                                id: qpTxt
                                anchors.centerIn: parent
                                text: modelData.toUpperCase()
                                color: root.priorityColor(modelData)
                                font.family: root.fontFamily
                                font.pixelSize: Style.font.caption - 1
                                font.weight: Font.DemiBold
                              }
                              MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.setTaskPriority(taskWrap.modelData.collection, taskWrap.modelData.uid, modelData)
                              }
                            }
                          }

                          Item { Layout.fillWidth: true }

                          Rectangle {
                            id: expSesBtn
                            readonly property string sid: taskWrap.modelData.agentSessionId || ""
                            readonly property string aState: taskWrap.modelData.agentState || ""
                            readonly property bool isReply: aState === "ready" || aState === "needs_info"
                            readonly property bool isWorkingNoSid: aState === "working" && sid === ""
                            visible: expSesBtn.sid !== "" || expSesBtn.isReply || expSesBtn.isWorkingNoSid
                            Layout.preferredWidth: expSesTxt.implicitWidth + Style.space(10)
                            Layout.preferredHeight: Style.space(19)
                            radius: Style.space(4)
                            color: root.withAlpha(Qt.color("#14b8a6"), 0.18)
                            border.width: 1
                            border.color: root.withAlpha(Qt.color("#14b8a6"), 0.55)
                            Text {
                              id: expSesTxt
                              anchors.centerIn: parent
                              text: "Hermes TUI ↗"
                              color: Qt.color("#14b8a6")
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption - 1
                              font.weight: Font.DemiBold
                            }
                            MouseArea {
                              anchors.fill: parent
                              cursorShape: Qt.PointingHandCursor
                              onClicked: {
                                if (expSesBtn.sid !== "") root.openAgentSession(expSesBtn.sid, taskWrap.modelData.summary || "")
                                else root.replyToAgentTask(taskWrap.modelData)
                              }
                            }
                          }

                          Rectangle {
                            width: edBtnTxt.implicitWidth + Style.space(10)
                            height: Style.space(19)
                            radius: Style.space(4)
                            color: root.withAlpha(root.foreground, 0.14)
                            Text {
                              id: edBtnTxt
                              anchors.centerIn: parent
                              text: "✎ Edytuj"
                              color: root.foreground
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption - 1
                            }
                            MouseArea {
                              anchors.fill: parent
                              cursorShape: Qt.PointingHandCursor
                              onClicked: root.openEditor(taskWrap.modelData)
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
