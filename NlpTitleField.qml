import QtQuick
import QtQuick.Controls
import qs.Commons

// NlpTitleField — native TextField with Todoist-style live inline highlight pills
// directly behind detected date / priority / #label tokens as you type.
TextField {
  id: field
  property var nlpTokens: []
  property color foreground: Qt.color("#e5e7eb")
  property color urgent: Qt.color("#ef4444")
  property color borderCol: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.20)
  property string fontFamily: Style.font.family

  signal tokenDismissed(string tokenText)

  // Todoist-style Backspace: first Backspace inside/at-end of a highlighted
  // date or time token cancels the highlight & keeps the literal text intact.
  Keys.onPressed: function(ev) {
    if (ev.key === Qt.Key_Backspace && !(ev.modifiers & Qt.ControlModifier) && selectedText.length === 0) {
      var pos = cursorPosition
      for (var i = 0; i < nlpTokens.length; i++) {
        var tok = nlpTokens[i]
        if ((tok.kind === "date" || tok.kind === "time") && pos > tok.start && pos <= tok.end) {
          ev.accepted = true
          tokenDismissed(tok.text.toLowerCase())
          return
        }
      }
    }
  }

  function withAlpha(c, a) {
    return Qt.rgba(c.r, c.g, c.b, a)
  }

  function tokenFill(kind, val) {
    if (kind === "date") return withAlpha(urgent, 0.26)
    if (kind === "time") return withAlpha(Qt.color("#14b8a6"), 0.28)
    if (kind === "priority") {
      if (val === "p1") return withAlpha(urgent, 0.28)
      if (val === "p2") return withAlpha(Qt.color("#f59e0b"), 0.28)
      if (val === "p3") return withAlpha(Qt.color("#60a5fa"), 0.28)
      return withAlpha(foreground, 0.18)
    }
    return withAlpha(Qt.color("#a78bfa"), 0.26) // #label
  }

  function tokenBorder(kind, val) {
    if (kind === "date") return withAlpha(urgent, 0.70)
    if (kind === "time") return withAlpha(Qt.color("#14b8a6"), 0.78)
    if (kind === "priority") {
      if (val === "p1") return urgent
      if (val === "p2") return Qt.color("#f59e0b")
      if (val === "p3") return Qt.color("#60a5fa")
      return withAlpha(foreground, 0.45)
    }
    return withAlpha(Qt.color("#a78bfa"), 0.75)
  }

  color: foreground
  placeholderTextColor: withAlpha(foreground, 0.55)
  font.family: fontFamily
  font.pixelSize: Style.font.body
  leftPadding: Style.space(8)
  rightPadding: Style.space(8)
  topPadding: Style.space(6)
  bottomPadding: Style.space(6)
  selectByMouse: true

  background: Rectangle {
    color: field.withAlpha(field.foreground, 0.06)
    radius: Style.space(5)
    border.width: 1
    border.color: field.activeFocus ? field.urgent : field.borderCol
    clip: true

    // Inline Todoist-style highlight spans positioned via TextMetrics
    Item {
      anchors.fill: parent
      anchors.leftMargin: field.leftPadding
      anchors.rightMargin: field.rightPadding
      clip: true

      Repeater {
        model: field.nlpTokens
        Item {
          id: tokWrap
          required property var modelData

          TextMetrics {
            id: preM
            font: field.font
            text: field.text.slice(0, tokWrap.modelData.start)
          }
          TextMetrics {
            id: tokM
            font: field.font
            text: field.text.slice(tokWrap.modelData.start, tokWrap.modelData.end)
          }

          Rectangle {
            x: Math.round(preM.advanceWidth) - 2
            y: Math.round((parent.height - (tokM.tightBoundingRect.height + 6)) / 2)
            width: Math.max(8, Math.round(tokM.advanceWidth) + 4)
            height: Math.min(parent.height - 4, Math.max(Style.space(16), Math.round(tokM.height) + 2))
            radius: Style.space(3)
            color: field.tokenFill(tokWrap.modelData.kind, tokWrap.modelData.value)
            border.width: 1
            border.color: field.tokenBorder(tokWrap.modelData.kind, tokWrap.modelData.value)
          }
        }
      }
    }
  }
}
