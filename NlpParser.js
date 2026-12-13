.pragma library

// NlpParser.js — Polish + English Todoist-style natural language task parser
// Returns exact token spans for live inline highlighting + cleaned title + parsed fields.

var MONTH_MAP = {
  "sty": 1, "stycz": 1, "styczen": 1, "styczeń": 1, "stycznia": 1, "jan": 1, "january": 1,
  "lut": 2, "luty": 2, "lutego": 2, "feb": 2, "february": 2,
  "mar": 3, "marzec": 3, "marca": 3, "march": 3,
  "kwi": 4, "kwiecien": 4, "kwiecień": 4, "kwietnia": 4, "apr": 4, "april": 4,
  "maj": 5, "maja": 5, "may": 5,
  "cze": 6, "czerwiec": 6, "czerwca": 6, "jun": 6, "june": 6,
  "lip": 7, "lipiec": 7, "lipca": 7, "jul": 7, "july": 7,
  "sie": 8, "sierp": 8, "sierpien": 8, "sierpień": 8, "sierpnia": 8, "aug": 8, "august": 8,
  "wrz": 9, "wrzesien": 9, "wrzesień": 9, "wrzesnia": 9, "września": 9, "sep": 9, "sept": 9, "september": 9,
  "paz": 10, "paź": 10, "pazdziernik": 10, "październik": 10, "pazdziernika": 10, "października": 10, "oct": 10, "october": 10,
  "lis": 11, "listopad": 11, "listopada": 11, "nov": 11, "november": 11,
  "gru": 12, "grudzien": 12, "grudzień": 12, "grudnia": 12, "dec": 12, "december": 12
}

var MONTH_NAMES_PL = [
  "Styczeń", "Luty", "Marzec", "Kwiecień", "Maj", "Czerwiec",
  "Lipiec", "Sierpień", "Wrzesień", "Październik", "Listopad", "Grudzień"
]

var MONTH_SHORT_PL = [
  "sty", "lut", "mar", "kwi", "maj", "cze",
  "lip", "sie", "wrz", "paź", "lis", "gru"
]

var WEEKDAY_MAP = {
  "pon": 1, "poniedzialek": 1, "poniedziałek": 1, "mon": 1, "monday": 1,
  "wt": 2, "wtorek": 2, "tue": 2, "tuesday": 2,
  "sr": 3, "śr": 3, "sroda": 3, "środa": 3, "srode": 3, "środę": 3, "wed": 3, "wednesday": 3,
  "czw": 4, "czwartek": 4, "thu": 4, "thursday": 4,
  "pt": 5, "piatek": 5, "piątek": 5, "fri": 5, "friday": 5,
  "sob": 6, "sobota": 6, "sobote": 6, "sobotę": 6, "sat": 6, "saturday": 6,
  "nd": 0, "niedz": 0, "niedziela": 0, "niedziele": 0, "niedzielę": 0, "sun": 0, "sunday": 0
}

function pad2(n) {
  return n < 10 ? ("0" + n) : String(n)
}

function formatIso(d) {
  return d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate())
}

function parseIso(iso) {
  if (!iso || !/^\d{4}-\d{2}-\d{2}$/.test(iso)) return null
  var p = iso.split("-")
  return new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]))
}

function todayDate(todayStr) {
  var d = parseIso(todayStr)
  if (d) return d
  var now = new Date()
  return new Date(now.getFullYear(), now.getMonth(), now.getDate())
}

function addDays(base, delta) {
  var d = new Date(base.getFullYear(), base.getMonth(), base.getDate())
  d.setDate(d.getDate() + delta)
  return d
}

function nextWeekday(base, targetDow, forceNextWeek) {
  var cur = base.getDay()
  var diff = (targetDow - cur + 7) % 7
  if (diff === 0 || forceNextWeek) diff += (diff === 0 ? 7 : 0)
  return addDays(base, diff)
}

