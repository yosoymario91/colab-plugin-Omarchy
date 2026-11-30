import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Compact themed area + line sparkline chart inspired by omarchy-local-ai.
// Repaints only when `values`, colors, or dimensions change (no animation loop).
BorderSurface {
  id: root

  property string label: ""
  property string valueText: ""
  property var values: []
  property real minVal: 0
  property real maxVal: 100
  property bool autoScale: false
  property color foreground: Commons.Color.foreground
  property color accent: Commons.Color.accent
  property string fontFamily: Style.font.family
  property real chartHeight: Style.space(34)

  readonly property color dim: Qt.darker(foreground, 1.55)

  implicitHeight: headerRow.implicitHeight + chartHeight + Style.space(14)
  radius: Style.cornerRadius
  color: "transparent"
  borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

  Row {
    id: headerRow
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.leftMargin: Style.space(7)
    anchors.rightMargin: Style.space(7)
    anchors.topMargin: Style.space(5)

    Text {
      id: lblText
      textFormat: Text.PlainText
      text: root.label
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      width: Math.max(0, parent.width - valText.implicitWidth - Style.space(4))
      elide: Text.ElideRight
    }

    Text {
      id: valText
      textFormat: Text.PlainText
      text: root.valueText
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  Canvas {
    id: canvas
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: headerRow.bottom
    anchors.bottom: parent.bottom
    anchors.leftMargin: Style.space(6)
    anchors.rightMargin: Style.space(6)
    anchors.topMargin: Style.space(4)
    anchors.bottomMargin: Style.space(5)
    antialiasing: true

    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var w = width
      var h = height
      if (w <= 2 || h <= 2) return

      // Subtle mid-level reference rule.
      ctx.strokeStyle = Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)
      ctx.lineWidth = 1
      ctx.beginPath()
      ctx.moveTo(0, Math.round(h * 0.5) + 0.5)
      ctx.lineTo(w, Math.round(h * 0.5) + 0.5)
      ctx.stroke()

      var pts = root.values || []
      if (pts.length === 0) return

      var lo = root.minVal
      var hi = root.maxVal
      if (root.autoScale) {
        hi = 1
        for (var i = 0; i < pts.length; i++) {
          if (pts[i] > hi) hi = pts[i]
        }
        hi = hi * 1.15
      }
      var span = Math.max(0.0001, hi - lo)
      var padY = 2
      var plotH = Math.max(2, h - padY * 2)

      function yFor(v) {
        var norm = Math.max(0, Math.min(1, (v - lo) / span))
        return padY + plotH * (1 - norm)
      }

      // Single sample: draw a horizontal baseline + end dot.
      var coords = []
      if (pts.length === 1) {
        var y0 = yFor(pts[0])
        coords.push({ x: 0, y: y0 })
        coords.push({ x: w - 2, y: y0 })
      } else {
        var step = (w - 2) / (pts.length - 1)
        for (var j = 0; j < pts.length; j++) {
          coords.push({ x: j * step, y: yFor(pts[j]) })
        }
      }

      // Soft vertical gradient fill under the curve.
      var grad = ctx.createLinearGradient(0, 0, 0, h)
      grad.addColorStop(0, Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.28))
      grad.addColorStop(1, Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.02))
      ctx.fillStyle = grad
      ctx.beginPath()
      ctx.moveTo(coords[0].x, h)
      for (var k = 0; k < coords.length; k++) ctx.lineTo(coords[k].x, coords[k].y)
      ctx.lineTo(coords[coords.length - 1].x, h)
      ctx.closePath()
      ctx.fill()

      // Crisp line stroke.
      ctx.strokeStyle = root.accent
      ctx.lineWidth = 1.6
      ctx.lineJoin = "round"
      ctx.lineCap = "round"
      ctx.beginPath()
      ctx.moveTo(coords[0].x, coords[0].y)
      for (var m = 1; m < coords.length; m++) ctx.lineTo(coords[m].x, coords[m].y)
      ctx.stroke()

      // Live tip dot.
      var last = coords[coords.length - 1]
      ctx.fillStyle = root.accent
      ctx.beginPath()
      ctx.arc(last.x, last.y, 2.3, 0, Math.PI * 2, false)
      ctx.fill()
    }
  }

  onValuesChanged: canvas.requestPaint()
  onForegroundChanged: canvas.requestPaint()
  onAccentChanged: canvas.requestPaint()
  onWidthChanged: canvas.requestPaint()
  onHeightChanged: canvas.requestPaint()
}
