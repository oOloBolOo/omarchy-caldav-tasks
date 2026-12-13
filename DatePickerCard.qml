import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import "NlpParser.js" as Nlp

Rectangle {
  id: picker
  property string selectedDate: "" // YYYY-MM-DD or ""
  property string selectedTime: "" // HH:MM or ""
  property string todayStr: ""
  property color foreground: Qt.color("#e5e7eb")
  property color urgent: Qt.color("#ef4444")
  property color dim: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.58)
  property color borderCol: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.20)
  property string fontFamily: Style.font.family

  signal datePicked(string isoDate)
  signal timePicked(string hhmm)
  signal doneClicked()

  function withAlpha(c, a) {
    return Qt.rgba(c.r, c.g, c.b, a)
  }

  readonly property int currentHour: {
    if (selectedTime && /^\d{2}:\d{2}$/.test(selectedTime)) return Number(selectedTime.slice(0, 2))
    return 12
  }
  readonly property int currentMinute: {
    if (selectedTime && /^\d{2}:\d{2}$/.test(selectedTime)) return Number(selectedTime.slice(3, 5))
    return 0
  }

  function stepHour(delta) {
    var h = (currentHour + delta + 24) % 24
    var m = selectedTime ? currentMinute : 0
    if (!selectedDate) datePicked(Nlp.formatIso(Nlp.todayDate(todayStr)))
    timePicked(Nlp.pad2(h) + ":" + Nlp.pad2(m))
  }

  function stepMinute(delta) {
    var h = selectedTime ? currentHour : 12
    var m = currentMinute + delta
    if (m >= 60) { m -= 60; h = (h + 1) % 24 }
    else if (m < 0) { m += 60; h = (h + 23) % 24 }
    if (!selectedDate) datePicked(Nlp.formatIso(Nlp.todayDate(todayStr)))
    timePicked(Nlp.pad2(h) + ":" + Nlp.pad2(m))
  }

  function applyTypedTime(raw) {
    var s = (raw || "").trim()
    if (!s) { timePicked(""); return }
    var m = /^(\d{1,2}):(\d{2})$/.exec(s)
    if (!m) return
    var norm = Nlp.normalizeTime(m[1], m[2], "")
    if (norm) {
      if (!selectedDate) datePicked(Nlp.formatIso(Nlp.todayDate(todayStr)))
      timePicked(norm)
    }
  }

  property int viewYear: {
    var d = Nlp.parseIso(selectedDate) || Nlp.todayDate(todayStr)
    return d.getFullYear()
  }
  property int viewMonth: {
    var d = Nlp.parseIso(selectedDate) || Nlp.todayDate(todayStr)
    return d.getMonth()
  }

  function syncViewToSelected() {
    var d = Nlp.parseIso(selectedDate) || Nlp.todayDate(todayStr)
    viewYear = d.getFullYear()
    viewMonth = d.getMonth()
  }

  function shiftMonth(delta) {
    var m = viewMonth + delta
    var y = viewYear
    while (m < 0) { m += 12; y -= 1 }
    while (m > 11) { m -= 12; y += 1 }
    viewYear = y
    viewMonth = m
  }

  readonly property var calendarCells: {
    var first = new Date(viewYear, viewMonth, 1)
    var startOffset = (first.getDay() + 6) % 7
    var startDate = new Date(viewYear, viewMonth, 1 - startOffset)
    var todayIso = Nlp.formatIso(Nlp.todayDate(todayStr))
    var cells = []
    for (var i = 0; i < 42; i++) {
      var cur = new Date(startDate.getFullYear(), startDate.getMonth(), startDate.getDate() + i)
      var iso = Nlp.formatIso(cur)
      cells.push({
        day: cur.getDate(),
        iso: iso,
        inMonth: cur.getMonth() === viewMonth,
        isToday: iso === todayIso,
        isSelected: iso === selectedDate
      })
    }
    return cells
  }

  implicitHeight: innerCol.implicitHeight + Style.space(14)
  radius: Style.space(7)
  color: withAlpha(foreground, 0.07)
  border.width: 1
  border.color: borderCol

  Column {
    id: innerCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Style.space(7)
    spacing: Style.space(6)

    // Quick date presets row
    Flow {
      width: parent.width
      spacing: Style.space(4)

      Repeater {
        model: [
          { label: "Dziś", delta: 0 },
          { label: "Jutro", delta: 1 },
          { label: "Pojutrze", delta: 2 },
          { label: "+7 dni", delta: 7 },
          { label: "Brak", delta: -999 }
        ]
        Rectangle {
          required property var modelData
          readonly property string targetIso: modelData.delta === -999
            ? ""
            : Nlp.formatIso(Nlp.addDays(Nlp.todayDate(picker.todayStr), modelData.delta))
          readonly property bool active: picker.selectedDate === targetIso
          width: prTxt.implicitWidth + Style.space(10)
          height: Style.space(21)
          radius: Style.space(5)
          color: active ? picker.withAlpha(picker.urgent, 0.24) : picker.withAlpha(picker.foreground, 0.06)
          border.width: 1
          border.color: active ? picker.urgent : picker.borderCol

          Text {
            id: prTxt
            anchors.centerIn: parent
            text: modelData.label
            color: active ? picker.foreground : picker.dim
            font.family: picker.fontFamily
            font.pixelSize: Style.font.caption - 1
            font.weight: active ? Font.DemiBold : Font.Normal
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              picker.datePicked(targetIso)
              if (targetIso === "") picker.timePicked("")
            }
          }
        }
      }
    }

    // Month header
    RowLayout {
      width: parent.width
      spacing: Style.space(4)

      Rectangle {
        width: Style.space(24)
        height: Style.space(22)
        radius: Style.space(5)
        color: prevArea.containsMouse ? picker.withAlpha(picker.foreground, 0.14) : "transparent"
        Text {
          anchors.centerIn: parent
          text: "‹"
          color: picker.foreground
          font.family: picker.fontFamily
          font.pixelSize: Style.font.body + 1
          font.weight: Font.Bold
        }
        MouseArea {
          id: prevArea
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: picker.shiftMonth(-1)
        }
      }

      Text {
        Layout.fillWidth: true
        horizontalAlignment: Text.AlignHCenter
        text: Nlp.MONTH_NAMES_PL[picker.viewMonth] + " " + picker.viewYear
        color: picker.foreground
        font.family: picker.fontFamily
        font.pixelSize: Style.font.caption
        font.weight: Font.DemiBold
      }

      Rectangle {
        width: Style.space(24)
        height: Style.space(22)
        radius: Style.space(5)
        color: nextArea.containsMouse ? picker.withAlpha(picker.foreground, 0.14) : "transparent"
        Text {
          anchors.centerIn: parent
          text: "›"
          color: picker.foreground
          font.family: picker.fontFamily
          font.pixelSize: Style.font.body + 1
          font.weight: Font.Bold
        }
        MouseArea {
          id: nextArea
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: picker.shiftMonth(1)
        }
      }
    }

    // Weekday headers (Monday first)
    Grid {
      width: parent.width
      columns: 7
      rowSpacing: Style.space(2)
      columnSpacing: Style.space(2)

      Repeater {
        model: ["Pn", "Wt", "Śr", "Cz", "Pt", "So", "Nd"]
        Text {
          required property string modelData
          width: (parent.width - Style.space(12)) / 7
          horizontalAlignment: Text.AlignHCenter
          text: modelData
          color: picker.dim
          font.family: picker.fontFamily
          font.pixelSize: Style.font.caption - 2
          font.weight: Font.DemiBold
        }
      }
    }

    // 7x6 Day grid
    Grid {
      width: parent.width
      columns: 7
      rowSpacing: Style.space(2)
      columnSpacing: Style.space(2)

      Repeater {
        model: picker.calendarCells
        Rectangle {
          required property var modelData
          width: (parent.width - Style.space(12)) / 7
          height: Style.space(22)
          radius: Style.space(5)
          color: modelData.isSelected
            ? picker.urgent
            : (dayArea.containsMouse ? picker.withAlpha(picker.foreground, 0.14) : "transparent")
          border.width: modelData.isToday && !modelData.isSelected ? 1.5 : 0
          border.color: picker.urgent

          Text {
            anchors.centerIn: parent
            text: String(modelData.day)
            color: modelData.isSelected
              ? Qt.color("#ffffff")
              : (modelData.inMonth ? picker.foreground : picker.withAlpha(picker.foreground, 0.30))
            font.family: picker.fontFamily
            font.pixelSize: Style.font.caption - 1
            font.weight: (modelData.isToday || modelData.isSelected) ? Font.Bold : Font.Normal
          }

          MouseArea {
            id: dayArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: picker.datePicked(modelData.iso)
          }
        }
      }
    }

    // Separator
    Rectangle {
      width: parent.width
      height: 1
      color: picker.borderCol
    }

    // Hours & Minutes picker row (steppers + direct HH:MM input + Done)
    RowLayout {
      width: parent.width
      spacing: Style.space(4)

      Text {
        text: "🕐"
        font.pixelSize: Style.font.caption
      }

      // Hour stepper (- HH +)
      Rectangle {
        width: Style.space(18)
        height: Style.space(22)
        radius: Style.space(4)
        color: hmDec.containsMouse ? picker.withAlpha(picker.foreground, 0.16) : picker.withAlpha(picker.foreground, 0.06)
        Text { anchors.centerIn: parent; text: "−"; color: picker.foreground; font.pixelSize: Style.font.caption; font.weight: Font.Bold }
        MouseArea { id: hmDec; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: picker.stepHour(-1) }
      }

      TextField {
        id: timeInput
        Layout.preferredWidth: Style.space(52)
        height: Style.space(22)
        horizontalAlignment: Text.AlignHCenter
        text: picker.selectedTime
        placeholderText: "HH:MM"
        placeholderTextColor: picker.dim
        color: picker.foreground
        font.family: picker.fontFamily
        font.pixelSize: Style.font.caption
        font.weight: Font.DemiBold
        padding: Style.space(2)
        selectByMouse: true
        background: Rectangle {
          color: picker.withAlpha(picker.foreground, 0.08)
          radius: Style.space(4)
          border.width: 1
          border.color: timeInput.activeFocus ? Qt.color("#14b8a6") : picker.borderCol
        }
        onEditingFinished: picker.applyTypedTime(text)
        Keys.onReturnPressed: {
          picker.applyTypedTime(text)
          picker.doneClicked()
        }
      }

      Rectangle {
        width: Style.space(18)
        height: Style.space(22)
        radius: Style.space(4)
        color: hmInc.containsMouse ? picker.withAlpha(picker.foreground, 0.16) : picker.withAlpha(picker.foreground, 0.06)
        Text { anchors.centerIn: parent; text: "+"; color: picker.foreground; font.pixelSize: Style.font.caption; font.weight: Font.Bold }
        MouseArea { id: hmInc; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: picker.stepHour(1) }
      }

      Text {
        text: "min"
        color: picker.dim
        font.family: picker.fontFamily
        font.pixelSize: Style.font.caption - 2
      }

      // Minute stepper (-5 / +5 min)
      Rectangle {
        width: Style.space(22)
        height: Style.space(22)
        radius: Style.space(4)
        color: minDec.containsMouse ? picker.withAlpha(picker.foreground, 0.16) : picker.withAlpha(picker.foreground, 0.06)
        Text { anchors.centerIn: parent; text: "-5"; color: picker.dim; font.family: picker.fontFamily; font.pixelSize: Style.font.caption - 2 }
        MouseArea { id: minDec; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: picker.stepMinute(-5) }
      }

      Rectangle {
        width: Style.space(24)
        height: Style.space(22)
        radius: Style.space(4)
        color: minInc.containsMouse ? picker.withAlpha(picker.foreground, 0.16) : picker.withAlpha(picker.foreground, 0.06)
        Text { anchors.centerIn: parent; text: "+5"; color: picker.dim; font.family: picker.fontFamily; font.pixelSize: Style.font.caption - 2 }
        MouseArea { id: minInc; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: picker.stepMinute(5) }
      }

      Item { Layout.fillWidth: true }

      Rectangle {
        width: okTxt.implicitWidth + Style.space(12)
        height: Style.space(22)
        radius: Style.space(5)
        color: picker.withAlpha(picker.foreground, 0.18)
        Text {
          id: okTxt
          anchors.centerIn: parent
          text: "OK"
          color: picker.foreground
          font.family: picker.fontFamily
          font.pixelSize: Style.font.caption - 1
          font.weight: Font.DemiBold
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            picker.applyTypedTime(timeInput.text)
            picker.doneClicked()
          }
        }
      }
    }

    // Quick time presets
    Flow {
      width: parent.width
      spacing: Style.space(4)

      Repeater {
        model: ["09:00", "12:00", "15:00", "18:00", "20:00", ""]
        Rectangle {
          required property string modelData
          readonly property bool active: picker.selectedTime === modelData
          width: qtTxt.implicitWidth + Style.space(9)
          height: Style.space(19)
          radius: Style.space(4)
          color: active ? picker.withAlpha(Qt.color("#14b8a6"), 0.26) : picker.withAlpha(picker.foreground, 0.05)
          border.width: 1
          border.color: active ? Qt.color("#14b8a6") : picker.borderCol

          Text {
            id: qtTxt
            anchors.centerIn: parent
            text: modelData === "" ? "Brak godz." : modelData
            color: active ? picker.foreground : picker.dim
            font.family: picker.fontFamily
            font.pixelSize: Style.font.caption - 2
            font.weight: active ? Font.DemiBold : Font.Normal
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (modelData !== "" && !picker.selectedDate) {
                picker.datePicked(Nlp.formatIso(Nlp.todayDate(picker.todayStr)))
              }
              picker.timePicked(modelData)
            }
          }
        }
      }
    }
  }
}