function humanDateLabel(iso, todayStr, dueTime) {
  if (!iso) return dueTime || ""
  var base = todayDate(todayStr)
  var target = parseIso(iso)
  if (!target) return iso + (dueTime ? (" " + dueTime) : "")
  var diff = Math.round((target.getTime() - base.getTime()) / 86400000)
  var label
  if (diff === 0) label = "Dziś"
  else if (diff === 1) label = "Jutro"
  else if (diff === 2) label = "Pojutrze"
  else if (diff === -1) label = "Wczoraj"
  else {
    label = target.getDate() + " " + MONTH_SHORT_PL[target.getMonth()]
    if (target.getFullYear() !== base.getFullYear()) label += " " + target.getFullYear()
  }
  return dueTime ? (label + " " + dueTime) : label
}

function normalizeTime(hh, mm, ampm) {
  var h = Number(hh)
  var m = Number(mm || 0)
  if (isNaN(h) || isNaN(m) || m < 0 || m > 59) return ""
  if (ampm) {
    var ap = ampm.toLowerCase()
    if (h < 1 || h > 12) return ""
    if (ap === "pm" && h !== 12) h += 12
    if (ap === "am" && h === 12) h = 0
  } else {
    if (h < 0 || h > 23) return ""
  }
  return pad2(h) + ":" + pad2(m)
}

function overlaps(spans, start, end) {
  for (var i = 0; i < spans.length; i++) {
    if (start < spans[i].end && end > spans[i].start) return true
  }
  return false
}

// Check word boundaries that work properly with Polish Unicode letters
var LETTER_RE = /[0-9A-Za-zÀ-ÖØ-öø-ÿĄąĆćĘęŁłŃńÓóŚśŹźŻż_]/

function hasWordBoundaries(text, start, end) {
  if (start > 0 && LETTER_RE.test(text.charAt(start - 1))) return false
  if (end < text.length && LETTER_RE.test(text.charAt(end))) return false
  return true
}

function foldPl(s) {
  return String(s || "").toLowerCase()
    .replace(/ą/g, "a").replace(/ć/g, "c").replace(/ę/g, "e")
    .replace(/ł/g, "l").replace(/ń/g, "n").replace(/ó/g, "o")
    .replace(/ś/g, "s").replace(/ź/g, "z").replace(/ż/g, "z")
}

function isIgnoredToken(ignored, tokenText) {
  if (!ignored) return false
  if (ignored === true) return true
  if (Array.isArray(ignored)) {
    return ignored.indexOf(String(tokenText || "").toLowerCase()) !== -1
  }
  return false
}

