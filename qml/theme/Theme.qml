pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string omarchyStateDir: (Quickshell.env("XDG_STATE_HOME") || (homeDir + "/.local/state")) + "/omarchy/current"

    property string themeName: "monotone"
    property bool isDarkTheme: true

    // Dynamic Color Palette
    property color bgDark: "#0a0a0a"
    property color bgBase: "#111111"
    property color bgSurface: "#1a1a1a"
    property color bgCard: "#222222"
    property color bgCardHover: "#2c2c2c"
    property color border: "#333333"
    property color borderLight: "#444444"

    property color textMain: "#e5e5e5"
    property color textMuted: "#9a9a9a"
    property color textDim: "#787878"

    property color accent: "#b8b8b8"
    property color accentHover: "#cccccc"
    property color accentSuccess: "#a6da95"
    property color accentWarning: "#eed49f"
    property color accentDanger: "#ed8796"

    readonly property int radiusSm: 4
    readonly property int radiusMd: 8
    readonly property int radiusLg: 12

    readonly property string fontFamily: "JetBrainsMono Nerd Font"
    readonly property string monoFont: "JetBrainsMono Nerd Font"
    readonly property string iconFont: "JetBrainsMono Nerd Font"

    // Themeable Monochrome Icons (Unicode Font Glyph Standard - Zero Emoji Policy)
    readonly property string iconNews: "\uf1ea"
    readonly property string iconTag: "\uf02b"
    readonly property string iconClock: "\uf017"
    readonly property string iconUser: "\uf007"
    readonly property string iconCheck: "\uf00c"
    readonly property string iconCheckAll: "\uf560"
    readonly property string iconExternal: "\uf08e"
    readonly property string iconRefresh: "\uf021"
    readonly property string iconSearch: "\uf002"
    readonly property string iconSparkle: "\uf005"
    readonly property string iconFilter: "\uf0b0"
    readonly property string iconClose: "\uf00d"
    readonly property string iconCopy: "\uf0c5"

    property string lastLoadedRaw: ""

    function toColor(val, fallback) {
        try {
            if (val !== undefined && val !== null && String(val).trim().length > 0) {
                return Qt.color(String(val).trim())
            }
        } catch (e) {}
        return Qt.color(fallback)
    }

    function loadColors(raw) {
        if (!raw || raw.trim().length === 0 || raw === lastLoadedRaw) return
        lastLoadedRaw = raw

        var dict = {}
        var lines = String(raw).split("\n")
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim()
            if (!line || line.charAt(0) === '#') continue
            var quoted = line.match(/^([A-Za-z0-9_-]+)\s*=\s*["']([^"'\r\n]+)["']\s*(?:#.*)?$/)
            if (quoted) {
                dict[quoted[1].toLowerCase()] = quoted[2].trim()
                continue
            }
            var unquoted = line.match(/^([A-Za-z0-9_-]+)\s*=\s*([^\r\n]+?)(?:\s+#.*)?$/)
            if (unquoted) {
                dict[unquoted[1].toLowerCase()] = unquoted[2].trim()
            }
        }

        var rawBase = dict["background"] || dict["bg"] || ""
        if (dict["mode"]) {
            root.isDarkTheme = (String(dict["mode"]).trim().toLowerCase() !== "light")
        } else if (rawBase !== "") {
            var probe = toColor(rawBase, "#111111")
            var lum = 0.2126 * probe.r + 0.7152 * probe.g + 0.0722 * probe.b
            root.isDarkTheme = (lum < 0.5)
        } else {
            root.isDarkTheme = true
        }

        var baseFallback = root.isDarkTheme ? "#111111" : "#f5f5f5"
        var fgFallback = root.isDarkTheme ? "#e5e5e5" : "#1a1a1a"
        var base = toColor(rawBase, baseFallback)
        var fg = toColor(dict["foreground"] || dict["fg"], fgFallback)
        var acc = toColor(dict["accent"] || dict["color4"] || dict["color6"], "#b8b8b8")
        var hasSel = Boolean(dict["selection"] || dict["selection_background"])
        var sel = hasSel ? toColor(dict["selection"] || dict["selection_background"], baseFallback) : base
        var hasMut = Boolean(dict["muted"] || dict["color8"])
        var mut = hasMut ? toColor(dict["muted"] || dict["color8"], fgFallback) : fg

        root.bgBase = base

        if (root.isDarkTheme) {
            root.bgDark = dict["dark_background"] ? toColor(dict["dark_background"], "#0a0a0a") : Qt.darker(base, 1.25)
            root.bgSurface = dict["lighter_background"] ? toColor(dict["lighter_background"], "#1a1a1a") : (hasSel ? sel : Qt.lighter(base, 1.3))
            root.bgCard = (hasSel && sel !== base) ? sel : Qt.lighter(base, 1.5)
            root.bgCardHover = Qt.lighter(root.bgCard, 1.15)
            root.border = hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.22)
            root.borderLight = Qt.rgba(acc.r, acc.g, acc.b, 0.4)
            root.textMain = dict["bright_foreground"] ? toColor(dict["bright_foreground"], fgFallback) : fg
            root.textMuted = dict["light_foreground"] ? toColor(dict["light_foreground"], fgFallback) : (hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.72))
            root.textDim = dict["dark_foreground"] ? toColor(dict["dark_foreground"], fgFallback) : (dict["color8"] ? toColor(dict["color8"], fgFallback) : Qt.rgba(fg.r, fg.g, fg.b, 0.55))
        } else {
            root.bgDark = Qt.darker(base, 1.08)
            root.bgSurface = Qt.lighter(base, 1.02)
            root.bgCard = Qt.darker(base, 1.04)
            root.bgCardHover = Qt.darker(root.bgCard, 1.06)
            root.border = hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.22)
            root.borderLight = Qt.rgba(acc.r, acc.g, acc.b, 0.4)
            root.textMain = dict["bright_foreground"] ? toColor(dict["bright_foreground"], fgFallback) : fg
            root.textMuted = dict["light_foreground"] ? toColor(dict["light_foreground"], fgFallback) : (hasMut ? mut : Qt.rgba(fg.r, fg.g, fg.b, 0.72))
            root.textDim = Qt.rgba(fg.r, fg.g, fg.b, 0.55)
        }

        root.accent = acc
        root.accentHover = root.isDarkTheme ? Qt.lighter(acc, 1.15) : Qt.darker(acc, 1.12)
        root.accentSuccess = toColor(dict["bright_green"] || dict["green"], "#a6da95")
        root.accentWarning = toColor(dict["yellow"] || dict["bright_yellow"], "#eed49f")
        root.accentDanger = toColor(dict["red"] || dict["bright_red"], "#ed8796")
    }

    property FileView colorsFile: FileView {
        id: colorsFile
        path: root.homeDir !== "" || Quickshell.env("XDG_STATE_HOME") ? (root.omarchyStateDir + "/theme/colors.toml") : ""
        watchChanges: true
        printErrors: false
        onLoaded: root.loadColors(text())
        onFileChanged: reload()
    }

    property FileView themeNameFile: FileView {
        id: themeNameFile
        path: root.homeDir !== "" || Quickshell.env("XDG_STATE_HOME") ? (root.omarchyStateDir + "/theme.name") : ""
        watchChanges: true
        printErrors: false
        onLoaded: {
            var n = String(text() || "").trim()
            if (n.length > 0 && n !== root.themeName) {
                root.themeName = n
                root.lastLoadedRaw = ""
                colorsFile.reload()
            }
        }
        onFileChanged: {
            reload()
            root.lastLoadedRaw = ""
            colorsFile.reload()
        }
    }
}
