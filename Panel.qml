import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "yosoymario.colab"
  ipcTarget: "yosoymario.colab"
  manageIpc: false

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.refresh(true) }
  }

  readonly property string bridgePath: decodeURIComponent(
    String(Qt.resolvedUrl("bin/omarchy-colab")).replace(/^file:\/\//, "")
  )

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property bool barVertical: root.bar ? root.bar.vertical === true : false

  readonly property bool autoRefreshSetting: root.setting("autoRefresh", false) === true
  property bool autoRefresh: autoRefreshSetting
  readonly property int refreshMs: Math.max(15, Number(root.setting("refreshSeconds", 60)) || 60) * 1000
  readonly property bool showGpuLabel: root.setting("showGpuLabel", true) === true

  onAutoRefreshSettingChanged: autoRefresh = autoRefreshSetting

  property var snap: null
  property var telemetryHistory: ({})
  property bool loading: false
  property bool pendingProbe: false
  property string actionMessage: ""
  property string stoppingSession: ""

  readonly property var sessions: snap && snap.sessions ? snap.sessions : []
  readonly property bool hasActiveSessions: sessions.length > 0
  readonly property bool signedIn: snap ? snap.signedIn === true : false
  readonly property bool installed: snap ? snap.installed === true : true
  readonly property string barText: barVertical ? "" : Model.barLabel(snap, showGpuLabel)

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function setAutoRefresh(enabled) {
    var next = enabled === true
    autoRefresh = next
    actionMessage = next ? "Auto refresh enabled" : "Manual refresh only"
    Quickshell.execDetached([
      "omarchy-bar", "set", root.moduleName, "autoRefresh", next ? "true" : "false", "--json"
    ])
    if (next && opened) refresh(true)
  }

  function refresh(probeVm) {
    if (snapshotProc.running) {
      if (probeVm) pendingProbe = true
      return
    }
    loading = true
    actionMessage = ""
    snapshotOut.buf = ""
    snapshotProc.command = probeVm
      ? [root.bridgePath, "snapshot", "--probe"]
      : [root.bridgePath, "snapshot"]
    snapshotProc.running = true
  }

  function runDetached(args, msg) {
    actionMessage = msg || ""
    Quickshell.execDetached([root.bridgePath].concat(args))
  }

  function stopSession(name) {
    if (!name || stopProc.running) return
    stoppingSession = name
    actionMessage = "Stopping " + Model.sanitize(name, 32) + "…"
    stopProc.command = [root.bridgePath, "stop", name]
    stopProc.running = true
  }

  onOpenedChanged: {
    if (opened) refresh(root.autoRefresh)
  }

  Component.onCompleted: {
    if (root.autoRefresh) refresh(false)
  }

  // Lightweight background poll (only runs when Auto refresh is toggled on).
  Timer {
    id: bgTimer
    interval: root.refreshMs
    repeat: true
    running: root.autoRefresh && !root.opened
    onTriggered: root.refresh(false)
  }

  // Live VM telemetry poll only while popup is open, Auto is on, AND a session is active.
  Timer {
    id: liveTimer
    interval: 15000
    repeat: true
    running: root.opened && root.hasActiveSessions && root.autoRefresh
    onTriggered: root.refresh(true)
  }

  Process {
    id: snapshotProc
    stdout: SplitParser {
      id: snapshotOut
      property string buf: ""
      splitMarker: ""
      onRead: function(chunk) {
        if (buf.length < 131072) buf += chunk
      }
    }
    onExited: function(exitCode) {
      root.loading = false
      var raw = snapshotOut.buf.trim()
      if (exitCode === 0 && raw.length > 0) {
        try {
          var parsed = JSON.parse(raw)
          // Preserve last probed telemetry when a lightweight (non-probe) refresh runs.
          if (!parsed.probed && root.snap && Array.isArray(root.snap.sessions) && Array.isArray(parsed.sessions)) {
            var prevByEp = {}
            for (var i = 0; i < root.snap.sessions.length; i++) {
              prevByEp[root.snap.sessions[i].endpoint] = root.snap.sessions[i]
            }
            for (var j = 0; j < parsed.sessions.length; j++) {
              var s = parsed.sessions[j]
              var prev = prevByEp[s.endpoint]
              if (prev && (!s.gpus || s.gpus.length === 0) && prev.gpus && prev.gpus.length > 0) {
                s.gpus = prev.gpus
                s.processes = prev.processes || []
                s.models = prev.models || []
                s.ramTotalGb = prev.ramTotalGb
                s.ramUsedGb = prev.ramUsedGb
              }
            }
          }
          root.snap = parsed
          if (parsed.probed) {
            root.telemetryHistory = Model.recordSamples(root.telemetryHistory, parsed.sessions, Date.now())
          }
        } catch (e) {
          root.actionMessage = "Failed to parse Colab status"
        }
      }
      if (root.pendingProbe) {
        root.pendingProbe = false
        root.refresh(true)
      }
    }
  }

  Process {
    id: stopProc
    onExited: function(exitCode) {
      root.stoppingSession = ""
      root.actionMessage = exitCode === 0 ? "Session stopped" : "Failed to stop session"
      root.refresh(false)
    }
  }

  BarIconButton {
    id: button
    anchors.left: parent.left
    anchors.top: parent.top
    anchors.bottom: parent.bottom
    width: implicitWidth
    bar: root.bar
    activeColor: root.accent
    useActiveColor: root.hasActiveSessions
    active: root.hasActiveSessions || root.opened
    dimmed: !root.hasActiveSessions && !root.opened
    fontFamily: root.fontFamily
    labelText: root.barText
    tooltipText: Model.tooltipSummary(root.snap)

    iconComponent: Component {
      Item {
        ColabIcon {
          anchors.centerIn: parent
          iconSize: Style.bar.iconSize
          color: root.hasActiveSessions ? root.barForeground : button.foreground
          accentColor: root.accent
          active: root.hasActiveSessions
        }
      }
    }

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.LeftButton) root.toggle()
      else if (buttonCode === Qt.RightButton) root.refresh(true)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(370))
    contentHeight: panel.fittedContentHeight(
      header.implicitHeight + bodyFlick.contentHeight + footer.implicitHeight + Style.space(28),
      panel.screenH > 0 ? panel.screenH * 0.78 : Style.space(560)
    )

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r" || t === "R") root.refresh(true)
        else if (t === "a" || t === "A") root.setAutoRefresh(!root.autoRefresh)
      }

      Column {
        id: header
        anchors.top: parent.top
        width: parent.width
        spacing: Style.space(10)

        PanelHero {
          width: parent.width
          title: "Google Colab"
          meta: Model.heroMeta(root.snap, root.loading)
          foreground: root.foreground
          fontFamily: root.fontFamily
          iconComponent: Component {
            ColabIcon {
              iconSize: Style.font.display
              color: root.foreground
              accentColor: root.accent
              active: root.hasActiveSessions
            }
          }
          trailingControl: Component {
            Row {
              spacing: Style.space(6)
              PanelActionButton {
                iconText: "󰑐"
                tooltipText: "Refresh & probe VM (R)"
                foreground: root.foreground
                fontFamily: root.fontFamily
                enabled: !root.loading
                onClicked: root.refresh(true)
              }
            }
          }
        }

        PanelSeparator {
          width: parent.width
          foreground: root.foreground
        }
      }

      Flickable {
        id: bodyFlick
        anchors.top: header.bottom
        anchors.topMargin: Style.space(10)
        anchors.bottom: footer.top
        anchors.bottomMargin: Style.space(10)
        width: parent.width
        contentWidth: width
        contentHeight: bodyCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: bodyCol
          width: parent.width
          spacing: Style.space(12)

          // Error / status banner
          BorderSurface {
            visible: (root.snap && root.snap.error !== "") || root.actionMessage !== ""
            width: parent.width
            implicitHeight: bannerText.implicitHeight + Style.space(12)
            radius: Style.cornerRadius
            color: Style.hoverFillFor(root.foreground, root.accent)
            borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

            Text {
              id: bannerText
              textFormat: Text.PlainText
              anchors.fill: parent
              anchors.margins: Style.space(6)
              text: root.actionMessage !== "" ? root.actionMessage : (root.snap ? Model.sanitize(root.snap.error, 160) : "")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }
          }

          // Not signed in state
          Column {
            visible: root.snap !== null && root.installed && !root.signedIn
            width: parent.width
            spacing: Style.space(10)

            Text {
              textFormat: Text.PlainText
              width: parent.width
              text: "Sign in once with Google Colab CLI to view your active runtimes, GPU VRAM, running models, and compute units."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
            }

            Row {
              spacing: Style.space(8)
              Button {
                text: "Sign in to Colab"
                iconText: "󰍂"
                bordered: true
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                onClicked: {
                  root.runDetached(["login"], "Opened sign-in terminal — click Refresh once done")
                  root.close()
                }
              }
              Button {
                text: "Refresh"
                bordered: true
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                onClicked: root.refresh(true)
              }
            }
          }

          // Signed in, no active runtimes
          Column {
            visible: root.signedIn && !root.hasActiveSessions
            width: parent.width
            spacing: Style.space(10)

            Text {
              textFormat: Text.PlainText
              width: parent.width
              text: "No active Colab sessions. Start a runtime below or attach from a notebook — this widget updates automatically."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
            }

            PanelSectionHeader {
              text: "START RUNTIME"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Flow {
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: ["T4", "L4", "A100", "CPU"]
                delegate: Button {
                  required property string modelData
                  text: modelData
                  iconText: modelData === "CPU" ? "󰍛" : "󰢮"
                  bordered: true
                  foreground: root.foreground
                  accent: root.accent
                  fontFamily: root.fontFamily
                  onClicked: {
                    root.runDetached(["start", modelData], "Starting " + modelData + " runtime…")
                    root.close()
                  }
                }
              }
            }
          }

          // Active sessions
          Repeater {
            model: root.sessions
            delegate: BorderSurface {
              id: sessionCard
              required property var modelData
              readonly property var gpuList: modelData.gpus || []
              readonly property var modelList: modelData.models || []
              readonly property var procList: modelData.processes || []

              width: bodyCol.width
              implicitHeight: cardCol.implicitHeight + Style.space(18)
              radius: Style.cornerRadius
              color: "transparent"
              borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

              Column {
                id: cardCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(9)
                spacing: Style.space(8)

                // Session title + action buttons
                RowLayout {
                  width: parent.width
                  spacing: Style.space(6)

                  Column {
                    Layout.fillWidth: true
                    spacing: Style.space(2)

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width
                      text: Model.sanitize(sessionCard.modelData.name, 36)
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      font.bold: true
                      elide: Text.ElideRight
                    }

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width
                      text: Model.shortAccel(sessionCard.modelData.accelerator)
                        + " · " + Model.sanitize(sessionCard.modelData.status, 28)
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }

                  PanelActionButton {
                    visible: sessionCard.modelData.tracked === true
                    iconText: "󰖟"
                    tooltipText: "Open in browser"
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    onClicked: {
                      root.runDetached(["open-browser", sessionCard.modelData.name], "Opening in browser…")
                      root.close()
                    }
                  }

                  PanelActionButton {
                    visible: sessionCard.modelData.tracked === true
                    iconText: "󰆍"
                    tooltipText: "Open SSH shell"
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    onClicked: {
                      root.runDetached(["open-ssh", sessionCard.modelData.name], "Opening SSH terminal…")
                      root.close()
                    }
                  }

                  PanelActionButton {
                    visible: sessionCard.modelData.tracked === true
                    iconText: "󰓛"
                    tooltipText: "Stop runtime"
                    foreground: root.foreground
                    hoverColor: root.urgent
                    fontFamily: root.fontFamily
                    enabled: root.stoppingSession !== sessionCard.modelData.name
                    onClicked: root.stopSession(sessionCard.modelData.name)
                  }
                }

                // Quick probe callout when opened in Manual mode before first GPU probe
                RowLayout {
                  visible: sessionCard.modelData.tracked === true && sessionCard.gpuList.length === 0 && !sessionCard.modelData.probeError
                  width: parent.width
                  spacing: Style.space(8)

                  Text {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    text: root.loading ? "Probing Colab VM…" : "Click Probe GPU for live VRAM, charts & models"
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.Wrap
                  }

                  Button {
                    text: "Probe GPU"
                    iconText: "󰢮"
                    bordered: true
                    foreground: root.foreground
                    accent: root.accent
                    fontFamily: root.fontFamily
                    enabled: !root.loading
                    onClicked: root.refresh(true)
                  }
                }

                // Live GPU Util & VRAM Sparklines (populated across probes)
                RowLayout {
                  id: sparkRow
                  readonly property var hist: root.telemetryHistory && root.telemetryHistory[sessionCard.modelData.name]
                    ? root.telemetryHistory[sessionCard.modelData.name] : null
                  readonly property var gpu0: sessionCard.gpuList.length > 0 ? sessionCard.gpuList[0] : null
                  visible: gpu0 !== null && hist !== null && ((hist.util && hist.util.length > 0) || (hist.vram && hist.vram.length > 0))
                  width: parent.width
                  spacing: Style.space(8)

                  Sparkline {
                    Layout.fillWidth: true
                    label: "GPU UTIL"
                    valueText: sparkRow.gpu0 && typeof sparkRow.gpu0.utilPct === "number" ? sparkRow.gpu0.utilPct + "%" : "—"
                    values: sparkRow.hist && sparkRow.hist.util ? sparkRow.hist.util : []
                    minVal: 0
                    maxVal: 100
                    foreground: root.foreground
                    accent: root.accent
                    fontFamily: root.fontFamily
                  }

                  Sparkline {
                    Layout.fillWidth: true
                    label: "VRAM"
                    valueText: sparkRow.gpu0 ? Model.vramPct(sparkRow.gpu0) + "%" : "—"
                    values: sparkRow.hist && sparkRow.hist.vram ? sparkRow.hist.vram : []
                    minVal: 0
                    maxVal: 100
                    foreground: root.foreground
                    accent: root.accent
                    fontFamily: root.fontFamily
                  }
                }

                // GPU telemetry rows (VRAM bar + GPU util bar + temp/power chips)
                Repeater {
                  model: sessionCard.gpuList
                  delegate: Column {
                    required property var modelData
                    width: cardCol.width
                    spacing: Style.space(5)

                    RowLayout {
                      width: parent.width
                      Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: Model.sanitize(modelData.name, 40)
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: true
                        elide: Text.ElideRight
                      }
                      Text {
                        textFormat: Text.PlainText
                        text: (typeof modelData.tempC === "number" ? "󰔏 " + modelData.tempC + "°C" : "")
                          + (Model.powerLabel(modelData) !== "" ? "  󱐋 " + Model.powerLabel(modelData) : "")
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }

                    // VRAM meter
                    RowLayout {
                      width: parent.width
                      Text {
                        textFormat: Text.PlainText
                        text: "VRAM"
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                      Item { Layout.fillWidth: true }
                      Text {
                        textFormat: Text.PlainText
                        text: Model.vramLabel(modelData) + " (" + Model.vramPct(modelData) + "%)"
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }

                    Rectangle {
                      width: parent.width
                      height: Style.space(5)
                      radius: Style.space(2)
                      color: Style.hoverFillFor(root.foreground, root.accent)

                      Rectangle {
                        height: parent.height
                        radius: parent.radius
                        width: Math.max(parent.width * Model.ratio(modelData.usedMiB, modelData.totalMiB), 0)
                        color: root.accent
                        Behavior on width {
                          NumberAnimation {
                            duration: Style.duration(180)
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Style.easeOut
                          }
                        }
                      }
                    }

                    // GPU utilization meter
                    RowLayout {
                      visible: typeof modelData.utilPct === "number"
                      width: parent.width
                      Text {
                        textFormat: Text.PlainText
                        text: "Compute"
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                      Item { Layout.fillWidth: true }
                      Text {
                        textFormat: Text.PlainText
                        text: (typeof modelData.utilPct === "number" ? modelData.utilPct + "%" : "—")
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }

                    Rectangle {
                      visible: typeof modelData.utilPct === "number"
                      width: parent.width
                      height: Style.space(5)
                      radius: Style.space(2)
                      color: Style.hoverFillFor(root.foreground, root.accent)

                      Rectangle {
                        height: parent.height
                        radius: parent.radius
                        width: Math.max(parent.width * Model.ratio(modelData.utilPct, 100), 0)
                        color: root.foreground
                        opacity: 0.8
                        Behavior on width {
                          NumberAnimation {
                            duration: Style.duration(180)
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Style.easeOut
                          }
                        }
                      }
                    }
                  }
                }

                // VM System RAM meter (when probed)
                Column {
                  visible: typeof sessionCard.modelData.ramTotalGb === "number" && sessionCard.modelData.ramTotalGb > 0
                  width: parent.width
                  spacing: Style.space(4)

                  RowLayout {
                    width: parent.width
                    Text {
                      textFormat: Text.PlainText
                      text: "System RAM"
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                      textFormat: Text.PlainText
                      text: (sessionCard.modelData.ramUsedGb !== null ? sessionCard.modelData.ramUsedGb.toFixed(1) : "—")
                        + " / " + (sessionCard.modelData.ramTotalGb !== null ? sessionCard.modelData.ramTotalGb.toFixed(1) : "—") + " GB"
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }

                  Rectangle {
                    width: parent.width
                    height: Style.space(4)
                    radius: Style.space(2)
                    color: Style.hoverFillFor(root.foreground, root.accent)

                    Rectangle {
                      height: parent.height
                      radius: parent.radius
                      width: Math.max(parent.width * Model.ratio(sessionCard.modelData.ramUsedGb, sessionCard.modelData.ramTotalGb), 0)
                      color: root.dim
                      Behavior on width {
                        NumberAnimation {
                          duration: Style.duration(180)
                          easing.type: Easing.Bezier
                          easing.bezierCurve: Style.easeOut
                        }
                      }
                    }
                  }
                }

                // Detected inference model servers (with tok/s, tokens, KV cache & speed sparkline)
                Column {
                  visible: sessionCard.modelList.length > 0
                  width: parent.width
                  spacing: Style.space(6)

                  PanelSectionHeader {
                    text: "RUNNING MODELS"
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                  }

                  Repeater {
                    model: sessionCard.modelList
                    delegate: BorderSurface {
                      id: modelCard
                      required property var modelData
                      readonly property string mKey: modelData.port + ":" + modelData.id
                      readonly property var mHist: root.telemetryHistory
                        && root.telemetryHistory[sessionCard.modelData.name]
                        && root.telemetryHistory[sessionCard.modelData.name].models
                        ? root.telemetryHistory[sessionCard.modelData.name].models[mKey] : null
                      readonly property string metricsText: Model.modelMetricsLine(modelData, mHist ? mHist.tps : 0)

                      width: cardCol.width
                      implicitHeight: modelCol.implicitHeight + Style.space(12)
                      radius: Style.cornerRadius
                      color: Style.hoverFillFor(root.foreground, root.accent)
                      borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                      Column {
                        id: modelCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Style.space(6)
                        spacing: Style.space(4)

                        Text {
                          textFormat: Text.PlainText
                          width: parent.width
                          text: Model.sanitize(modelCard.modelData.id, 64)
                          color: root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          font.bold: true
                          elide: Text.ElideRight
                        }

                        Text {
                          textFormat: Text.PlainText
                          width: parent.width
                          text: Model.modelDetail(modelCard.modelData)
                          color: root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                        }

                        Text {
                          textFormat: Text.PlainText
                          visible: modelCard.metricsText !== ""
                          width: parent.width
                          text: "󱐌 " + modelCard.metricsText
                          color: root.accent
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          font.bold: true
                          elide: Text.ElideRight
                        }

                        // KV cache usage bar (vLLM / SGLang)
                        Column {
                          visible: typeof modelCard.modelData.kvCachePct === "number"
                          width: parent.width
                          spacing: Style.space(2)

                          RowLayout {
                            width: parent.width
                            Text {
                              textFormat: Text.PlainText
                              text: "KV Cache"
                              color: root.dim
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                              textFormat: Text.PlainText
                              text: (typeof modelCard.modelData.kvCachePct === "number" ? modelCard.modelData.kvCachePct.toFixed(1) + "%" : "")
                              color: root.dim
                              font.family: root.fontFamily
                              font.pixelSize: Style.font.caption
                            }
                          }

                          Rectangle {
                            width: parent.width
                            height: Style.space(4)
                            radius: Style.space(2)
                            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.14)

                            Rectangle {
                              height: parent.height
                              radius: parent.radius
                              width: Math.max(parent.width * Model.ratio(modelCard.modelData.kvCachePct, 100), 0)
                              color: root.accent
                            }
                          }
                        }

                        Sparkline {
                          visible: modelCard.mHist && modelCard.mHist.tpsSeries && modelCard.mHist.tpsSeries.length > 0
                          width: parent.width
                          chartHeight: Style.space(26)
                          label: "THROUGHPUT"
                          valueText: modelCard.mHist && modelCard.mHist.tps > 0 ? Model.formatSpeed(modelCard.mHist.tps) : "idle"
                          values: modelCard.mHist && modelCard.mHist.tpsSeries ? modelCard.mHist.tpsSeries : []
                          minVal: 0
                          autoScale: true
                          foreground: root.foreground
                          accent: root.accent
                          fontFamily: root.fontFamily
                        }
                      }
                    }
                  }
                }

                // Active GPU compute processes (PyTorch, vLLM, Diffusers, etc.)
                Column {
                  visible: sessionCard.procList.length > 0
                  width: parent.width
                  spacing: Style.space(3)

                  PanelSectionHeader {
                    text: "GPU PROCESSES"
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                  }

                  Repeater {
                    model: sessionCard.procList
                    delegate: RowLayout {
                      required property var modelData
                      width: cardCol.width
                      Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: Model.sanitize(modelData.name, 40) + " (pid " + modelData.pid + ")"
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }
                      Text {
                        textFormat: Text.PlainText
                        text: Model.formatMiB(modelData.usedMiB)
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                }

                // Probe error note (non-fatal)
                Text {
                  textFormat: Text.PlainText
                  visible: sessionCard.modelData.probeError && sessionCard.modelData.probeError !== ""
                  width: parent.width
                  text: "Telemetry: " + Model.sanitize(sessionCard.modelData.probeError, 120)
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                }
              }
            }
          }
        }
      }

      Column {
        id: footer
        anchors.bottom: parent.bottom
        width: parent.width
        spacing: Style.space(8)

        PanelSeparator {
          width: parent.width
          foreground: root.foreground
        }

        RowLayout {
          width: parent.width
          spacing: Style.space(8)

          Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            text: {
              if (!root.signedIn) return "Not signed in"
              if (root.snap && root.snap.usage && typeof root.snap.usage.balance === "number") {
                var s = root.snap.usage.balance.toFixed(2) + " CU"
                if (typeof root.snap.usage.rateHourly === "number" && root.snap.usage.rateHourly > 0)
                  s += " · " + root.snap.usage.rateHourly.toFixed(2) + "/hr"
                return s
              }
              return root.loading ? "Refreshing…" : "Connected"
            }
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Text {
            textFormat: Text.PlainText
            text: root.autoRefresh ? "Auto" : "Manual"
            color: root.autoRefresh ? root.foreground : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          ToggleSwitch {
            checked: root.autoRefresh
            foreground: root.foreground
            accent: root.accent
            onToggled: root.setAutoRefresh(!root.autoRefresh)
          }

          PanelActionButton {
            iconText: "󰑐"
            tooltipText: "Manual refresh & probe GPU (R)"
            foreground: root.foreground
            fontFamily: root.fontFamily
            enabled: !root.loading
            onClicked: root.refresh(true)
          }
        }
      }
    }
  }
}