function parseTaskInput(text, todayStr, ignoredTokens) {
  var result = {
    raw: text || "",
    cleanTitle: (text || "").trim(),
    dueDate: "",
    dueTime: "",
    dueHuman: "",
    priority: "",
    labels: [],
    tokens: [] // { start, end, kind: "date"|"time"|"priority"|"label", text, value }
  }
  if (!text || text.trim().length === 0) return result

  var base = todayDate(todayStr)
  var spans = []

  // 1. Date token (first non-ignored matching date wins — just like Todoist!)
  if (ignoredTokens !== true) {
    var datePatterns = [
      // ISO date: 2026-12-20
      {
        re: /\b(\d{4})-(\d{2})-(\d{2})\b/g,
        resolve: function(m) {
          var y = Number(m[1]), mo = Number(m[2]), da = Number(m[3])
          if (mo < 1 || mo > 12 || da < 1 || da > 31) return null
          return new Date(y, mo - 1, da)
        }
      },
      // Polish DD.MM.YYYY or DD.MM
      {
        re: /(?:^|\s)(\d{1,2})\.(\d{1,2})(?:\.(\d{2,4}))?(?=\s|$|[.,!?;:])/g,
        trimLead: true,
        resolve: function(m) {
          var da = Number(m[1]), mo = Number(m[2])
          if (mo < 1 || mo > 12 || da < 1 || da > 31) return null
          var yr = m[3] ? Number(m[3]) : base.getFullYear()
          if (yr < 100) yr += 2000
          var d = new Date(yr, mo - 1, da)
          if (!m[3] && d.getTime() < base.getTime()) d = new Date(yr + 1, mo - 1, da)
          return d
        }
      },
      // Relative: za N dni / za N tyg / za tydzień / in N days / +Nd / +Nw
      {
        re: /(?:za\s+(\d+)\s*(?:dni|dzień|dzien|d)|za\s+(\d+)\s*(?:tygodni|tygodnie|tydzień|tydzien|tyg|t)|za\s+(?:tydzień|tydzien)|in\s+(\d+)\s*(?:days?|d)|in\s+(\d+)\s*(?:weeks?|w)|\+(\d+)\s*(d|w))\b/gi,
        resolve: function(m) {
          var full = m[0].toLowerCase()
          if (m[1]) return addDays(base, Number(m[1]))
          if (m[2]) return addDays(base, Number(m[2]) * 7)
          if (full.indexOf("tydz") !== -1) return addDays(base, 7)
          if (m[3]) return addDays(base, Number(m[3]))
          if (m[4]) return addDays(base, Number(m[4]) * 7)
          if (m[5]) return addDays(base, Number(m[5]) * (m[6].toLowerCase() === "w" ? 7 : 1))
          return null
        }
      },
      // Day + month name: "15 gru", "15 grudnia", "20 sty", "3 mar"
      {
        re: /(\d{1,2})\s+([A-Za-zĄąĆćĘęŁłŃńÓóŚśŹźŻż]{3,14})(?:\s+(\d{4}))?/gi,
        resolve: function(m) {
          var mo = MONTH_MAP[m[2].toLowerCase()]
          if (!mo) return null
          var da = Number(m[1])
          if (da < 1 || da > 31) return null
          var yr = m[3] ? Number(m[3]) : base.getFullYear()
          var d = new Date(yr, mo - 1, da)
          if (!m[3] && d.getTime() < base.getTime()) d = new Date(yr + 1, mo - 1, da)
          return d
        }
      },
      // Today / Tomorrow / Day after tomorrow / Next week / Weekend
      {
        re: /(?:dziś|dzis|dzisiaj|today|jutro|jut|tomorrow|tom|pojutrze|next\s+week|(?:w\s+)?weekend)/gi,
        resolve: function(m) {
          var s = m[0].toLowerCase().trim()
          if (s === "dziś" || s === "dzis" || s === "dzisiaj" || s === "today") return addDays(base, 0)
          if (s === "jutro" || s === "jut" || s === "tomorrow" || s === "tom") return addDays(base, 1)
          if (s === "pojutrze") return addDays(base, 2)
          if (s.indexOf("next") === 0) return addDays(base, 7)
          if (s.indexOf("weekend") !== -1) return nextWeekday(base, 6, false)
          return null
        }
      },
      // Weekdays (with optional "w"/"we"/"na" prefix): "w piątek", "wtorek", "czw", "nd"
      {
        re: /(?:(?:w|we|na)\s+)?(poniedziałek|poniedzialek|pon|wtorek|wt|środę|srode|środa|sroda|śr|sr|czwartek|czw|piątek|piatek|pt|sobotę|sobote|sobota|sob|niedzielę|niedziele|niedziela|niedz|nd|monday|mon|tuesday|tue|wednesday|wed|thursday|thu|friday|fri|saturday|sat|sunday|sun)/gi,
        resolve: function(m) {
          var key = m[1].toLowerCase()
          if (!(key in WEEKDAY_MAP)) return null
          return nextWeekday(base, WEEKDAY_MAP[key], false)
        }
      }
    ]

    for (var p = 0; p < datePatterns.length && !result.dueDate; p++) {
      var pat = datePatterns[p]
      pat.re.lastIndex = 0
      var m
      while ((m = pat.re.exec(text)) !== null) {
        var rawStart = m.index
        var rawText = m[0]
        if (pat.trimLead) {
          var leadSpaces = rawText.length - rawText.replace(/^\s+/, "").length
          rawStart += leadSpaces
          rawText = rawText.slice(leadSpaces)
        }
        var rawEnd = rawStart + rawText.length
        if (!hasWordBoundaries(text, rawStart, rawEnd)) continue
        if (isIgnoredToken(ignoredTokens, rawText)) continue
        var dt = pat.resolve(m)
        if (dt && !isNaN(dt.getTime())) {
          result.dueDate = formatIso(dt)
          result.dueHuman = humanDateLabel(result.dueDate, todayStr)
          spans.push({
            start: rawStart,
            end: rawEnd,
            kind: "date",
            text: rawText,
            value: result.dueDate
          })
          break
        }
      }
    }

    // 1b. Time token: "o 14:30", "14:30", "o 18", "na 9:15", "godz. 16:00", "at 5pm", "6:30pm"
    var timePatterns = [
      // Prefixed time: "o 14:30", "o 14.30", "o 14", "na 18", "godz. 9:15", "at 9pm", "@14:30"
      {
        re: /(?:(?:o|na|at|godz\.?)\s+|@)(\d{1,2})(?:[:.](\d{2}))?(?:\s*(am|pm))?/gi,
        resolve: function(m) { return normalizeTime(m[1], m[2], m[3]) }
      },
      // Bare HH:MM (with optional am/pm): "14:30", "9:05", "6:30pm"
      {
        re: /(\d{1,2}):(\d{2})(?:\s*(am|pm))?/gi,
        resolve: function(m) { return normalizeTime(m[1], m[2], m[3]) }
      },
      // Bare 12h with am/pm: "5pm", "9am"
      {
        re: /(\d{1,2})\s*(am|pm)/gi,
        resolve: function(m) { return normalizeTime(m[1], 0, m[2]) }
      }
    ]

    for (var tp = 0; tp < timePatterns.length && !result.dueTime; tp++) {
      var tpat = timePatterns[tp]
      tpat.re.lastIndex = 0
      var tm
      while ((tm = tpat.re.exec(text)) !== null) {
        var ts = tm.index
        var te = ts + tm[0].length
        if (!hasWordBoundaries(text, ts, te) || overlaps(spans, ts, te)) continue
        if (isIgnoredToken(ignoredTokens, tm[0])) continue
        var hhmm = tpat.resolve(tm)
        if (hhmm) {
          result.dueTime = hhmm
          if (!result.dueDate) {
            result.dueDate = formatIso(base)
          }
          result.dueHuman = humanDateLabel(result.dueDate, todayStr, result.dueTime)
          spans.push({
            start: ts,
            end: te,
            kind: "time",
            text: tm[0],
            value: hhmm
          })
          break
        }
      }
    }
  }

  // 2. Priority token: p1..p4 or !1..!4
  var priRe = /(?:p|!)([1-4])/gi
  var pm
  while ((pm = priRe.exec(text)) !== null) {
    var ps = pm.index, pe = pm.index + pm[0].length
    if (!hasWordBoundaries(text, ps, pe) || overlaps(spans, ps, pe)) continue
    result.priority = "p" + pm[1]
    spans.push({
      start: ps,
      end: pe,
      kind: "priority",
      text: pm[0],
      value: result.priority
    })
    break
  }

  // 3. Label tokens: #studia #erasmus etc.
  var lblRe = /#([A-Za-z0-9ĄąĆćĘęŁłŃńÓóŚśŹźŻż_-]+)/g
  var lm
  while ((lm = lblRe.exec(text)) !== null) {
    var ls = lm.index, le = lm.index + lm[0].length
    if (ls > 0 && LETTER_RE.test(text.charAt(ls - 1))) continue
    if (overlaps(spans, ls, le)) continue
    var tag = lm[1].toLowerCase()
    if (result.labels.indexOf(tag) === -1) result.labels.push(tag)
    spans.push({
      start: ls,
      end: le,
      kind: "label",
      text: lm[0],
      value: tag
    })
  }

  spans.sort(function(a, b) { return a.start - b.start })
  result.tokens = spans

  // Build cleaned title with matched tokens removed
  if (spans.length > 0) {
    var pieces = []
    var cursor = 0
    for (var i = 0; i < spans.length; i++) {
      pieces.push(text.slice(cursor, spans[i].start))
      cursor = spans[i].end
    }
    pieces.push(text.slice(cursor))
    result.cleanTitle = pieces.join(" ").replace(/\s{2,}/g, " ").trim()
  }

  return result
}
