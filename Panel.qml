import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "ozdil.omacom-news"
  ipcTarget: "ozdil.omacom-news"
  manageIpc: false

  // ---- Theme & layout tokens (Omarchy 4.6 / Qt 6.12)
  readonly property bool vertical: bar ? bar.vertical === true : false
  readonly property real barSize: (bar && bar.barSize) ? bar.barSize : (Style.bar.height || 30)
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color background: bar ? bar.background : Commons.Color.background
  readonly property color popupBackground: (Commons.Color.popups && Commons.Color.popups.background) ? Commons.Color.popups.background : Commons.Color.background
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: (bar && bar.urgent) ? bar.urgent : Commons.Color.urgent
  readonly property color warning: (Commons.Color.warning !== undefined && Commons.Color.warning !== null) ? Commons.Color.warning : root.urgent
  readonly property color textSecondary: Util.alpha(root.foreground, 0.85)
  readonly property color textTertiary: Util.alpha(root.foreground, 0.65)
  readonly property color subtleFill: Util.alpha(root.foreground, 0.06)
  readonly property color hoverFill: bar ? Style.hoverFillFor(bar.foreground, Commons.Color.accent) : Util.alpha(root.foreground, 0.08)
  readonly property color selectedFill: bar ? Style.selectedFillFor(bar.foreground, Commons.Color.accent) : Util.alpha(root.accent, 0.16)
  readonly property string fontFamily: (bar && bar.fontFamily) || Style.font.family || "JetBrainsMono Nerd Font"
  readonly property color barIconColor: (root.unreadCount > 0 || root.opened) ? root.barForeground : Util.alpha(root.barForeground, 0.68)

  implicitWidth: root.vertical ? root.barSize : (button.implicitWidth > 0 ? button.implicitWidth : (Style.bar.iconSlot || Style.space(28)))
  implicitHeight: root.vertical ? (button.implicitHeight > 0 ? button.implicitHeight : (Style.bar.iconSlot || Style.space(28))) : root.barSize

  // ---- Feed & system state
  property int totalCount: 0
  property int unreadCount: 0
  property string installedVersion: ""
  property string latestRelease: ""
  property bool isSystemUpdated: true
  property string latestTitle: ""
  property string latestDate: ""
  property var articles: []
  property bool isLoading: false
  property bool hasLoaded: false
  property string loadError: ""
  property string lastActionArg: ""
  property bool engineReady: false
  property bool setupRunning: false
  property bool missingBinary: false
  property string setupError: ""

  // "ALL", "NEWS", "RELEASE", "FOUNDATION", "DISTRO", "ECOSYSTEM"
  property string currentCategory: "ALL"
  property bool showAboutModal: false
  property bool showReaderModal: false
  property var activeArticle: null
  property int selectedIndex: 0
  property bool cursorActive: false
  property string toastMessage: ""
  property bool showToast: false

  readonly property string configBaseDir: {
    var xdg = Quickshell.env("XDG_CONFIG_HOME")
    if (xdg) return xdg
    var home = Quickshell.env("HOME")
    return home ? (home + "/.config") : ""
  }
  readonly property string manifestPath: decodeURIComponent(Qt.resolvedUrl("manifest.json").toString().replace(/^file:\/\//, ""))
  readonly property string manifestFallbackPath: root.configBaseDir ? (root.configBaseDir + "/omarchy/plugins/ozdil.omacom-news/manifest.json") : ""

  property string pluginName: "OmaNews"
  property string pluginVersion: "1.5.1"
  property string pluginDescription: "Official Omarchy news dispatches, distro releases, category filters, and in-app ReaderModal."
  property string pluginAuthor: "Ozan Özdil (ozdil)"
  property string pluginLicense: "MIT"
  property bool pluginVerified: false

  readonly property var filteredArticles: {
    if (!root.articles || root.articles.length === 0) return []
    if (currentCategory === "ALL") return root.articles
    if (currentCategory === "RELEASE") {
      return root.articles.filter(function(a) { return a && a.category === "Release" })
    }
    if (currentCategory === "FOUNDATION") {
      return root.articles.filter(function(a) { return a && a.category === "Foundation" })
    }
    if (currentCategory === "DISTRO") {
      return root.articles.filter(function(a) { return a && a.category === "Distro" })
    }
    if (currentCategory === "ECOSYSTEM") {
      return root.articles.filter(function(a) { return a && (a.category === "Ecosystem" || a.category === "Community") })
    }
    if (currentCategory === "NEWS") {
      return root.articles.filter(function(a) { return a && a.category !== "Release" })
    }
    return root.articles
  }

  readonly property var displayedArticles: root.filteredArticles ? root.filteredArticles.slice(0, 20) : []

  function loadManifest(rawJson) {
    try {
      if (!rawJson || String(rawJson).trim() === "") return
      var parsed = JSON.parse(rawJson)
      if (!parsed || typeof parsed !== "object") return
      if (parsed.name) root.pluginName = String(parsed.name)
      if (parsed.version) root.pluginVersion = String(parsed.version)
      if (parsed.description) root.pluginDescription = String(parsed.description)
      if (parsed.author) root.pluginAuthor = String(parsed.author)
      if (parsed.license) root.pluginLicense = String(parsed.license)
      root.pluginVerified = parsed.verified === true
    } catch (e) {}
  }

  function isSafeHttpsUrl(rawUrl) {
    if (typeof rawUrl !== "string") return false
    var u = rawUrl.trim()
    if (u.length === 0 || u.length > 2048) return false
    if (/[\s\x00-\x1f\x7f-\x9f\xa0\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff\\]/.test(u)) return false
    var m = u.match(/^https:\/\/([a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?)(?::(\d{1,5}))?(?:[/?#].*)?$/i)
    if (!m) return false
    if (m[1].indexOf("..") !== -1) return false
    if (m[2]) {
      var port = parseInt(m[2], 10)
      if (isNaN(port) || port < 1 || port > 65535) return false
    }
    return true
  }

  function urlHost(rawUrl) {
    if (!root.isSafeHttpsUrl(rawUrl)) return ""
    var m = String(rawUrl).trim().match(/^https:\/\/([^/?#:]+)/i)
    return m ? m[1] : ""
  }

  function safeOpenUrl(rawUrl) {
    if (!root.isSafeHttpsUrl(rawUrl)) {
      root.triggerToast("Invalid or non-HTTPS URL blocked")
      return false
    }
    Qt.openUrlExternally(String(rawUrl).trim())
    return true
  }

  function selectCategory(catId) {
    root.currentCategory = catId
    root.selectedIndex = 0
    root.cursorActive = false
    if (feedFlick) feedFlick.contentY = 0
  }

  function ensureCursorVisible() {
    if (!feedFlick || !root.cursorActive) return
    var item = articleRepeater.itemAt(root.selectedIndex)
    if (!item) return
    var pt = item.mapToItem(panelColumn, 0, 0)
    var top = pt.y
    var bottom = top + item.height
    if (top < feedFlick.contentY) {
      feedFlick.contentY = Math.max(0, top)
    } else if (bottom > feedFlick.contentY + feedFlick.height) {
      var maxY = Math.max(0, feedFlick.contentHeight - feedFlick.height)
      feedFlick.contentY = Math.min(maxY, bottom - feedFlick.height)
    }
  }

  function moveCursor(dy) {
    var len = root.displayedArticles ? root.displayedArticles.length : 0
    if (len === 0) return
    if (!root.cursorActive) {
      root.cursorActive = true
      root.selectedIndex = 0
      Qt.callLater(root.ensureCursorVisible)
      return
    }
    var next = root.selectedIndex + dy
    if (next < 0) next = 0
    if (next >= len) next = len - 1
    root.selectedIndex = next
    Qt.callLater(root.ensureCursorVisible)
  }

  function triggerToast(msg) {
    root.toastMessage = msg
    root.showToast = true
    toastTimer.restart()
  }

  function copyArticleUrl(url) {
    if (!root.isSafeHttpsUrl(url)) {
      root.triggerToast("Invalid or non-HTTPS URL blocked")
      return
    }
    if (root.sendCmd("--copy-url", String(url).trim())) {
      root.triggerToast("URL copied to clipboard")
    }
  }

  function copySelectedUrl() {
    if (root.showReaderModal && root.activeArticle && root.activeArticle.url) {
      root.copyArticleUrl(root.activeArticle.url)
      return
    }
    if (!root.displayedArticles || root.displayedArticles.length === 0) return
    var idx = Math.max(0, Math.min(root.selectedIndex, root.displayedArticles.length - 1))
    var art = root.displayedArticles[idx]
    if (art && art.url) root.copyArticleUrl(art.url)
  }

  function openArticleReader(art) {
    if (!art) return
    root.activeArticle = art
    root.showReaderModal = true
    if (readerBodyFlick) readerBodyFlick.contentY = 0
    if (root.engineReady && art.id && !art.is_read) {
      root.markArticleReadLocally(art.id)
      root.sendCmd("--mark-read-single", art.id)
    }
  }

  function activateSelected() {
    if (root.showReaderModal || root.showAboutModal) return
    if (!root.displayedArticles || root.displayedArticles.length === 0) return
    var idx = Math.max(0, Math.min(root.selectedIndex, root.displayedArticles.length - 1))
    root.openArticleReader(root.displayedArticles[idx])
  }

  function openSelectedExternally() {
    if (root.showReaderModal && root.activeArticle && root.activeArticle.url) {
      root.safeOpenUrl(root.activeArticle.url)
      return
    }
    if (!root.displayedArticles || root.displayedArticles.length === 0) return
    var idx = Math.max(0, Math.min(root.selectedIndex, root.displayedArticles.length - 1))
    var art = root.displayedArticles[idx]
    if (art && art.url && root.safeOpenUrl(art.url)) {
      if (root.engineReady && art.id && !art.is_read) {
        root.markArticleReadLocally(art.id)
        root.sendCmd("--mark-read-single", art.id)
      }
    }
  }

  function markArticleReadLocally(articleId) {
    if (!root.articles || !articleId) return
    var changed = false
    var updated = []
    for (var i = 0; i < root.articles.length; i++) {
      var item = root.articles[i]
      if (item && item.id === articleId && !item.is_read) {
        var copy = Object.assign({}, item, { is_read: true })
        updated.push(copy)
        changed = true
      } else {
        updated.push(item)
      }
    }
    if (changed) {
      root.articles = updated
      root.unreadCount = Math.max(0, root.unreadCount - 1)
    }
  }

  readonly property string engineHelper: decodeURIComponent(Qt.resolvedUrl("bin/omacomnews-engine").toString().replace(/^file:\/\//, ""))
  readonly property string engineInstaller: decodeURIComponent(Qt.resolvedUrl("scripts/install-engine.sh").toString().replace(/^file:\/\//, ""))

  function ensureEngine() {
    if (setupProc.running) return
    root.setupRunning = true
    root.isLoading = true
    root.setupError = ""
    root.loadError = ""
    setupProc.running = true
  }

  function retrySetup() {
    if (setupProc.running) return
    root.missingBinary = false
    root.ensureEngine()
  }

  function handleMissingEngine(message) {
    root.engineReady = false
    root.missingBinary = true
    root.isLoading = false
    root.hasLoaded = true
    root.setupError = message || "omacomnews-engine is missing. Click Retry to reinstall."
    root.loadError = root.setupError
  }

  function refreshFeed() {
    if (!root.engineReady) {
      if (!root.setupRunning) root.retrySetup()
      return
    }
    if (engineProc.running) return
    root.isLoading = true
    root.loadError = ""
    engineProc.running = true
  }

  function sendCmd(arg, param) {
    if (!root.engineReady) {
      root.triggerToast(root.setupRunning ? "Installing engine..." : "Engine is not ready. Click Retry.")
      return false
    }
    if (actionProc.running) return false
    root.lastActionArg = arg
    if (param !== undefined && param !== null && String(param) !== "") {
      actionProc.command = ["/bin/sh", "-c", 'exec "$@"', "sh", root.engineHelper, arg, String(param)]
    } else {
      actionProc.command = ["/bin/sh", "-c", 'exec "$@"', "sh", root.engineHelper, arg]
    }
    actionProc.running = true
    return true
  }

  onOpenedChanged: {
    if (root.opened) {
      root.selectedIndex = 0
      root.cursorActive = false
      if (root.engineReady) root.refreshFeed()
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    }
  }

  IpcHandler {
    target: "ozdil.omacom-news"
    function open() { root.open() }
    function close() { root.close() }
    function toggle() { root.toggle() }
    function refresh() { root.refreshFeed() }
  }

  Process {
    id: setupProc
    command: ["/usr/bin/timeout", "--kill-after=5", "180", "/bin/sh", root.engineInstaller, "--ensure"]
    property string stderrBuf: ""
    onStarted: {
      stderrBuf = ""
      root.setupRunning = true
      root.isLoading = true
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        setupProc.stderrBuf = String(text || "").slice(0, 1024).trim()
      }
    }
    onExited: function(exitCode) {
      root.setupRunning = false
      if (exitCode === 0) {
        root.engineReady = true
        root.missingBinary = false
        root.setupError = ""
        root.loadError = ""
        root.refreshFeed()
        return
      }
      var msg = ""
      if (exitCode === 124 || exitCode === 137) {
        msg = "Engine installation timed out. Check your connection and click Retry."
      } else if (setupProc.stderrBuf !== "") {
        msg = setupProc.stderrBuf
      } else {
        msg = "Engine installation failed (" + exitCode + "). Click Retry to try again."
      }
      root.engineReady = false
      root.missingBinary = true
      root.isLoading = false
      root.hasLoaded = true
      root.setupError = msg
      root.loadError = msg
    }
  }

  Process {
    id: engineProc
    command: ["/bin/sh", "-c", 'exec "$@"', "sh", root.engineHelper, "--json"]
    property string stdoutBuf: ""
    property string stderrBuf: ""
    onStarted: {
      stdoutBuf = ""
      stderrBuf = ""
      root.isLoading = true
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        engineProc.stdoutBuf = String(text || "").slice(0, 1048576)
      }
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        engineProc.stderrBuf = String(text || "").slice(0, 1024).trim()
      }
    }
    onExited: function(exitCode) {
      root.isLoading = false
      if (exitCode === 127) {
        root.handleMissingEngine(engineProc.stderrBuf !== "" ? (engineProc.stderrBuf + " Click Retry to reinstall.") : "omacomnews-engine is missing. Click Retry to reinstall.")
        return
      }
      if (exitCode !== 0) {
        root.loadError = engineProc.stderrBuf !== "" ? engineProc.stderrBuf : "Unable to load news feed engine."
        root.hasLoaded = true
        return
      }
      try {
        var data = JSON.parse(engineProc.stdoutBuf || "{}")
        root.totalCount = Number(data.total) || 0
        root.unreadCount = Number(data.unread) || 0
        root.installedVersion = String(data.installed_version || "")
        root.latestRelease = String(data.latest_release || "")
        root.isSystemUpdated = data.is_system_updated !== undefined ? Boolean(data.is_system_updated) : true
        root.latestTitle = String(data.latest_title || "")
        root.latestDate = String(data.latest_date || "")
        root.articles = Array.isArray(data.articles) ? data.articles : []
        root.loadError = ""
        root.hasLoaded = true
        if (root.selectedIndex >= root.displayedArticles.length) {
          root.selectedIndex = Math.max(0, root.displayedArticles.length - 1)
        }
      } catch (e) {
        root.loadError = "Invalid response received from omacomnews-engine."
        root.hasLoaded = true
      }
    }
  }

  Process {
    id: actionProc
    onExited: function(exitCode) {
      var arg = root.lastActionArg
      root.lastActionArg = ""
      if (exitCode === 127) {
        root.handleMissingEngine("omacomnews-engine is missing. Click Retry to reinstall.")
        root.triggerToast("Engine is missing. Click Retry.")
        return
      }
      if (exitCode !== 0) {
        root.triggerToast("Action failed (" + exitCode + ")")
        return
      }
      if (arg === "--mark-all-read" || arg === "--mark-read" || arg === "--mark-read-single") {
        root.refreshFeed()
      }
    }
  }

  FileView {
    id: manifestWatcher
    path: root.manifestPath
    watchChanges: true
    printErrors: false
    onLoaded: root.loadManifest(text())
    onLoadFailed: {
      if (root.manifestFallbackPath !== "") manifestFallbackWatcher.reload()
    }
    onFileChanged: reload()
  }

  FileView {
    id: manifestFallbackWatcher
    path: root.manifestFallbackPath
    watchChanges: true
    printErrors: false
    onLoaded: root.loadManifest(text())
    onFileChanged: reload()
  }

  Timer {
    interval: 30000
    running: root.engineReady
    repeat: true
    triggeredOnStart: false
    onTriggered: root.refreshFeed()
  }

  Timer {
    id: toastTimer
    interval: 2200
    repeat: false
    onTriggered: root.showToast = false
  }

  Component.onCompleted: {
    root.ensureEngine()
  }
  Component.onDestruction: {
    if (setupProc.running) setupProc.running = false
    if (engineProc.running) engineProc.running = false
    if (actionProc.running) actionProc.running = false
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\uf1ea"
    foreground: root.barIconColor
    tooltipText: root.opened ? "" : (
      "OmaNews Hub\n" +
      (root.installedVersion ? ("Omarchy: " + root.installedVersion + (root.isSystemUpdated ? " (Up to date)\n" : " (Update available)\n")) : "") +
      (root.latestRelease ? ("Latest Release: " + root.latestRelease + "\n") : "") +
      (root.unreadCount > 0 ? (root.unreadCount + " unread dispatch" + (root.unreadCount > 1 ? "es" : "")) : "All dispatches read")
    )
    onPressed: function(b) {
      if (b === Qt.MiddleButton) {
        root.refreshFeed()
      } else {
        root.toggle()
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(480))
    contentHeight: panel.fittedContentHeight(
      root.showReaderModal
        ? Style.space(520)
        : (root.showAboutModal
            ? Math.max(aboutCardColumn.implicitHeight + Style.space(48), Style.space(340))
            : Math.max(panelColumn.implicitHeight, Style.space(280))),
      Style.space(620)
    )

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: {
        if (root.showReaderModal) {
          root.showReaderModal = false
        } else if (root.showAboutModal) {
          root.showAboutModal = false
        } else {
          root.close()
        }
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (root.showReaderModal || root.showAboutModal) return
        if (dy !== 0) root.moveCursor(dy)
      }
      onActivateRequested: root.activateSelected()
      onTextKey: function(t) {
        if (t === "c" || t === "C") {
          if (!root.showAboutModal) root.copySelectedUrl()
        } else if (t === "o" || t === "O") {
          if (!root.showAboutModal) root.openSelectedExternally()
        } else if (t === "a" || t === "A") {
          if (!root.showReaderModal) root.showAboutModal = !root.showAboutModal
        } else if (root.showReaderModal || root.showAboutModal) {
          return
        } else if (t === "r" || t === "R") {
          root.refreshFeed()
        } else if (t === "1") {
          root.selectCategory("ALL")
        } else if (t === "2") {
          root.selectCategory("NEWS")
        } else if (t === "3") {
          root.selectCategory("RELEASE")
        } else if (t === "4") {
          root.selectCategory("FOUNDATION")
        } else if (t === "5") {
          root.selectCategory("DISTRO")
        } else if (t === "6") {
          root.selectCategory("ECOSYSTEM")
        }
      }

      // ---------- Main Feed View ----------
      Flickable {
        id: feedFlick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: panelColumn.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

        Column {
          id: panelColumn
          width: feedFlick.width
          spacing: Style.space(12)

          // ---------- Hero: Newspaper icon · title/status ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight)

            Text {
              id: heroIcon
              textFormat: Text.PlainText
              text: "\uf1ea"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              id: heroLabels
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              RowLayout {
                width: parent.width
                spacing: Style.space(8)

                Text {
                  textFormat: Text.PlainText
                  text: root.pluginName
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                  font.bold: true
                  elide: Text.ElideRight
                  Layout.minimumWidth: 0
                }

                Item { Layout.fillWidth: true }

                Button {
                  iconText: "󰋽"
                  tooltipText: "About & Imprint"
                  foreground: root.foreground
                  accent: root.accent
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  bordered: true
                  onClicked: root.showAboutModal = !root.showAboutModal
                }

                // System Version Badge
                Rectangle {
                  implicitWidth: Math.min(Style.space(220), verText.implicitWidth + Style.space(12))
                  implicitHeight: verText.implicitHeight + Style.space(6)
                  Layout.maximumWidth: Style.space(220)
                  radius: Style.cornerRadius
                  color: root.isSystemUpdated ? root.selectedFill : Util.alpha(root.warning, 0.16)
                  border.color: root.isSystemUpdated ? root.accent : root.warning
                  border.width: 1

                  Text {
                    id: verText
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Style.space(6)
                    anchors.rightMargin: Style.space(6)
                    horizontalAlignment: Text.AlignHCenter
                    textFormat: Text.PlainText
                    text: (root.installedVersion ? ("Omarchy " + root.installedVersion) : "Omarchy") + (root.isSystemUpdated ? " • Up to date" : " • Update!")
                    color: root.isSystemUpdated ? root.foreground : root.warning
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    elide: Text.ElideRight
                  }
                }
              }

              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: (root.isLoading && !root.hasLoaded
                  ? "FETCHING DISPATCHES..."
                  : (root.unreadCount > 0
                      ? (root.unreadCount + " NEW DISPATCHES & UPDATES")
                      : "ALL DISPATCHES UP TO DATE"))
                color: root.unreadCount > 0 ? root.foreground : root.textTertiary
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.0
                elide: Text.ElideRight
              }
            }
          }

          // ---------- Filter Tabs Section ----------
          RowLayout {
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: [
                { id: "ALL", label: "All (" + root.totalCount + ")" },
                { id: "NEWS", label: "News" },
                { id: "RELEASE", label: "Releases" },
                { id: "FOUNDATION", label: "Foundation" },
                { id: "DISTRO", label: "Distro" },
                { id: "ECOSYSTEM", label: "Ecosystem" }
              ]
              delegate: Rectangle {
                required property var modelData
                readonly property bool isSelected: root.currentCategory === modelData.id
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: Style.space(26)
                radius: Style.cornerRadius
                color: isSelected ? root.selectedFill : (tabMouse.containsMouse ? root.hoverFill : root.subtleFill)
                border.color: isSelected ? root.accent : Util.alpha(root.foreground, 0.14)
                border.width: 1

                Text {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(4)
                  anchors.rightMargin: Style.space(4)
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  text: modelData.label
                  color: isSelected ? root.foreground : root.textSecondary
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: isSelected
                  elide: Text.ElideRight
                }

                MouseArea {
                  id: tabMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.selectCategory(modelData.id)
                }
              }
            }
          }

          PanelSeparator {
            width: parent.width
            foreground: root.foreground
          }

          // ---------- Loading / Error / Empty States ----------
          Rectangle {
            visible: root.loadError !== ""
            width: parent.width
            implicitHeight: errBannerRow.implicitHeight + Style.space(16)
            radius: Style.cornerRadius
            color: Util.alpha(root.urgent, 0.12)
            border.color: root.urgent
            border.width: 1

            RowLayout {
              id: errBannerRow
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              spacing: Style.space(8)

              Text {
                id: errText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.loadError
                color: root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              Button {
                visible: !root.engineReady
                enabled: !root.setupRunning
                text: root.setupRunning ? "Installing..." : "Retry"
                bordered: true
                foreground: root.foreground
                accent: root.urgent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                onClicked: root.retrySetup()
              }
            }
          }

          Rectangle {
            visible: root.isLoading && !root.hasLoaded && root.displayedArticles.length === 0
            width: parent.width
            implicitHeight: Style.space(64)
            radius: Style.cornerRadius
            color: root.subtleFill
            border.color: Util.alpha(root.foreground, 0.12)
            border.width: 1

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: root.setupRunning ? "Installing verified omacomnews-engine..." : "Loading Omarchy dispatches & releases..."
              color: root.textSecondary
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          Rectangle {
            visible: root.hasLoaded && !root.isLoading && root.displayedArticles.length === 0 && root.loadError === ""
            width: parent.width
            implicitHeight: Style.space(64)
            radius: Style.cornerRadius
            color: root.subtleFill
            border.color: Util.alpha(root.foreground, 0.12)
            border.width: 1

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: "No dispatches match the selected category."
              color: root.textSecondary
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          // ---------- Articles & Releases Feed List ----------
          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.displayedArticles.length > 0

            Repeater {
              id: articleRepeater
              model: root.displayedArticles
              delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool isKeyboardFocused: root.cursorActive && index === root.selectedIndex
                readonly property var artData: modelData

                width: parent.width
                implicitHeight: artLayout.implicitHeight + Style.space(16)
                radius: Style.cornerRadius
                color: isKeyboardFocused
                  ? root.selectedFill
                  : (cardMouse.containsMouse ? root.hoverFill : root.subtleFill)
                border.color: isKeyboardFocused
                  ? root.accent
                  : Util.alpha(root.foreground, cardMouse.containsMouse ? 0.24 : 0.12)
                border.width: 1

                MouseArea {
                  id: cardMouse
                  anchors.fill: parent
                  z: -1
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: function(mouse) {
                    if (!artData) return
                    root.selectedIndex = index
                    root.cursorActive = true
                    if (mouse.modifiers & Qt.ShiftModifier) {
                      if (artData.url && root.safeOpenUrl(artData.url) && root.engineReady && artData.id && !artData.is_read) {
                        root.markArticleReadLocally(artData.id)
                        root.sendCmd("--mark-read-single", artData.id)
                      }
                    } else {
                      root.openArticleReader(artData)
                    }
                  }
                }

                ColumnLayout {
                  id: artLayout
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(10)
                  spacing: Style.space(4)

                  // Top: Category Badge, Date/Author, Copy & Read Status
                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(6)

                    Rectangle {
                      implicitWidth: catLabel.implicitWidth + Style.space(10)
                      implicitHeight: catLabel.implicitHeight + Style.space(4)
                      radius: Style.cornerRadius
                      color: "transparent"
                      border.color: Util.alpha(root.foreground, 0.28)
                      border.width: 1

                      Text {
                        id: catLabel
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: (artData && artData.category ? String(artData.category) : "News").toUpperCase()
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.tiny || 9
                        font.bold: true
                      }
                    }

                    Text {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      textFormat: Text.PlainText
                      text: artData ? ((artData.date || "") + (artData.author ? (" • " + artData.author) : "")) : ""
                      color: root.textTertiary
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }

                    Button {
                      implicitWidth: Style.space(22)
                      implicitHeight: Style.space(18)
                      text: "\uf0c5"
                      tooltipText: "Copy link"
                      bordered: false
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      fontSize: Style.font.caption
                      visible: Boolean(artData && root.isSafeHttpsUrl(artData.url))
                      onClicked: root.copyArticleUrl(artData.url)
                    }

                    Text {
                      textFormat: Text.PlainText
                      text: artData && artData.is_read ? "READ" : "● NEW"
                      color: artData && artData.is_read ? root.textTertiary : root.accent
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  // Title
                  Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    textFormat: Text.PlainText
                    text: artData && artData.title ? String(artData.title) : ""
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: artData ? !artData.is_read : false
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                  }

                  // Excerpt snippet
                  Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    textFormat: Text.PlainText
                    text: artData && artData.excerpt ? String(artData.excerpt) : ""
                    color: root.textSecondary
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    visible: text !== ""
                  }
                }
              }
            }

            Text {
              visible: root.filteredArticles && root.filteredArticles.length > root.displayedArticles.length
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              textFormat: Text.PlainText
              text: "Showing " + root.displayedArticles.length + " of " + root.filteredArticles.length + " dispatches"
              color: root.textTertiary
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          // ---------- Actions Section ----------
          PanelSeparator {
            width: parent.width
            foreground: root.foreground
          }

          RowLayout {
            width: parent.width
            spacing: Style.space(8)

            Button {
              Layout.fillWidth: true
              text: "Mark All Read"
              enabled: root.engineReady && !root.setupRunning
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.sendCmd("--mark-all-read")
            }

            Button {
              Layout.fillWidth: true
              text: root.setupRunning ? "Installing..." : (root.isLoading ? "Refreshing..." : (!root.engineReady ? "Retry" : "Refresh"))
              enabled: !root.setupRunning
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.refreshFeed()
            }

            Button {
              Layout.fillWidth: true
              text: "omarchy.org"
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.safeOpenUrl("https://omarchy.org/news")
            }
          }
        }
      }

      // ---------- About & Imprint Modal Overlay ----------
      Rectangle {
        id: aboutOverlay
        anchors.fill: parent
        visible: root.showAboutModal
        color: root.popupBackground
        clip: true
        z: 99

        MouseArea {
          anchors.fill: parent
        }

        Flickable {
          anchors.fill: parent
          anchors.margins: Style.space(16)
          clip: true
          contentWidth: width
          contentHeight: aboutCardColumn.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          flickableDirection: Flickable.VerticalFlick
          interactive: contentHeight > height
          QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

          Column {
            id: aboutCardColumn
            width: parent.width
            spacing: Style.space(12)

            RowLayout {
              width: parent.width
              spacing: Style.space(8)

              Text {
                id: aboutTitleText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.pluginName
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
              }

              Rectangle {
                visible: root.pluginVerified
                implicitWidth: verifBadgeText.implicitWidth + Style.space(10)
                implicitHeight: Style.space(18)
                radius: Style.cornerRadius
                color: root.selectedFill
                border.color: root.accent
                border.width: 1

                Text {
                  id: verifBadgeText
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "VERIFIED"
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.tiny || 9
                  font.bold: true
                  color: root.accent
                }
              }

              Button {
                id: closeAboutBtn
                text: "✕"
                tooltipText: "Close (Esc)"
                bordered: true
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                onClicked: root.showAboutModal = false
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              wrapMode: Text.WordWrap
              text: "Version: " + root.pluginVersion + "\nDeveloper: " + root.pluginAuthor + "\nLicense: " + root.pluginLicense + "\n\n" + root.pluginDescription
              color: root.textSecondary
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              lineHeight: 1.35
            }

            PanelSeparator {
              width: parent.width
              foreground: root.foreground
            }

            Button {
              width: parent.width
              text: "GitHub / Contact"
              iconText: "\uf09b"
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.safeOpenUrl("https://github.com/ozdil")
            }

            Button {
              width: parent.width
              text: "Documentation & Repository"
              iconText: "\uf02d"
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.safeOpenUrl("https://github.com/ozdil/omarchy-omacom-news")
            }

            Button {
              width: parent.width
              text: "Buy Me a Coffee"
              iconText: "\uf0f4"
              bordered: true
              foreground: root.foreground
              accent: root.warning
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.safeOpenUrl("https://buymeacoffee.com/ozdil")
            }
          }
        }
      }

      // ---------- In-Panel Reader Modal ----------
      Rectangle {
        id: readerModal
        anchors.fill: parent
        visible: root.showReaderModal && root.activeArticle !== null
        color: root.popupBackground
        clip: true
        z: 98

        MouseArea {
          anchors.fill: parent
        }

        ColumnLayout {
          anchors.fill: parent
          anchors.margins: Style.space(16)
          spacing: Style.space(10)

          // Top Navigation Bar
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)

            Rectangle {
              implicitWidth: catBadgeText.implicitWidth + Style.space(12)
              implicitHeight: Style.space(20)
              radius: Style.cornerRadius
              color: root.accent

              Text {
                id: catBadgeText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: root.activeArticle ? String(root.activeArticle.category || "News").toUpperCase() : "NEWS"
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                color: root.background
              }
            }

            Text {
              textFormat: Text.PlainText
              text: root.activeArticle ? ((root.activeArticle.date || "") + " • " + (root.activeArticle.author || "Omarchy Core")) : ""
              color: root.textTertiary
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              elide: Text.ElideRight
            }

            Button {
              text: "✕ Close (Esc)"
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.showReaderModal = false
            }
          }

          // Headline
          Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            textFormat: Text.PlainText
            text: root.activeArticle && root.activeArticle.title ? String(root.activeArticle.title) : ""
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            font.bold: true
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
          }

          // Feed Summary Card
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: summaryCol.implicitHeight + Style.space(16)
            radius: Style.cornerRadius
            color: root.subtleFill
            border.color: root.accent
            border.width: 1

            ColumnLayout {
              id: summaryCol
              anchors.fill: parent
              anchors.margins: Style.space(10)
              spacing: Style.space(6)

              RowLayout {
                Layout.fillWidth: true
                spacing: Style.space(6)

                Text {
                  textFormat: Text.PlainText
                  text: "\uf0e7"
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  color: root.accent
                }

                Text {
                  text: "Dispatch Summary"
                  textFormat: Text.PlainText
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  color: root.foreground
                }

                Item { Layout.fillWidth: true }

                Text {
                  text: "[Feed Excerpt]"
                  textFormat: Text.PlainText
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  color: root.textTertiary
                }
              }

              Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: root.activeArticle && root.activeArticle.excerpt ? String(root.activeArticle.excerpt) : "No summary available."
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                lineHeight: 1.4
                color: root.foreground
                wrapMode: Text.Wrap
              }
            }
          }

          // Article Metadata & Hint Scroll Area
          Flickable {
            id: readerBodyFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: width
            contentHeight: contentCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            interactive: contentHeight > height
            QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

            ColumnLayout {
              id: contentCol
              width: readerBodyFlick.width
              spacing: Style.space(10)

              Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: {
                  var host = root.activeArticle ? root.urlHost(root.activeArticle.url) : ""
                  return host !== "" ? ("Source: " + host) : "Source: Built-in snapshot"
                }
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                color: root.textSecondary
                elide: Text.ElideRight
              }

              Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                textFormat: Text.PlainText
                text: "Published for the Omarchy community distribution channel. For full release notes, pull requests, and commit logs, open this dispatch in your default browser."
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: root.textTertiary
                wrapMode: Text.Wrap
                lineHeight: 1.35
              }
            }
          }

          // Bottom Action Bar
          PanelSeparator {
            Layout.fillWidth: true
            foreground: root.foreground
          }

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)

            Button {
              Layout.fillWidth: true
              text: "Open in Browser (o)"
              iconText: "\uf08e"
              bordered: true
              enabled: Boolean(root.activeArticle && root.isSafeHttpsUrl(root.activeArticle.url))
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.safeOpenUrl(root.activeArticle.url)
            }

            Button {
              Layout.fillWidth: true
              text: "Copy Link (c)"
              iconText: "\uf0c5"
              bordered: true
              enabled: Boolean(root.activeArticle && root.isSafeHttpsUrl(root.activeArticle.url))
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.copyArticleUrl(root.activeArticle.url)
            }
          }
        }
      }

      // ---------- In-Panel Toast Notification ----------
      Rectangle {
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Style.space(16)
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - Style.space(32), toastText.implicitWidth + Style.space(24))
        implicitHeight: toastText.implicitHeight + Style.space(12)
        radius: Style.cornerRadius
        color: root.foreground
        opacity: root.showToast ? 0.95 : 0.0
        visible: opacity > 0.0
        z: 100

        Behavior on opacity {
          NumberAnimation { duration: 150 }
        }

        Text {
          id: toastText
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: root.toastMessage
          color: root.background
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
          elide: Text.ElideRight
        }
      }
    }
  }
}
