import QtQuick

// Interlocking "CO" loops inspired by Google Colab's mark.
Item {
  id: root

  property real iconSize: 16
  property color color: "#ffffff"
  property color accentColor: "#f9ab00"
  property bool active: false

  implicitWidth: iconSize
  implicitHeight: iconSize
  width: iconSize
  height: iconSize

  Canvas {
    id: canvas
    anchors.fill: parent
    antialiasing: true

    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var w = width
      var h = height
      var stroke = Math.max(1.6, Math.min(w, h) * 0.14)
      var r = Math.min(w, h) * 0.25
      var cy = h * 0.5
      var leftX = w * 0.34
      var rightX = w * 0.66

      ctx.lineWidth = stroke
      ctx.lineCap = "round"

      // Left open C loop
      ctx.strokeStyle = root.active ? root.accentColor : root.color
      ctx.beginPath()
      ctx.arc(leftX, cy, r, Math.PI * 0.22, Math.PI * 1.78, false)
      ctx.stroke()

      // Right full O loop
      ctx.strokeStyle = root.color
      ctx.beginPath()
      ctx.arc(rightX, cy, r, 0, Math.PI * 2, false)
      ctx.stroke()
    }
  }

  onColorChanged: canvas.requestPaint()
  onAccentColorChanged: canvas.requestPaint()
  onActiveChanged: canvas.requestPaint()
  onWidthChanged: canvas.requestPaint()
  onHeightChanged: canvas.requestPaint()
}
