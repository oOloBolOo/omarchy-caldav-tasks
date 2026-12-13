import QtQuick
import QtQuick.Layouts
import qs.Commons
import "NlpParser.js" as Nlp

Rectangle {
  id: picker
  property string selectedDate: "" // YYYY-MM-DD or ""
  property string todayStr: ""
  property color foreground: Qt.color("#e5e7eb")
  property color urgent: Qt.color("#ef4444")
  property color dim: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.58)
  property color borderCol: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.20)
  property string fontFamily: Style.font.family

  signal datePicked(string isoDate)

  function withAlpha(c, a) {
    return Qt.rgba(c.r, c.g, c.b, a)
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
    // Monday = 0 ... Sunday = 6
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

    // Quick presets row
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
            onClicked: picker.datePicked(targetIso)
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
          height: Style.space(23)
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
  }
}
