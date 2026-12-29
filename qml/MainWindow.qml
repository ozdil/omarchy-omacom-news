import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import "theme"

Item {
    id: root

    property int totalCount: 0
    property int unreadCount: 0
    property string installedVersion: ""
    property string latestRelease: ""
    property bool isSystemUpdated: true
    property var articles: []
    property bool isLoading: false
    property bool hasLoaded: false
    property string loadError: ""
    property string lastActionArg: ""
    property bool engineReady: false
    property bool setupRunning: false
    property bool missingBinary: false
    property string setupError: ""
    property string currentCategory: "ALL" // "ALL", "NEWS", "RELEASE", "FOUNDATION", "DISTRO", "ECOSYSTEM"
    property string searchQuery: ""
    property var activeArticle: null
    property bool showReaderModal: false
    property string toastMessage: ""
    property bool showToast: false

    readonly property string pluginRoot: {
        var base = decodeURIComponent(Qt.resolvedUrl(".").toString().replace(/^file:\/\//, ""));
        return base.replace(/\/qml\/?$/, "");
    }
    readonly property string engineHelper: root.pluginRoot + "/bin/omacomnews-engine"
    readonly property string engineInstaller: root.pluginRoot + "/scripts/install-engine.sh"

    readonly property var displayArticles: {
        if (!root.articles || root.articles.length === 0) return [];
        var list = [];
        var query = root.searchQuery.toLowerCase().trim();

        for (var i = 0; i < root.articles.length; i++) {
            var a = root.articles[i];
            if (!a) continue;

            if (root.currentCategory === "RELEASE" && a.category !== "Release") continue;
            if (root.currentCategory === "FOUNDATION" && a.category !== "Foundation") continue;
            if (root.currentCategory === "DISTRO" && a.category !== "Distro") continue;
            if (root.currentCategory === "ECOSYSTEM" && (a.category !== "Ecosystem" && a.category !== "Community")) continue;
            if (root.currentCategory === "NEWS" && a.category === "Release") continue;

            if (query.length > 0) {
                var titleMatch = String(a.title || "").toLowerCase().indexOf(query) !== -1;
                var excerptMatch = String(a.excerpt || "").toLowerCase().indexOf(query) !== -1;
                var authorMatch = String(a.author || "").toLowerCase().indexOf(query) !== -1;
                if (!titleMatch && !excerptMatch && !authorMatch) continue;
            }

            list.push(a);
        }
        return list;
    }

    function isSafeHttpsUrl(rawUrl) {
        if (typeof rawUrl !== "string") return false;
        var u = rawUrl.trim();
        if (u.length === 0 || u.length > 2048) return false;
        if (/[\s\x00-\x1f\x7f-\x9f\xa0\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff\\]/.test(u)) return false;
        var m = u.match(/^https:\/\/([a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?)(?::(\d{1,5}))?(?:[/?#].*)?$/i);
        if (!m) return false;
        if (m[1].indexOf("..") !== -1) return false;
        if (m[2]) {
            var port = parseInt(m[2], 10);
            if (isNaN(port) || port < 1 || port > 65535) return false;
        }
        return true;
    }

    function urlHost(rawUrl) {
        if (!root.isSafeHttpsUrl(rawUrl)) return "";
        var m = String(rawUrl).trim().match(/^https:\/\/([^/?#:]+)/i);
        return m ? m[1] : "";
    }

    function triggerToast(msg) {
        root.toastMessage = msg;
        root.showToast = true;
        toastTimer.restart();
    }

    function ensureEngine() {
        if (setupProc.running) return;
        root.setupRunning = true;
        root.isLoading = true;
        root.setupError = "";
        root.loadError = "";
        setupProc.running = true;
    }

    function retrySetup() {
        if (setupProc.running) return;
        root.missingBinary = false;
        root.ensureEngine();
    }

    function handleMissingEngine(message) {
        root.engineReady = false;
        root.missingBinary = true;
        root.isLoading = false;
        root.hasLoaded = true;
        root.setupError = message || "omacomnews-engine is missing. Click Retry to reinstall.";
        root.loadError = root.setupError;
    }

    function refresh() {
        if (!root.engineReady) {
            if (!root.setupRunning) root.retrySetup();
            return;
        }
        if (engineProc.running) return;
        root.isLoading = true;
        root.loadError = "";
        engineProc.running = true;
    }

    function markReadLocally(id) {
        if (!id || !root.articles) return;
        var changed = false;
        var next = [];
        for (var i = 0; i < root.articles.length; i++) {
            var item = root.articles[i];
            if (item && item.id === id && !item.is_read) {
                next.push(Object.assign({}, item, { is_read: true }));
                changed = true;
            } else {
                next.push(item);
            }
        }
        if (changed) {
            root.articles = next;
            root.unreadCount = Math.max(0, root.unreadCount - 1);
        }
    }

    function markRead(id) {
        if (!root.engineReady) {
            root.triggerToast(root.setupRunning ? "Installing engine..." : "Engine is not ready. Click Retry.");
            return;
        }
        if (!id || actionProc.running) return;
        root.markReadLocally(id);
        root.lastActionArg = "--mark-read-single";
        actionProc.command = ["/bin/sh", "-c", 'exec "$@"', "sh", root.engineHelper, "--mark-read-single", String(id)];
        actionProc.running = true;
    }

    function markAllRead() {
        if (!root.engineReady) {
            root.triggerToast(root.setupRunning ? "Installing engine..." : "Engine is not ready. Click Retry.");
            return;
        }
        if (actionProc.running) return;
        root.lastActionArg = "--mark-all-read";
        actionProc.command = ["/bin/sh", "-c", 'exec "$@"', "sh", root.engineHelper, "--mark-all-read"];
        actionProc.running = true;
    }

    function copyUrl(url) {
        if (!root.isSafeHttpsUrl(url)) {
            root.triggerToast("Invalid or non-HTTPS URL blocked");
            return;
        }
        if (!root.engineReady) {
            root.triggerToast(root.setupRunning ? "Installing engine..." : "Engine is not ready. Click Retry.");
            return;
        }
        if (actionProc.running) return;
        root.lastActionArg = "--copy-url";
        actionProc.command = ["/bin/sh", "-c", 'exec "$@"', "sh", root.engineHelper, "--copy-url", String(url).trim()];
        actionProc.running = true;
        root.triggerToast("URL copied to clipboard");
    }

    function openUrl(url) {
        if (!root.isSafeHttpsUrl(url)) {
            root.triggerToast("Invalid or non-HTTPS URL blocked");
            return false;
        }
        Qt.openUrlExternally(String(url).trim());
        return true;
    }

    Process {
        id: setupProc
        command: ["/usr/bin/timeout", "--kill-after=5", "180", "/bin/sh", root.engineInstaller, "--ensure"]
        property string stderrBuf: ""
        onStarted: {
            stderrBuf = "";
            root.setupRunning = true;
            root.isLoading = true;
        }
        stderr: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                setupProc.stderrBuf = String(text || "").slice(0, 1024).trim();
            }
        }
        onExited: function(exitCode) {
            root.setupRunning = false;
            if (exitCode === 0) {
                root.engineReady = true;
                root.missingBinary = false;
                root.setupError = "";
                root.loadError = "";
                root.refresh();
                return;
            }
            var msg = "";
            if (exitCode === 124 || exitCode === 137) {
                msg = "Engine installation timed out. Check your connection and click Retry.";
            } else if (setupProc.stderrBuf !== "") {
                msg = setupProc.stderrBuf;
            } else {
                msg = "Engine installation failed (" + exitCode + "). Click Retry to try again.";
            }
            root.engineReady = false;
            root.missingBinary = true;
            root.isLoading = false;
            root.hasLoaded = true;
            root.setupError = msg;
            root.loadError = msg;
        }
    }

    Process {
        id: engineProc
        command: ["/bin/sh", "-c", 'exec "$@"', "sh", root.engineHelper, "--json"]
        property string stdoutBuf: ""
        property string stderrBuf: ""
        onStarted: {
            stdoutBuf = "";
            stderrBuf = "";
            root.isLoading = true;
        }
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                engineProc.stdoutBuf = String(text || "").slice(0, 1048576);
            }
        }
        stderr: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                engineProc.stderrBuf = String(text || "").slice(0, 1024).trim();
            }
        }
        onExited: function(exitCode) {
            root.isLoading = false;
            if (exitCode === 127) {
                root.handleMissingEngine(engineProc.stderrBuf !== "" ? (engineProc.stderrBuf + " Click Retry to reinstall.") : "omacomnews-engine is missing. Click Retry to reinstall.");
                return;
            }
            if (exitCode !== 0) {
                root.loadError = engineProc.stderrBuf !== "" ? engineProc.stderrBuf : "Unable to load news feed engine.";
                root.hasLoaded = true;
                return;
            }
            try {
                var data = JSON.parse(engineProc.stdoutBuf || "{}");
                root.totalCount = Number(data.total) || 0;
                root.unreadCount = Number(data.unread) || 0;
                root.installedVersion = String(data.installed_version || "");
                root.latestRelease = String(data.latest_release || "");
                root.isSystemUpdated = data.is_system_updated !== undefined ? Boolean(data.is_system_updated) : true;
                root.articles = Array.isArray(data.articles) ? data.articles : [];
                root.loadError = "";
                root.hasLoaded = true;
            } catch (e) {
                root.loadError = "Invalid response received from omacomnews-engine.";
                root.hasLoaded = true;
            }
        }
    }

    Process {
        id: actionProc
        onExited: function(exitCode) {
            var arg = root.lastActionArg;
            root.lastActionArg = "";
            if (exitCode === 127) {
                root.handleMissingEngine("omacomnews-engine is missing. Click Retry to reinstall.");
                root.triggerToast("Engine is missing. Click Retry.");
                return;
            }
            if (exitCode !== 0) {
                root.triggerToast("Action failed (" + exitCode + ")");
                return;
            }
            if (arg === "--mark-all-read" || arg === "--mark-read-single") {
                root.refresh();
            }
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        repeat: false
        onTriggered: root.showToast = false
    }

    Component.onCompleted: ensureEngine()
    Component.onDestruction: {
        if (setupProc.running) setupProc.running = false;
        if (engineProc.running) engineProc.running = false;
        if (actionProc.running) actionProc.running = false;
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 14

        // Header Bar
        Rectangle {
            Layout.fillWidth: true
            height: 68
            radius: Theme.radiusMd
            color: Theme.bgSurface
            border.color: Theme.border
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 12

                Text {
                    textFormat: Text.PlainText
                    text: Theme.iconNews
                    font.family: Theme.iconFont
                    font.pixelSize: 24
                    color: Theme.accent
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 2
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: "OMANEWS COMMUNITY DISPATCH"
                        font.family: Theme.fontFamily
                        font.pixelSize: 15
                        font.bold: true
                        color: Theme.textMain
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: "Omarchy Core Dispatches, Releases & Ecosystem Feeds"
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        color: Theme.textMuted
                        elide: Text.ElideRight
                    }
                }

                // System Version Pill
                Rectangle {
                    height: 32
                    implicitWidth: verRow.implicitWidth + 20
                    radius: Theme.radiusSm
                    color: Theme.bgCard
                    border.color: root.isSystemUpdated ? Theme.border : Theme.accentWarning
                    border.width: 1

                    RowLayout {
                        id: verRow
                        anchors.centerIn: parent
                        spacing: 8

                        Text {
                            textFormat: Text.PlainText
                            text: root.installedVersion ? ("Omarchy " + root.installedVersion) : "Omarchy"
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            color: Theme.textMain
                        }
                        Rectangle { width: 1; height: 14; color: Theme.border }
                        Text {
                            textFormat: Text.PlainText
                            text: root.isSystemUpdated ? "Up to date" : ("New: " + root.latestRelease)
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            font.bold: true
                            color: root.isSystemUpdated ? Theme.accentSuccess : Theme.accentWarning
                        }
                    }
                }

                // Mark All Read Button
                Rectangle {
                    height: 34
                    implicitWidth: markAllRow.implicitWidth + 20
                    radius: Theme.radiusSm
                    color: markAllArea.enabled && markAllArea.containsMouse ? Theme.bgCardHover : Theme.bgCard
                    border.color: Theme.border
                    border.width: 1
                    opacity: markAllArea.enabled ? 1.0 : 0.5

                    RowLayout {
                        id: markAllRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            textFormat: Text.PlainText
                            text: Theme.iconCheckAll
                            font.family: Theme.iconFont
                            font.pixelSize: 12
                            color: Theme.textMain
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: "Mark All Read"
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            color: Theme.textMain
                        }
                    }

                    MouseArea {
                        id: markAllArea
                        anchors.fill: parent
                        enabled: root.engineReady && !root.setupRunning
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.markAllRead()
                    }
                }

                // Refresh Button
                Rectangle {
                    width: 36
                    height: 36
                    radius: Theme.radiusSm
                    color: refreshArea.enabled && refreshArea.containsMouse ? Theme.bgCardHover : Theme.bgCard
                    border.color: Theme.border
                    border.width: 1
                    opacity: refreshArea.enabled ? 1.0 : 0.5

                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: Theme.iconRefresh
                        font.family: Theme.iconFont
                        font.pixelSize: 14
                        color: Theme.textMain
                    }

                    MouseArea {
                        id: refreshArea
                        anchors.fill: parent
                        enabled: !root.setupRunning
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.refresh()
                    }
                }
            }
        }

        // Filter and Search Toolbar
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            // Filter Tabs
            Rectangle {
                height: 34
                implicitWidth: catTabRow.implicitWidth + 8
                radius: Theme.radiusSm
                color: Theme.bgSurface
                border.color: Theme.border
                border.width: 1
                clip: true

                RowLayout {
                    id: catTabRow
                    anchors.centerIn: parent
                    spacing: 4

                    Repeater {
                        model: [
                            { id: "ALL", name: "All Dispatches" },
                            { id: "NEWS", name: "News" },
                            { id: "RELEASE", name: "Releases" },
                            { id: "FOUNDATION", name: "Foundation" },
                            { id: "DISTRO", name: "Distro" },
                            { id: "ECOSYSTEM", name: "Ecosystem" }
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool isCurrent: root.currentCategory === modelData.id
                            height: 26
                            implicitWidth: tabLabel.implicitWidth + 16
                            radius: Theme.radiusSm
                            color: isCurrent ? Theme.bgCardHover : (tabArea.containsMouse ? Theme.bgCard : "transparent")
                            border.color: isCurrent ? Theme.borderLight : "transparent"
                            border.width: 1

                            Text {
                                id: tabLabel
                                textFormat: Text.PlainText
                                anchors.centerIn: parent
                                text: modelData.name
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                font.bold: isCurrent
                                color: isCurrent ? Theme.textMain : Theme.textMuted
                            }

                            MouseArea {
                                id: tabArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.currentCategory = modelData.id;
                                    newsListView.contentY = 0;
                                }
                            }
                        }
                    }
                }
            }

            // Search Bar
            Rectangle {
                Layout.fillWidth: true
                Layout.minimumWidth: 160
                height: 34
                radius: Theme.radiusSm
                color: Theme.bgSurface
                border.color: searchInput.activeFocus ? Theme.borderLight : Theme.border
                border.width: 1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    Text {
                        textFormat: Text.PlainText
                        text: Theme.iconSearch
                        font.family: Theme.iconFont
                        font.pixelSize: 13
                        color: Theme.textMuted
                    }

                    BoundedTextInput {
                        id: searchInput
                        Layout.fillWidth: true
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        color: Theme.textMain
                        verticalAlignment: TextEdit.AlignVCenter
                        placeholderText: "Search news dispatches, release notes, authors..."
                        placeholderTextColor: Theme.textMuted
                        maxLength: 128
                        onTextChanged: root.searchQuery = text
                    }
                }
            }
        }

        // Error Banner
        Rectangle {
            visible: root.loadError !== ""
            Layout.fillWidth: true
            implicitHeight: errBannerRow.implicitHeight + 16
            radius: Theme.radiusSm
            color: Qt.rgba(Theme.accentDanger.r, Theme.accentDanger.g, Theme.accentDanger.b, 0.14)
            border.color: Theme.accentDanger
            border.width: 1

            RowLayout {
                id: errBannerRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 10

                Text {
                    id: errBannerText
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    textFormat: Text.PlainText
                    text: root.loadError
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    color: Theme.accentDanger
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    visible: !root.engineReady
                    height: 28
                    implicitWidth: retryLabel.implicitWidth + 18
                    radius: Theme.radiusSm
                    color: retryArea.enabled && retryArea.containsMouse ? Theme.bgCardHover : Theme.bgCard
                    border.color: Theme.accentDanger
                    border.width: 1
                    opacity: retryArea.enabled ? 1.0 : 0.6

                    Text {
                        id: retryLabel
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: root.setupRunning ? "Installing..." : "Retry"
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        font.bold: true
                        color: Theme.textMain
                    }

                    MouseArea {
                        id: retryArea
                        anchors.fill: parent
                        enabled: !root.setupRunning
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.retrySetup()
                    }
                }
            }
        }

        // Articles List
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMd
            color: Theme.bgSurface
            border.color: Theme.border
            border.width: 1
            clip: true

            ListView {
                id: newsListView
                anchors.fill: parent
                anchors.margins: 10
                spacing: 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.displayArticles
                QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

                delegate: Rectangle {
                    required property var modelData
                    width: newsListView.width
                    implicitHeight: articleCol.implicitHeight + 24
                    radius: Theme.radiusSm
                    color: cardArea.containsMouse ? Theme.bgCardHover : (modelData.is_read ? Theme.bgCard : Theme.bgCardHover)
                    border.color: modelData.is_read ? Theme.border : Theme.borderLight
                    border.width: 1

                    MouseArea {
                        id: cardArea
                        anchors.fill: parent
                        z: -1
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.activeArticle = modelData;
                            root.showReaderModal = true;
                            if (readerFlick) readerFlick.contentY = 0;
                            if (modelData.id && !modelData.is_read) root.markRead(modelData.id);
                        }
                    }

                    ColumnLayout {
                        id: articleCol
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            // Category Badge
                            Rectangle {
                                height: 20
                                implicitWidth: catBadgeText.implicitWidth + 12
                                radius: 3
                                color: Theme.bgDark
                                border.color: Theme.border
                                border.width: 1

                                Text {
                                    id: catBadgeText
                                    textFormat: Text.PlainText
                                    anchors.centerIn: parent
                                    text: modelData.category || "News"
                                    font.family: Theme.monoFont
                                    font.pixelSize: 10
                                    color: Theme.accent
                                }
                            }

                            // Title
                            Text {
                                textFormat: Text.PlainText
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: modelData.title || ""
                                font.family: Theme.fontFamily
                                font.pixelSize: 13
                                font.bold: !modelData.is_read
                                color: Theme.textMain
                                elide: Text.ElideRight
                            }

                            // Author and Date
                            Text {
                                textFormat: Text.PlainText
                                text: (modelData.author ? (modelData.author + " • ") : "") + (modelData.date || "")
                                font.family: Theme.monoFont
                                font.pixelSize: 11
                                color: Theme.textMuted
                                elide: Text.ElideRight
                            }

                            // Mark Read Action
                            Rectangle {
                                width: 28
                                height: 28
                                radius: Theme.radiusSm
                                visible: !modelData.is_read
                                color: markBtnArea.containsMouse ? Theme.bgCardHover : Theme.bgDark
                                border.color: Theme.border
                                border.width: 1

                                Text {
                                    textFormat: Text.PlainText
                                    anchors.centerIn: parent
                                    text: Theme.iconCheck
                                    font.family: Theme.iconFont
                                    font.pixelSize: 11
                                    color: Theme.accentSuccess
                                }

                                MouseArea {
                                    id: markBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.markRead(modelData.id)
                                }
                            }

                            // Open in Browser Action
                            Rectangle {
                                width: 28
                                height: 28
                                radius: Theme.radiusSm
                                visible: root.isSafeHttpsUrl(modelData.url)
                                color: openBtnArea.containsMouse ? Theme.bgCardHover : Theme.bgDark
                                border.color: Theme.border
                                border.width: 1

                                Text {
                                    textFormat: Text.PlainText
                                    anchors.centerIn: parent
                                    text: Theme.iconExternal
                                    font.family: Theme.iconFont
                                    font.pixelSize: 11
                                    color: Theme.textMain
                                }

                                MouseArea {
                                    id: openBtnArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.openUrl(modelData.url) && modelData.id && !modelData.is_read) {
                                            root.markRead(modelData.id);
                                        }
                                    }
                                }
                            }
                        }

                        // Excerpt Text
                        Text {
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: modelData.excerpt || ""
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            color: Theme.textMuted
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            visible: text !== ""
                        }
                    }
                }

                Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    visible: root.displayArticles.length === 0
                    text: root.isLoading && !root.hasLoaded
                        ? (root.setupRunning ? "Installing verified omacomnews-engine..." : "Loading Omarchy dispatches & releases...")
                        : "No articles match the current filter or search criteria."
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    color: Theme.textMuted
                }
            }
        }
    }

    // Keyboard Shortcut for Reader Modal
    Shortcut {
        sequence: "Escape"
        enabled: root.showReaderModal
        onActivated: root.showReaderModal = false
    }

    // Full In-App Reader Modal
    Rectangle {
        id: readerModal
        anchors.fill: parent
        visible: root.showReaderModal && root.activeArticle !== null
        color: Qt.rgba(Theme.bgDark.r, Theme.bgDark.g, Theme.bgDark.b, 0.98)
        clip: true
        z: 100

        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 16

            // Header Bar
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    implicitWidth: readerCatText.implicitWidth + 14
                    implicitHeight: 24
                    radius: Theme.radiusSm
                    color: Theme.accent

                    Text {
                        id: readerCatText
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: root.activeArticle ? String(root.activeArticle.category || "News").toUpperCase() : "NEWS"
                        font.family: Theme.monoFont
                        font.pixelSize: 11
                        font.bold: true
                        color: Theme.bgBase
                    }
                }

                Text {
                    textFormat: Text.PlainText
                    text: root.activeArticle ? ((root.activeArticle.date || "") + " • " + (root.activeArticle.author || "Omarchy Core")) : ""
                    font.family: Theme.monoFont
                    font.pixelSize: 12
                    color: Theme.textMuted
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                }

                Rectangle {
                    implicitWidth: closeReaderBtnRow.implicitWidth + 16
                    implicitHeight: 30
                    radius: Theme.radiusSm
                    color: closeReaderArea.containsMouse ? Theme.bgCardHover : Theme.bgCard
                    border.color: Theme.border
                    border.width: 1

                    RowLayout {
                        id: closeReaderBtnRow
                        anchors.centerIn: parent
                        spacing: 6
                        Text {
                            textFormat: Text.PlainText
                            text: Theme.iconClose
                            font.family: Theme.iconFont
                            font.pixelSize: 12
                            color: Theme.textMain
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: "Close (Esc)"
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            color: Theme.textMain
                        }
                    }

                    MouseArea {
                        id: closeReaderArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.showReaderModal = false
                    }
                }
            }

            // Headline
            Text {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.activeArticle && root.activeArticle.title ? String(root.activeArticle.title) : ""
                font.family: Theme.fontFamily
                font.pixelSize: 20
                font.bold: true
                color: Theme.textMain
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
            }

            // Dispatch Summary Card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: summaryCardCol.implicitHeight + 24
                radius: Theme.radiusMd
                color: Theme.bgCard
                border.color: Theme.borderLight
                border.width: 1

                ColumnLayout {
                    id: summaryCardCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            textFormat: Text.PlainText
                            text: "\uf0e7"
                            font.family: Theme.iconFont
                            font.pixelSize: 13
                            color: Theme.accent
                        }

                        Text {
                            textFormat: Text.PlainText
                            text: "Dispatch Summary"
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            font.bold: true
                            color: Theme.textMain
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            textFormat: Text.PlainText
                            text: "[Feed Excerpt]"
                            font.family: Theme.monoFont
                            font.pixelSize: 11
                            color: Theme.textMuted
                        }
                    }

                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.activeArticle && root.activeArticle.excerpt ? String(root.activeArticle.excerpt) : "No summary available."
                        font.family: Theme.fontFamily
                        font.pixelSize: 13
                        lineHeight: 1.45
                        color: Theme.textMain
                        wrapMode: Text.Wrap
                    }
                }
            }

            // Article Metadata & Link Hint
            Flickable {
                id: readerFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: width
                contentHeight: articleBodyCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick
                interactive: contentHeight > height
                QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

                ColumnLayout {
                    id: articleBodyCol
                    width: readerFlick.width
                    spacing: 12

                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: {
                            var host = root.activeArticle ? root.urlHost(root.activeArticle.url) : "";
                            return host !== "" ? ("Source: " + host) : "Source: Built-in snapshot";
                        }
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        font.bold: true
                        color: Theme.textMuted
                        elide: Text.ElideRight
                    }

                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: "Published on the official Omarchy distribution channel. For commit logs, release tags, and discussion, open the full link in your web browser."
                        font.family: Theme.fontFamily
                        font.pixelSize: 12
                        color: Theme.textMuted
                        wrapMode: Text.Wrap
                        lineHeight: 1.4
                    }
                }
            }

            // Bottom Actions
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    implicitWidth: openExtBtnRow.implicitWidth + 24
                    implicitHeight: 36
                    radius: Theme.radiusSm
                    opacity: root.activeArticle && root.isSafeHttpsUrl(root.activeArticle.url) ? 1.0 : 0.45
                    color: openExtArea.containsMouse ? Theme.accentHover : Theme.accent

                    RowLayout {
                        id: openExtBtnRow
                        anchors.centerIn: parent
                        spacing: 8
                        Text {
                            textFormat: Text.PlainText
                            text: Theme.iconExternal
                            font.family: Theme.iconFont
                            font.pixelSize: 12
                            color: Theme.bgBase
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: "Open in Browser"
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            font.bold: true
                            color: Theme.bgBase
                        }
                    }

                    MouseArea {
                        id: openExtArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: Boolean(root.activeArticle && root.isSafeHttpsUrl(root.activeArticle.url))
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openUrl(root.activeArticle.url)
                    }
                }

                Rectangle {
                    implicitWidth: copyLinkBtnRow.implicitWidth + 24
                    implicitHeight: 36
                    radius: Theme.radiusSm
                    opacity: root.activeArticle && root.isSafeHttpsUrl(root.activeArticle.url) ? 1.0 : 0.45
                    color: copyLinkArea.containsMouse ? Theme.bgCardHover : Theme.bgCard
                    border.color: Theme.border
                    border.width: 1

                    RowLayout {
                        id: copyLinkBtnRow
                        anchors.centerIn: parent
                        spacing: 8
                        Text {
                            textFormat: Text.PlainText
                            text: Theme.iconCopy
                            font.family: Theme.iconFont
                            font.pixelSize: 12
                            color: Theme.textMain
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: "Copy Link"
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            color: Theme.textMain
                        }
                    }

                    MouseArea {
                        id: copyLinkArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: Boolean(root.activeArticle && root.isSafeHttpsUrl(root.activeArticle.url))
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.copyUrl(root.activeArticle.url)
                    }
                }
            }
        }
    }

    // Toast Notification
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 24
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - 48, toastLabel.implicitWidth + 28)
        implicitHeight: toastLabel.implicitHeight + 16
        radius: Theme.radiusSm
        color: Theme.textMain
        opacity: root.showToast ? 0.95 : 0.0
        visible: opacity > 0.0
        z: 120

        Behavior on opacity {
            NumberAnimation { duration: 150 }
        }

        Text {
            id: toastLabel
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: root.toastMessage
            color: Theme.bgBase
            font.family: Theme.fontFamily
            font.pixelSize: 12
            font.bold: true
            elide: Text.ElideRight
        }
    }
}
