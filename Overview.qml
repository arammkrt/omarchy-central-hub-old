import QtQuick
import QtQuick.Controls as Controls
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "." as Local

Item {
    id: root
    property var shell: null
    property bool opened: false
    // Release focus immediately but retain the last frame until the exit finishes.
    readonly property bool mounted: opened || reveal > 0
    property real reveal: 0
    property int zoomId: -1
    property int capturedId: -1
    property int openingWorkspace: -1
    property var zoomPreview: null
    property rect slotRect: Qt.rect(0, 0, 0, 0)
    property var captureScreen: null
    // An unmapped layer reports 0x0. Lay out against the screen it will open
    // on, so tiles keep their size and survive between opens.
    readonly property var layoutScreen: {
        if (panel.targetScreen) return panel.targetScreen
        const focused = Hyprland.focusedMonitor
        const screens = Quickshell.screens
        return focused && screens.find(screen => screen.name === focused.name) || screens[0] || null
    }
    property bool entranceStarted: false
    property double entranceTime: 0
    // With one output, fullscreen geometry identifies the destination.
    // Multiple outputs still need OverlayWindow's monitor and scale checks.
    readonly property bool entranceReady: panel.contentReady ||
        (Quickshell.screens.length === 1 && panel.surfaceReady && panel.geometryReady)
    onEntranceReadyChanged: if (entranceReady) startEntrance()

    // Measure the real delegate, including centering, monitor scale and scroll.
    function locatePreview() {
        const index = spaces.indexOf(zoomId)
        zoomPreview = null
        if (index < 0) return
        strip.positionViewAtIndex(index, ListView.Contain)
        strip.forceLayout()
        const card = strip.itemAtIndex(index)
        if (!card || card.preview.width <= 0) return
        zoomPreview = card.preview
        // The overlay's centering anchors may still be waiting for the first
        // configure event. Use the known screen size and body-local coordinates.
        const pos = zoomPreview.mapToItem(body, 0, 0)
        const screen = layoutScreen || panel
        slotRect = Qt.rect(pos.x + Math.round((screen.width - body.width) / 2),
                           pos.y + panel.topInset + Math.round((screen.height - panel.topInset - body.height) / 2),
                           zoomPreview.width, zoomPreview.height)
    }
    function startEntrance() {
        if (!opened || entranceStarted || !entranceReady) return
        entranceStarted = true
        entranceTime = Date.now()
        Qt.callLater(function() { if (root.opened) Hyprland.refreshToplevels() })
        animateOverview()
    }
    function animateOverview() {
        motion.stop()
        const end = opened ? 1 : 0
        const ms = root.duration(opened ? 285 : 240)
        if (!ms || reveal === end) {
            reveal = end
            return
        }
        locatePreview()
        motion.to = end
        motion.duration = Math.round(ms * Math.sqrt(Math.abs(end - reveal)))
        motion.start()
    }
    NumberAnimation {
        id: motion
        target: root
        property: "reveal"
        easing.type: Easing.Bezier
        easing.bezierCurve: [0.28, 0.46, 0.30, 1, 1, 1]
    }
    readonly property var preferences: Local.Preferences
    readonly property bool ownCorners: preferences.corners === "rounded"
    // Every rounded shape takes its radius from here. Matching Omarchy, none
    // is rounder than its windows, and sharp corners make everything square.
    function corner(radius) {
        return ownCorners ? radius : Math.min(radius, Style.cornerRadius)
    }
    // Every animation takes its time from here. Zero means it does not run,
    // either by the hub's own setting or Omarchy's reduced motion.
    function duration(ms) {
        return preferences.animations ? Style.duration(ms) : 0
    }
    readonly property string workspacePosition: ["top", "left", "right", "bottom"].includes(preferences.workspacePosition)
        ? preferences.workspacePosition : preferences.vertical ? "left" : "top"
    readonly property bool vertical: workspacePosition === "left" || workspacePosition === "right"
    onWorkspacePositionChanged: {
        if (!mounted) return
        Qt.callLater(function() {
            strip.forceLayout()
            if (strip.currentIndex >= 0)
                strip.positionViewAtIndex(strip.currentIndex, ListView.Contain)
            if (grid.currentIndex >= 0) grid.positionViewAtIndex(grid.currentIndex, GridView.Contain)
            if (resultList.currentIndex >= 0) resultList.positionViewAtIndex(resultList.currentIndex, ListView.Contain)
            if (motion.running) locatePreview()
        })
    }
    property bool inStrip: false
    readonly property var library: shell ? shell.appLibrary : null
    // The top bar's background: "opaque", "glassy" or "none".
    readonly property string barBackground: {
        const bar = shell && shell.barConfig || {}
        return bar.background || (bar.transparent === false ? "opaque" : "none")
    }
    // Clearer than this, and blurred windows compete with the text.
    readonly property int glassyLimit: 65
    readonly property color backdrop: {
        const tint = Commons.Color.bar.background
        const opacityFor = (transparency, limit) => 1 - Math.max(0, Math.min(limit, transparency)) / 100
        const alpha = barBackground === "none" ? opacityFor(preferences.clearTransparency, 90)
            : barBackground === "glassy" ? Math.min(tint.a, opacityFor(preferences.glassyTransparency, glassyLimit))
            : tint.a * opacityFor(preferences.opaqueTransparency, 90)
        return Qt.rgba(tint.r, tint.g, tint.b, alpha)
    }
    // The glassy bar's own opacity, which plugins cannot read. See
    // glassBackground in the shell's Bar.qml.
    readonly property real glassyBarOpacity: Math.min(Commons.Color.bar.background.a, 0.35)
    // The backdrop partway from the bar's opacity (0) to its own (1), eased.
    function fadedBackdrop(progress) {
        const eased = progress * progress * (3 - 2 * progress)
        return Qt.rgba(backdrop.r, backdrop.g, backdrop.b,
            glassyBarOpacity + (backdrop.a - glassyBarOpacity) * eased)
    }
    readonly property color ink: Commons.Color.foreground
    readonly property color accent: Commons.Color.accent
    readonly property var monitor: panel.targetMonitor || Hyprland.focusedMonitor
    readonly property int activeId: monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : 1
    // A workspace click on the exposed bar keeps the overview open.
    onActiveIdChanged: {
        if (!opened) return
        zoomId = activeId
        strip.currentIndex = Math.max(0, spaces.indexOf(activeId))
        if (motion.running) locatePreview()
    }
    readonly property int base: Math.max(0, Math.floor((activeId - 1) / 10) * 10)
    readonly property var spaces: {
        let ids = [1,2,3,4,5].map(n => base + n)
        for (let ws of Hyprland.workspaces.values) {
            if (ws.id > 0 && ws.monitor === monitor && !ids.includes(ws.id)) ids.push(ws.id)
        }
        return ids.sort((a,b) => a-b)
    }
    readonly property var clientsByWorkspace: {
        const groups = {}
        if (!mounted) return groups
        for (const client of Hyprland.toplevels.values) {
            if (!client.wayland || !client.workspace || client.workspace.id <= 0) continue
            const id = client.workspace.id
            if (!groups[id]) groups[id] = []
            groups[id].push(client)
        }
        return groups
    }
    readonly property var appByClient: {
        const apps = {}
        const byAppId = new Map()
        if (!mounted) return apps
        // Refresh lookups when the desktop entry library changes.
        const generation = revision
        for (const client of Hyprland.toplevels.values) {
            if (!client.wayland) continue
            const appId = client.wayland.appId
            if (!byAppId.has(appId)) byAppId.set(appId, DesktopEntries.heuristicLookup(appId))
            apps[client.address] = byAppId.get(appId)
        }
        return apps
    }
    // Every open window, including those on special workspaces such as the scratchpad.
    readonly property var allWindows: {
        const rows = []
        if (!mounted) return rows
        for (const client of Hyprland.toplevels.values) {
            const win = client.wayland
            if (!win || !client.workspace) continue
            const entry = appByClient[client.address]
            rows.push({key: "window:" + client.address, kind: "window", win: win, address: client.address, desktopId: entry ? entry.id : "",
                       ws: client.workspace.id, wsName: client.workspace.name, name: win.title || win.appId,
                       icon: entry ? entry.icon : win.appId, appId: win.appId})
        }
        return rows
    }
    readonly property var windows: allWindows.filter(w => w.ws > 0)
    function placeOf(row) {
        if (row.ws > 0) return strings.t("workspace").arg(Commons.I18n.formatNumber(row.ws))
        const name = String(row.wsName || "").replace(/^special:?/, "")
        return !name || name === "scratchpad" ? strings.t("scratchpad") : name
    }

    // Preview: every open window at once, never overlapping.
    property bool previewOpen: false
    readonly property bool previewShown: mounted && previewOpen && !searching && !settingsOpen
    // Window geometry from Hyprland, by address.
    readonly property var geometry: {
        const found = {}
        if (!mounted) return found
        for (const client of Hyprland.toplevels.values) {
            const info = client.lastIpcObject || {}
            if (info.at && info.size && info.size[0] > 0 && info.size[1] > 0)
                found[client.address] = {x: info.at[0], y: info.at[1], width: info.size[0], height: info.size[1],
                                         recency: info.focusHistoryID, opened: parseInt(info.stableId, 16)}
        }
        return found
    }
    // In the order they were opened, which no move or resize changes. A window
    // Hyprland has not described yet is new, so it goes last.
    readonly property var previewWindows: {
        const opened = row => {
            const known = geometry[row.address]
            return known && known.opened >= 0 ? known.opened : Number.MAX_SAFE_INTEGER
        }
        return allWindows.slice().sort((a, b) => opened(a) - opened(b) || (a.address < b.address ? -1 : 1))
    }
    function openPreview() {
        navigate("", false)
        previewOpen = true
        selectFirst()
        Hyprland.refreshToplevels()
    }
    // Move through Preview, Applications and Omarchy.
    function stepTab(step) {
        const next = ((section ? 2 : previewOpen ? 0 : 1) + step + 3) % 3
        openTab(next)
    }
    readonly property string startTab: ["apps", "omarchy"].includes(preferences.startTab) ? preferences.startTab : "preview"
    // Address of the window in use when the overview opened.
    property string openedFrom: ""
    // Leaves keyboard focus alone, so the setup window can call it.
    function showStartTab() {
        history = []
        section = startTab === "omarchy" ? "root" : ""
        previewOpen = startTab === "preview"
        selectFirst()
    }
    function openTab(index) {
        if (index === 0) openPreview()
        else navigate(index === 2 ? "root" : "", false)
    }
    readonly property bool fixedSizes: preferences.previewSizes !== "dynamic"
    // Rows like a photo wall: windows in a row share one height, and either
    // every row is equally wide or, when that would leave the windows much
    // smaller, every row is equally tall and centered. The order never changes.
    function spreadWindows(rows, width, height, gap, caption) {
        const screen = layoutScreen || panel
        const count = rows.length
        // Very narrow windows get a wider slot, so their titles stay readable.
        const shapes = rows.map(row => {
            const size = geometry[row.address] || screen
            return Math.max(0.6, Math.min(3.5, size.width / Math.max(1, size.height)))
        })
        const sums = [0]
        for (const shape of shapes) sums.push(sums[sums.length - 1] + shape)
        let best = null
        for (let lines = 1; lines <= count; lines++) {
            const ideal = sums[count] / lines
            // cuts[i] is the most even way to split the first i windows into
            // the rows so far.
            let cuts = [{cost: 0}]
            for (let line = 1; line <= lines; line++) {
                const next = []
                for (let end = line; end <= count; end++) {
                    for (let start = line - 1; start < end; start++) {
                        if (!cuts[start]) continue
                        const cost = cuts[start].cost + Math.pow(sums[end] - sums[start] - ideal, 2)
                        // On a tie, the fuller row goes on top.
                        if (!next[end] || cost < next[end].cost + 0.0001) next[end] = {cost: cost, start: start, before: cuts[start]}
                    }
                }
                cuts = next
            }
            const split = []
            for (let cut = cuts[count], end = count; cut && cut.before; end = cut.start, cut = cut.before)
                split.unshift({start: cut.start, gaps: (end - cut.start - 1) * gap, end: end,
                               shape: sums[end] - sums[cut.start]})
            const room = height - lines * caption - (lines - 1) * gap
            const block = Math.min(width, (room + split.reduce((sum, row) => sum + row.gaps / row.shape, 0)) /
                split.reduce((sum, row) => sum + 1 / row.shape, 0))
            const level = Math.min(room / lines, ...split.map(row => (width - row.gaps) / row.shape))
            for (const heights of [split.map(row => (block - row.gaps) / row.shape), split.map(() => level)]) {
                const low = Math.min(...heights)
                if (!(low > 0)) continue
                // Typical preview size, less for uneven heights or ragged edges.
                // A short last row reads as natural, a short one above it as a hole.
                const widths = split.map((row, index) => row.shape * heights[index] + row.gaps)
                let size = 0
                split.forEach((row, index) => {
                    for (let item = row.start; item < row.end; item++)
                        size += Math.log(heights[index] * Math.sqrt(shapes[item])) / count
                })
                const widest = Math.max(...widths)
                const edges = Math.min(widest, ...widths.slice(0, -1)) / widest * (1 + widths[lines - 1] / widest) / 2
                const score = Math.exp(size) * Math.sqrt(low / Math.max(...heights)) * edges
                if (!best || score > best.score) best = {score: score, split: split, heights: heights, widths: widths}
            }
        }
        const placed = {}
        if (!best) return placed
        const lines = best.split.length
        let top = (height - best.heights.reduce((sum, value) => sum + value, 0) - lines * caption - (lines - 1) * gap) / 2
        best.split.forEach((row, index) => {
            const tall = best.heights[index]
            let left = (width - best.widths[index]) / 2
            for (let item = row.start; item < row.end; item++) {
                const wide = shapes[item] * tall
                placed[rows[item].address] = {x: left, y: top, width: wide, height: tall, row: index}
                left += wide + gap
            }
            top += tall + caption + gap
        })
        return placed
    }
    // Equal slots in rows and columns, using the column count that shows a
    // full-screen window largest. Only the number of windows changes the slots.
    function layoutSlots(rows, width, height, gap, caption) {
        const screen = layoutScreen || panel
        const aspect = screen.width / Math.max(1, screen.height)
        let best = null
        for (let columns = 1; columns <= rows.length; columns++) {
            const lines = Math.ceil(rows.length / columns)
            const slotWidth = (width - (columns - 1) * gap) / columns
            const slotHeight = Math.min(slotWidth / aspect, (height - (lines - 1) * gap) / lines - caption)
            const shown = Math.min(slotWidth, slotHeight * aspect)
            if (shown > 0 && (!best || shown > best.shown))
                best = {shown: shown, columns: columns, lines: lines, width: slotWidth, height: slotHeight}
        }
        const placed = {}
        if (!best) return placed
        const top = (height - best.lines * (best.height + caption) - (best.lines - 1) * gap) / 2
        rows.forEach((row, index) => {
            const line = Math.floor(index / best.columns)
            placed[row.address] = {
                x: index % best.columns * (best.width + gap), y: top + line * (best.height + caption + gap),
                width: best.width, height: best.height, row: line
            }
        })
        return placed
    }

    // Reuse the installed menu's JSONC merge, translations and availability
    // checks. Its own overlay stays closed. Route execution goes through IPC.
    // It watches files and runs processes, so load it on first use and keep it.
    property bool menuNeeded: false
    Loader {
        id: menu
        active: root.menuNeeded
        asynchronous: true
        // A fresh menu checks availability itself once its files are read.
        onLoaded: root.guardsRequested = true
        source: "file://" + (Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy") + "/shell/plugins/menu/Menu.qml"
    }
    readonly property bool menuLoading: menuNeeded && (!menu.item || !menu.item.rowsLoaded)
    property bool guardsRequested: false
    function refreshMenuGuards() {
        if (!opened || (!section && !search.text.trim())) return
        menuNeeded = true
        if (guardsRequested || !menu.item) return
        guardsRequested = true
        menu.item.evaluateGuards()
    }

    property string section: ""
    onSectionChanged: refreshMenuGuards()
    property var history: []
    property string pendingRoute: ""
    readonly property bool commandList: !!section && preferences.omarchyView !== "grid"

    property bool settingsOpen: false
    // Shown on every open until the setup is confirmed.
    property bool setupOpen: false

    function finishSetup() {
        preferences.workspacePosition = workspacePosition
        preferences.setupDone = true
        setupOpen = false
        applySuper()
        applyBarButton()
        search.forceActiveFocus()
    }
    function stepFocus(controls, step) {
        const next = controls.findIndex(control => control.activeFocus) + step
        controls[Math.max(0, Math.min(controls.length - 1, next))].forceActiveFocus()
    }
    // Fades one page out before the other fades in. 1 is fully shown.
    property real pageShown: 1
    property bool settingsWanted: false
    function showSettings(show) {
        if (dragApp) return
        settingsWanted = show
        if (opened && root.duration(1)) pageSwap.restart()
        else swapSettings()
    }
    SequentialAnimation {
        id: pageSwap
        NumberAnimation { target: root; property: "pageShown"; to: 0; duration: root.duration(80); easing.type: Easing.InQuad }
        ScriptAction { script: root.swapSettings() }
        NumberAnimation { target: root; property: "pageShown"; to: 1; duration: root.duration(160); easing.type: Easing.OutQuad }
    }
    function swapSettings() {
        const show = settingsWanted
        settingsOpen = show
        if (show) {
            settingsPanel.contentY = 0
            settingsForm.controls[0].forceActiveFocus()
        }
        else search.forceActiveFocus()
    }

    function navigate(id, back, replaceSection) {
        settingsOpen = false
        previewOpen = false
        if (back) history = history.slice(0, -1)
        else if (!replaceSection) history = id && section ? history.concat(section) : []
        section = id
        search.clear()
        inStrip = false
        selectFirst()
        search.forceActiveFocus()
    }
    function goBack() {
        const previousSection = section
        navigate(history.length ? history[history.length - 1] : "", true)
        if (commandList) {
            const index = results.findIndex(row => row.route === previousSection)
            if (index >= 0) {
                grid.currentIndex = index
                grid.positionViewAtIndex(index, GridView.Contain)
            }
        }
    }
    function commands(query, menuSection = section) {
        const model = menu.item
        if (!model || (!query && !menuSection)) return []
        const rows = []
        for (const id of model.itemOrder) {
            const entry = model.item(id)
            if (!entry || id === "root" || id === "apps" || entry.kind === "app") continue
            if (query) {
                if (!model.matchesQuery(entry, query)) continue
            } else if (entry.parent !== menuSection || !model.isVisible(entry) || model.isDisabled(entry)) continue
            rows.push({key: "command:" + id, kind: "command", route: id, name: model.labelFor(entry), glyph: entry.icon || "󰘳", glyphFont: entry.icon && entry.iconFont || Style.font.family,
                       path: query ? model.parentPathFor(id) || "Omarchy" : "",
                       folder: entry.kind !== "action", score: query ? model.searchScore(entry, query) : 0})
        }
        if (query) rows.sort((a,b) => a.score - b.score)
        return rows
    }
    property int revision: 0
    // Closing changes the focused window, which would run the search again and
    // stall the zoom. Keep the last results until the hub is gone.
    readonly property bool closing: !opened && mounted
    property var lastResults: []
    onResultsChanged: if (!closing) lastResults = results
    readonly property var results: {
        if (closing) return lastResults
        let generation = revision
        if (!library) return []
        let query = search.text.trim().toLowerCase()
        if (section && !query) return commands("")
        let matches = query ? windows.filter(w => (w.name + " " + w.appId).toLowerCase().includes(query)) : []
        return matches.concat(library.sortedEntries(query).map(row => ({
            key: "app:" + row.entry.id, kind: "app", name: library.entryName(row.entry), icon: row.entry.icon, desktopId: row.entry.id
        })), commands(query))
    }
    // Update rows in place. A plain array would rebuild every tile and lose the
    // selection whenever any window changes its title during a search.
    ScriptModel {
        id: resultModel
        objectProp: "key"
        values: root.results
    }
    // Browsing uses the grid. A query uses one list grouped by result type.
    readonly property bool searching: !!search.text.trim()
    readonly property Item resultsView: searching ? resultList : previewOpen ? previewArea : grid
    // Prefer a name that starts with the query, then a word that does. An app
    // wins a tie, so its open windows never keep Enter from starting it.
    function bestResult() {
        const query = search.text.trim().toLowerCase()
        let best = 0
        let bestRank = Infinity
        for (let index = 0; index < results.length && bestRank > 0; index++) {
            const name = (results[index].name || "").toLowerCase()
            const match = name.startsWith(query) ? 0 :
                name.split(/[^\p{L}\p{N}]+/u).some(word => word.startsWith(query)) ? 1 : 2
            const rank = match * 2 + (results[index].kind === "app" ? 0 : 1)
            if (rank < bestRank) {
                best = index
                bestRank = rank
            }
        }
        return best
    }
    // Set while a changed query still has to pick its first result.
    property bool selectPending: false
    function selectFirst() {
        selectPending = false
        if (previewOpen && !searching) {
            previewArea.selectRecent()
            return
        }
        if (!searching) {
            grid.currentIndex = grid.count ? 0 : -1
            grid.positionViewAtBeginning()
            return
        }
        resultList.currentIndex = resultList.count ? Math.min(bestResult(), resultList.count - 1) : -1
        resultList.positionViewAtBeginning()
        if (resultList.currentIndex > 0) resultList.positionViewAtIndex(resultList.currentIndex, ListView.Contain)
    }
    Connections {
        target: root.library
        function onAppsChanged() { root.revision++ }
    }
    Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

    property var dragApp: null
    property point dragPoint
    property int dropWorkspace: -1

    function dragTo(app, point) {
        if (!opened) return
        dragApp = app
        dragPoint = body.mapFromItem(null, point.x, point.y)
        const local = strip.mapFromItem(null, point.x, point.y)
        const card = strip.contains(local) ? strip.itemAt(local.x + strip.contentX, local.y + strip.contentY) : null
        dropWorkspace = card && card.modelData !== app.ws ? card.modelData : -1
    }
    function cancelDrag() {
        dragApp = null
        dropWorkspace = -1
    }
    function dropApp() {
        const id = dropWorkspace
        const app = dragApp
        cancelDrag()
        if (!opened || !app || !spaces.includes(id)) return
        if (app.address) {
            // Only move the exact live client grabbed, even if the same
            // application has several windows. Never launch a replacement.
            const source = allWindows.find(w => w.win === app.win && w.address === app.address)
            if (!source || source.ws === id) return
            moveClient(source.address, source.ws, id)
            return
        }
        if (!app.desktopId) return
        // Attach the placement rule directly to the new process. A separate
        // launcher scope would break Hyprland's process tracking.
        const entry = DesktopEntries.byId(app.desktopId)
        if (!entry) return
        if (defaultLaunchers.includes(entry.id)) {
            queuedLaunches = queuedLaunches.concat([{entry: entry, workspace: id}])
            if (!readDefaults.running) readDefaults.running = true
        } else launchOnWorkspace(entry, id, "")
    }

    function launchOnWorkspace(entry, id, alias) {
        if (id === capturedId) capturedId = -1
        trackLaunch(entry, id, alias)
        let args = (entry.command || []).filter(arg => !/^%[a-zA-Z]$/.test(arg))
        if (!args.length) args = ["gtk-launch", "--", entry.id + ".desktop"]
        else if (entry.runInTerminal) args = ["omarchy-launch-tui"].concat(args)
        // Each argument crosses a shell boundary inside a Lua string.
        const cmd = "exec " + args.map(arg => Util.shellQuote(arg)).join(" ")
        Hyprland.dispatch('hl.dsp.exec_cmd(' + JSON.stringify(cmd) +
                          ', { workspace = "' + Number(id) + ' silent" })')
    }

    function moveClient(raw, from, to) {
        const address = String(raw || "").replace(/^0x/i, "")
        if (!/^[0-9a-f]+$/i.test(address) || !(to > 0) || from === to) return
        if (from === capturedId || to === capturedId) capturedId = -1
        Hyprland.dispatch('hl.dsp.window.move({window = "address:0x' + address +
                          '", workspace = "' + Number(to) + '", follow = false})')
        refreshLayout.restart()
    }

    // A launcher may delegate to an existing process, losing its exec rule.
    // Only correct newly mapped, matching clients. Never move a preexisting
    // window or an arbitrary next window when the app cannot be identified.
    property var pendingDrops: []
    readonly property var defaultLaunchers: ["omarchy-browser", "omarchy-terminal", "omarchy-launch-editor"]
    property var queuedLaunches: []
    Process {
        id: readDefaults
        command: ["bash", "-c", 'printf "%s\\n" "$(omarchy-cmd-default-browser)" "$(xdg-terminal-exec --print-id)" "$(cat ~/.local/state/omarchy/defaults/editor 2>/dev/null || echo plain)"']
        stdout: StdioCollector { id: defaultOutput }
        onExited: {
            const aliases = defaultOutput.text.split("\n")
            const launches = root.queuedLaunches
            root.queuedLaunches = []
            for (const launch of launches) {
                const index = root.defaultLaunchers.indexOf(launch.entry.id)
                const alias = (aliases[index] || "").trim().replace(/\.desktop$/, "")
                root.launchOnWorkspace(launch.entry, launch.workspace, alias)
            }
        }
    }
    function trackLaunch(entry, id, alias) {
        const actual = alias ? DesktopEntries.byId(alias) : null
        const names = [entry.id, entry.startupClass, alias, actual && actual.startupClass]
        if (entry.runInTerminal || entry.id === "omarchy-launch-editor") {
            const program = alias || (entry.command || [])[0] || ""
            names.push("org.omarchy." + program.split("/").pop())
        }
        const before = new Set(Hyprland.toplevels.values.map(client => client.address))
        pendingDrops = pendingDrops.concat([{
            id: id, before: before, expires: Date.now() + 8000,
            names: names.filter(Boolean).map(name => name.toLowerCase())
        }])
    }
    Timer {
        interval: 80
        running: root.pendingDrops.length > 0
        repeat: true
        onTriggered: {
            const clients = Hyprland.toplevels.values
            const pending = root.pendingDrops.filter(drop => Date.now() < drop.expires)
            for (const client of clients) {
                if (!pending.length) break
                if (pending.every(drop => drop.before.has(client.address))) continue
                if (!client.wayland || !client.workspace || !(client.workspace.id > 0) || client.wayland.parent) continue
                const appId = (client.wayland.appId || "").toLowerCase()
                const entry = DesktopEntries.heuristicLookup(client.wayland.appId)
                const match = pending.findIndex(drop => !drop.before.has(client.address) &&
                    (drop.names.includes(appId) ||
                     (entry && drop.names.includes(entry.id.toLowerCase()))))
                if (match < 0) continue
                const drop = pending.splice(match, 1)[0]
                for (const other of pending) other.before.add(client.address)
                root.moveClient(client.address, client.workspace.id, drop.id)
                refreshLayout.restart()
            }
            if (pending.length !== root.pendingDrops.length) root.pendingDrops = pending
        }
    }

    // Refresh the neighboring windows' tile sizes after Hyprland reflows them.
    Timer {
        id: refreshLayout
        interval: 150
        onTriggered: if (root.opened) Hyprland.refreshToplevels()
    }

    // Hyprland fades layers in and out by default, on top of the hub's own
    // animation. Turn that off for the hub. A config reload forgets the rule.
    Process {
        id: noFade
        running: true
        command: ["hyprctl", "eval", 'hl.layer_rule({ name = "omarchy-central-hub", match = { namespace = "^omarchy-central-hub$" }, no_anim = true, animation = "none" })']
    }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name !== "configreloaded") return
            noFade.running = true
            root.applySuper()
        }
    }

    // Both switches change things outside the hub, so nothing here runs until
    // the first-launch setup is saved.
    readonly property string pluginId: "io.github.arammkrt.central-hub"
    readonly property string superDescription: "Omarchy Central Hub overview"
    // Something else already uses a tap of Super, so the hub leaves it alone.
    property bool superTaken: false
    readonly property bool superWorks: preferences.openWithSuper && !superTaken
    function applySuper() {
        if (superBinds.running) superBinds.again = true
        else superBinds.running = true
    }
    Process {
        id: superBinds
        property bool again: false
        running: true
        command: ["hyprctl", "binds", "-j"]
        stdout: StdioCollector { id: bindList }
        onExited: {
            if (again) {
                again = false
                Qt.callLater(root.applySuper)
                return
            }
            let binds = []
            try {
                binds = JSON.parse(bindList.text).filter(bind => !bind.submap && (bind.modmask === 64 || !bind.modmask) &&
                    (/^super_[lr]$/i.test(bind.key) || bind.keycode === 133 || bind.keycode === 134))
            } catch (e) {
                console.warn("Could not read the key bindings:", e)
                return
            }
            const ours = binds.filter(bind => bind.description === root.superDescription).length
            root.superTaken = binds.length > ours
            if (!preferences.setupDone || root.superTaken) return
            if (preferences.openWithSuper && !ours) {
                const file = decodeURIComponent(String(Qt.resolvedUrl("super-key.lua")).replace("file://", ""))
                Quickshell.execDetached(["hyprctl", "eval", "dofile(" + JSON.stringify(file) + ")"])
            } else if (!preferences.openWithSuper && ours) {
                Quickshell.execDetached(["hyprctl", "eval", 'hl.unbind("SUPER + Super_L") hl.unbind("SUPER + Super_R")'])
            }
        }
    }
    // Swaps the two buttons' places on the bar. BarWidget.qml hides the hub's.
    function applyBarButton() {
        if (!preferences.setupDone) return
        Quickshell.execDetached(["bash", "-c", preferences.replaceMenuButton ? `
            omarchy-shell shell listPlugins | jq -e 'any(.[]; .id == "omarchy.menu" and .enabled)' >/dev/null || exit 0
            omarchy-shell shell putBarWidget "$0" '{"before": "omarchy.menu"}'
            omarchy-shell shell moveBarWidget "$0" '{"before": "omarchy.menu"}'
            omarchy-shell shell setPluginEnabled omarchy.menu false`
            : `omarchy-shell shell putBarWidget omarchy.menu "{\\"before\\": \\"$0\\"}"`, pluginId])
    }
    // Omarchy has no removal hook, but it unloads a plugin before deleting it.
    // Restarts and updates unload it too, and only a removal or switching the
    // plugin off takes it out of shell.json. The script is inline because the
    // plugin's files are gone by the time it runs.
    Component.onDestruction: {
        if (!preferences.setupDone) return
        Quickshell.execDetached(["bash", "-c", `
            sleep 1
            config="$HOME/.config/omarchy/shell.json"
            jq -e . "$config" >/dev/null 2>&1 || exit 0
            [[ -e $3 ]] && jq -e --arg id "$0" 'any(.. | objects; .id? == $id)' "$config" >/dev/null && exit 0
            if hyprctl binds -j | jq -e --arg ours "$1" '
                [.[] | select(.modmask == 64 and (.key | test("^super_[lr]$"; "i"))) | .description]
                | length > 0 and all(. == $ours)' >/dev/null; then
                hyprctl eval 'hl.unbind("SUPER + Super_L") hl.unbind("SUPER + Super_R")'
            fi
            [[ $2 == true ]] && omarchy-shell shell putBarWidget omarchy.menu '{"section": "left", "index": 0}'`,
            pluginId, superDescription, String(preferences.replaceMenuButton),
            decodeURIComponent(String(Qt.resolvedUrl("manifest.json")).replace("file://", ""))])
    }
    // Nothing opens the hub before the setup is saved, so show it unasked.
    Timer {
        interval: 1500
        running: true
        onTriggered: {
            if (preferences.setupDone) {
                if (preferences.replaceMenuButton) root.applyBarButton()
            } else if (!root.opened && root.shell) root.shell.summon(root.pluginId, "{}")
        }
    }

    // Hyprland signals the running shell directly, with no process per tap.
    // A release binding sends only the released half of the shortcut.
    GlobalShortcut {
        appid: "omarchy-central-hub"
        name: "toggle"
        description: "Toggle the Omarchy Central Hub overview"
        onReleased: if (root.shell) root.shell.toggle(root.pluginId, "{}")
    }

    function open(payload) {
        launchPending()
        // Read this before the overview takes focus from the window.
        openedFrom = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : ""
        hoveredPreview = ""
        pageSwap.stop()
        pageShown = 1
        settingsOpen = false
        setupOpen = !preferences.setupDone
        guardsRequested = false
        pendingFocus = ""
        pendingRoute = ""
        section = ""
        previewOpen = false
        history = []
        search.clear()
        inStrip = false
        zoomId = activeId
        entranceStarted = false
        if (!mounted) {
            openingWorkspace = activeId
            capturedId = activeId
            // Reduced motion has no zoom, so it needs no desktop still.
            captureScreen = monitor && root.duration(1)
                ? Quickshell.screens.find(screen => screen.name === monitor.name) || null : null
        }
        opened = true
        showStartTab()
        startEntrance()
        refreshLater.restart()
        Qt.callLater(function() {
            strip.currentIndex = Math.max(0, spaces.indexOf(activeId))
            selectFirst()
            if (setupOpen) {
                setupForm.firstPicker.forceActiveFocus()
                // Focus can scroll before the form has its size. The switches
                // at the top have to be seen before anything is saved.
                setupScroll.contentY = 0
            }
            else search.forceActiveFocus()
        })
    }
    // Allow newly installed icons to appear and coalesce rapid reopens.
    property double lastIconRefresh: 0
    Timer {
        id: refreshLater
        interval: 320
        onTriggered: {
            if (!root.opened || !root.library || Date.now() - root.lastIconRefresh < 5000) return
            root.lastIconRefresh = Date.now()
            root.library.refreshIcons()
        }
    }
    function close() {
        if (!opened) return
        cancelDrag()
        // Releasing exclusive keyboard focus can restore the window that
        // had focus on entry. Save the destination before that happens.
        if (!pendingFocus && activeId > 0 && activeId !== openingWorkspace) {
            zoomId = activeId
            pendingFocus = workspaceFocus(activeId)
        }
        opened = false
        animateOverview()
    }
    // Dispatch only after the layer unmaps so Hyprland's focus restoration
    // cannot override the selected window. Reopening cancels pending focus.
    property string pendingFocus: ""
    // An app starting up takes frames from the closing zoom, so it starts
    // right after. Reopening before then starts it at once.
    property var pendingLaunch: null
    function launchPending() {
        const app = pendingLaunch
        pendingLaunch = null
        if (app) library.launch(app.id, app.name)
    }
    onMountedChanged: {
        if (!mounted) {
            zoomPreview = null
            capturedId = -1
            captureScreen = null
            if (section) section = ""
            if (search.text) search.clear()
        }
        if (!mounted && pendingRoute) {
            const route = pendingRoute
            pendingRoute = ""
            Qt.callLater(function() {
                if (!root.opened) Util.execArgv(["omarchy-menu", "summon", route])
            })
        }
        if (!mounted) Qt.callLater(launchPending)
        if (!mounted && pendingFocus) {
            const action = pendingFocus
            pendingFocus = ""
            Qt.callLater(function() { if (!root.opened) Hyprland.dispatch(action) })
        }
    }
    function workspaceFocus(id) {
        return 'hl.dsp.focus({ workspace = "' + Number(id) + '" })'
    }
    function chooseSpace(id) {
        if (!(id > 0)) return
        zoomId = id
        if (id !== activeId) pendingFocus = workspaceFocus(id)
        close()
    }
    function choose(row, fromParent) {
        if (!row) return
        if (row.route) {
            const entry = menu.item && menu.item.item(row.route)
            if (!entry || !menu.item.isVisible(entry) || menu.item.isDisabled(entry)) return
            if (entry.kind === "menu" && !entry.provider) {
                if (entry.id !== section) navigate(entry.id, false, fromParent)
            } else {
                pendingRoute = entry.id
                close()
            }
            return
        }
        // An app always starts, even with a window open elsewhere. Only a
        // window row goes to that window.
        if (!row.win) {
            pendingLaunch = row.desktopId ? {id: row.desktopId, name: row.name} : null
            close()
            return
        }

        // Focus the exact client across workspaces after releasing the overlay.
        let address = String(row.address || "").replace(/^0x/i, "")
        if (!/^[0-9a-f]+$/i.test(address)) {
            close()
            if (row.win) row.win.activate()
            return
        }
        zoomId = row.ws
        // Focus alone leaves a floating window beneath the ones covering it.
        const selector = 'window = "address:0x' + address + '"'
        pendingFocus = 'function() hl.dispatch(hl.dsp.focus({ ' + selector + ' })) ' +
            'hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", ' + selector + ' })) end'
        close()
    }
    function key(event) {
        let k = Util.readingKey(event)
        if (dragApp) {
            if (k === Qt.Key_Escape) cancelDrag()
            event.accepted = true
            return
        }
        const inPreview = previewOpen && !searching
        let view = inStrip ? strip : resultsView
        let step = inStrip || searching ? 1 : grid.columns
        const towardWorkspaces = workspacePosition === "top" ? Qt.Key_Up :
            workspacePosition === "bottom" ? Qt.Key_Down :
            workspacePosition === "left" ? Qt.Key_Left : Qt.Key_Right
        const towardApps = workspacePosition === "top" ? Qt.Key_Down :
            workspacePosition === "bottom" ? Qt.Key_Up :
            workspacePosition === "left" ? Qt.Key_Right : Qt.Key_Left
        const appIndex = resultsView.currentIndex
        const atWorkspaceEdge = inPreview ? previewArea.neighbor(towardWorkspaces) < 0 : appIndex < 0 ||
            (workspacePosition === "top" ? appIndex < step :
             workspacePosition === "bottom" ? appIndex + step >= resultsView.count :
             workspacePosition === "left" ? appIndex % step === 0 :
             (appIndex + 1) % step === 0 || appIndex === resultsView.count - 1)
        if ((event.modifiers & Qt.ControlModifier) && k === Qt.Key_Comma) {
            showSettings(true)
        } else if (k === Qt.Key_Escape) {
            if (search.text) search.clear()
            else if (section === "root" && !history.length) {
                // Back out to the opening tab, and close from there.
                if (startTab === "omarchy") close()
                else openTab(startTab === "preview" ? 0 : 1)
            } else if (section) goBack()
            else close()
        } else if (k === Qt.Key_Backspace && !search.text && section) {
            goBack()
        } else if ((event.modifiers & Qt.ControlModifier) && (k === Qt.Key_Tab || k === Qt.Key_Backtab)) {
            stepTab(k === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) ? -1 : 1)
        } else if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
            inStrip = !inStrip
        } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (inStrip) chooseSpace(spaces[strip.currentIndex])
            else choose((inPreview ? previewWindows : results)[searching && selectPending ? bestResult() : resultsView.currentIndex])
        } else if (!inStrip && searching && (k === Qt.Key_Left || k === Qt.Key_Right)) {
            // Left and Right edit the query. Right past its end opens a menu.
            const row = results[resultList.currentIndex]
            if (k === Qt.Key_Left || search.cursorPosition < search.length || !row || !row.folder) return
            choose(row)
        } else if (!inStrip && commandList && k === Qt.Key_Right) {
            choose(results[grid.currentIndex])
        } else if (!inStrip && commandList && k === Qt.Key_Left) {
            if (section !== "root") goBack()
        } else if (!inStrip && event.key === towardWorkspaces && atWorkspaceEdge) {
            inStrip = true
        } else if (inStrip && event.key === towardApps) {
            inStrip = false
        } else if (inStrip && event.key === towardWorkspaces) {
            // The workspace rail is already at the edge of the overview.
            event.accepted = true
        } else if (!inStrip && inPreview && [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down].includes(event.key)) {
            previewArea.select(previewArea.neighbor(event.key))
        } else if ([Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down].includes(k)) {
            let delta = k === Qt.Key_Left ? -1 : k === Qt.Key_Right ? 1 : k === Qt.Key_Up ? -step : step
            if (view.count) view.currentIndex = Math.max(0, Math.min(view.count-1, view.currentIndex + delta))
        } else return
        event.accepted = true
    }

    component LabelText: Text {
        textFormat: Text.PlainText
        color: root.ink
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
    }
    // One tab stop. Left and Right change the value, which applies immediately.
    component OptionGroup: Item {
        id: group
        required property var options
        required property string value
        signal picked(string value)

        activeFocusOnTab: true
        Keys.onPressed: event => {
            const key = Util.readingKey(event)
            if (key !== Qt.Key_Left && key !== Qt.Key_Right) return
            const index = options.findIndex(option => option.value === value)
            const next = Math.max(0, Math.min(options.length - 1, index + (key === Qt.Key_Left ? -1 : 1)))
            if (next !== index) picked(options[next].value)
            event.accepted = true
        }
        function pick(value) {
            forceActiveFocus()
            picked(value)
        }
    }
    component SettingsCard: Rectangle {
        width: parent.width
        radius: root.corner(Style.space(12))
        color: Util.alpha(root.ink, 0.05)
        border.color: Util.alpha(root.ink, 0.10)
    }
    component SettingHelp: LabelText {
        opacity: 0.65
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideNone
        wrapMode: Text.WordWrap
    }
    // A setting's name with its explanation below.
    component SettingText: Column {
        property alias title: settingTitle.text
        property alias help: settingHelp.text
        spacing: Style.space(4)
        LabelText { id: settingTitle; width: parent.width }
        SettingHelp { id: settingHelp; width: parent.width }
    }
    component GroupLabel: LabelText {
        opacity: 0.65
        font.bold: true
    }

    component AppIcon: Item {
        required property string iconName
        required property string label
        Image {
            id: picture
            anchors.fill: parent
            source: root.library && parent.iconName ? root.library.iconSource(parent.iconName) : ""
            sourceSize: Qt.size(width * 2, height * 2)
            fillMode: Image.PreserveAspectFit
            mipmap: true
            // Mapping the layer briefly changes its pixel ratio, which reloads
            // every icon. Decode off the main thread and keep the old pixels.
            asynchronous: true
            retainWhileLoading: true
        }
        LabelText {
            anchors.centerIn: parent
            visible: picture.status === Image.Null || picture.status === Image.Error
            text: parent.label.slice(0,1).toUpperCase()
            font.pixelSize: parent.height * 0.6
        }
    }

    // A setting with its choices in one segmented control.
    component PickerRow: Item {
        id: pickerRow
        property alias title: pickerText.title
        property alias help: pickerText.help
        property alias options: segments.options
        property alias value: segments.value
        readonly property alias picker: segments
        signal picked(string value)
        signal focused
        height: pickerText.height + 2 * Style.space(14)
        SettingText {
            id: pickerText
            anchors.left: parent.left
            anchors.leftMargin: Style.space(16)
            anchors.right: segments.left
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
        }
        OptionGroup {
            id: segments
            onActiveFocusChanged: if (activeFocus) pickerRow.focused()
            anchors.right: parent.right
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            width: segmentRow.width + Style.space(6)
            height: Style.space(34)
            options: []
            value: ""
            onPicked: value => pickerRow.picked(value)
            Accessible.role: Accessible.Grouping
            Accessible.name: pickerRow.title
            Accessible.description: pickerRow.help
            Rectangle {
                anchors.fill: parent
                radius: root.corner(Style.space(9))
                color: Util.alpha(root.ink, 0.07)
                border.width: segments.activeFocus ? 2 : 0
                border.color: root.ink
            }
            Row {
                id: segmentRow
                anchors.centerIn: parent
                Repeater {
                    model: segments.options
                    Rectangle {
                        id: segment
                        required property var modelData
                        readonly property bool selected: modelData.value === segments.value
                        width: segmentLabel.implicitWidth + Style.space(32)
                        height: segments.height - Style.space(6)
                        radius: root.corner(Style.space(7))
                        color: selected ? Util.alpha(root.accent, 0.20) :
                            Util.alpha(root.ink, segmentHover.hovered ? 0.08 : 0)
                        Accessible.role: Accessible.RadioButton
                        Accessible.name: modelData.label
                        Accessible.checkable: true
                        Accessible.checked: selected
                        Accessible.onPressAction: segments.pick(modelData.value)
                        HoverHandler { id: segmentHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: segments.pick(segment.modelData.value) }
                        LabelText {
                            id: segmentLabel
                            anchors.centerIn: parent
                            color: segment.selected ? root.ink : Util.alpha(root.ink, 0.6)
                            text: segment.modelData.label
                        }
                    }
                }
            }
        }
    }

    // A percentage in steps of 5. Left and Right change it when focused.
    component ToggleRow: Item {
        id: toggleRow
        property alias title: toggleText.title
        property alias help: toggleText.help
        property bool checked: false
        signal toggled()
        signal focused()
        height: toggleText.height + 2 * Style.space(14)
        activeFocusOnTab: true
        onActiveFocusChanged: if (activeFocus) focused()
        function toggle() {
            forceActiveFocus()
            toggled()
        }
        Keys.onSpacePressed: toggle()
        Keys.onReturnPressed: toggle()
        Keys.onEnterPressed: toggle()
        Accessible.role: Accessible.CheckBox
        Accessible.name: title
        Accessible.description: help
        Accessible.checkable: true
        Accessible.checked: checked
        Accessible.onToggleAction: toggle()
        Rectangle {
            anchors.fill: parent
            anchors.margins: Style.space(4)
            radius: root.corner(Style.space(9))
            color: Util.alpha(root.ink, toggleHover.hovered ? 0.06 : 0)
            border.width: toggleRow.activeFocus ? 2 : 0
            border.color: root.ink
        }
        SettingText {
            id: toggleText
            anchors.left: parent.left
            anchors.leftMargin: Style.space(16)
            anchors.right: toggleSwitch.left
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
        }
        Row {
            id: toggleSwitch
            anchors.right: parent.right
            anchors.rightMargin: Style.space(16)
            anchors.verticalCenter: parent.verticalCenter
            // The shell's switch always slides its knob. Without animations,
            // each change builds a new switch, which starts in its place.
            Repeater {
                model: root.duration(1) ? [true] : [toggleRow.checked]
                ToggleSwitch {
                    interactive: false
                    rounded: root.corner(1) > 0
                    checked: toggleRow.checked
                }
            }
        }
        HoverHandler { id: toggleHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: toggleRow.toggle() }
    }
    component SliderRow: Item {
        id: slider
        property string title
        property bool inUse: false
        property int value: 0
        property int limit: 90
        readonly property int shown: Math.max(0, Math.min(limit, value))
        signal picked(int value)

        width: parent.width
        height: Style.space(44)
        activeFocusOnTab: true
        function pick(next) {
            next = Math.max(0, Math.min(limit, Math.round(next / 5) * 5))
            if (next !== value) picked(next)
        }
        Keys.onPressed: event => {
            const key = Util.readingKey(event)
            if (key !== Qt.Key_Left && key !== Qt.Key_Right) return
            pick(shown + (key === Qt.Key_Left ? -5 : 5))
            event.accepted = true
        }
        Accessible.role: Accessible.Slider
        Accessible.name: title
        Accessible.description: sliderValue.text
        Accessible.onIncreaseAction: pick(shown + 5)
        Accessible.onDecreaseAction: pick(shown - 5)
        Rectangle {
            anchors.fill: parent
            anchors.margins: Style.space(4)
            radius: root.corner(Style.space(9))
            color: "transparent"
            border.width: slider.activeFocus ? 2 : 0
            border.color: root.ink
        }
        LabelText {
            id: sliderTitle
            anchors.left: parent.left
            anchors.leftMargin: Style.space(16)
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(190)
            color: slider.inUse ? root.ink : Util.alpha(root.ink, 0.6)
            text: slider.title + (slider.inUse ? "  ·  " + strings.t("inUse") : "")
        }
        Item {
            id: track
            anchors.left: sliderTitle.right
            anchors.right: sliderValue.left
            anchors.rightMargin: Style.space(8)
            height: parent.height
            readonly property real knob: Style.space(16)
            readonly property real fraction: slider.shown / Math.max(1, slider.limit)
            Rectangle {
                x: track.knob / 2
                width: parent.width - track.knob
                height: Style.space(4)
                radius: root.corner(height / 2)
                anchors.verticalCenter: parent.verticalCenter
                color: Util.alpha(root.ink, 0.18)
                Rectangle {
                    anchors.left: parent.left
                    width: parent.width * track.fraction
                    height: parent.height
                    radius: parent.radius
                    color: root.accent
                }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                x: (parent.width - width) * (Commons.I18n.rightToLeft ? 1 - track.fraction : track.fraction)
                width: track.knob
                height: width
                radius: root.corner(width / 2)
                color: root.ink
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                // Keep drags from scrolling the page.
                preventStealing: true
                function follow(x) {
                    const fraction = (x - track.knob / 2) / Math.max(1, width - track.knob)
                    slider.pick((Commons.I18n.rightToLeft ? 1 - fraction : fraction) * slider.limit)
                }
                onPressed: mouse => { slider.forceActiveFocus(); follow(mouse.x) }
                onPositionChanged: mouse => { if (pressed) follow(mouse.x) }
            }
        }
        LabelText {
            id: sliderValue
            anchors.right: parent.right
            anchors.rightMargin: Style.space(16)
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(40)
            horizontalAlignment: Text.AlignRight
            text: Commons.I18n.formatNumber(slider.shown) + "%"
        }
    }

    // Shared by the settings page and the first-launch setup, which leaves
    // out the background controls.
    component SettingsForm: Grid {
        id: form
        property bool showBackground: true
        readonly property Item firstPicker: startRow.picker
        readonly property var controls: [superRow, barButtonRow, startRow.picker, sizesRow.picker, closeRow, animationsRow, cornersRow.picker, layoutPicker, previewRow.picker, viewRow.picker]
            .concat(showBackground ? [opaqueRow, glassyRow, clearRow] : [])
        signal controlFocused(Item control)
        columns: showBackground && width >= Style.space(920) ? 2 : 1
        columnSpacing: Style.space(20)
        rowSpacing: Style.space(18)
        readonly property real sectionWidth: (width - (columns - 1) * columnSpacing) / columns

        Column {
            width: form.sectionWidth
            spacing: Style.space(8)
            GroupLabel {
                visible: form.showBackground
                width: parent.width
                text: strings.t("generalSettings")
            }
            SettingsCard {
                height: cornersRow.y + cornersRow.height
                // One of these two has to stay on, or nothing opens the hub.
                ToggleRow {
                    id: superRow
                    width: parent.width
                    title: strings.t("openWithSuper")
                    help: strings.t(root.superTaken ? "superTaken" : checked && !preferences.replaceMenuButton ? "keepOne" : "openWithSuperHelp")
                    checked: preferences.openWithSuper
                    onToggled: {
                        if (checked && !preferences.replaceMenuButton) return
                        preferences.openWithSuper = !preferences.openWithSuper
                        root.applySuper()
                    }
                    onFocused: form.controlFocused(superRow)
                }
                Rectangle {
                    y: barButtonRow.y
                    x: Style.space(16)
                    width: parent.width - 2 * x
                    height: 1
                    color: Util.alpha(root.ink, 0.10)
                }
                ToggleRow {
                    id: barButtonRow
                    y: superRow.height
                    width: parent.width
                    title: strings.t("replaceButton")
                    help: strings.t(checked && !root.superWorks ? "keepOne" : "replaceButtonHelp")
                    checked: preferences.replaceMenuButton
                    onToggled: {
                        if (checked && !root.superWorks) return
                        preferences.replaceMenuButton = !preferences.replaceMenuButton
                        root.applyBarButton()
                    }
                    onFocused: form.controlFocused(barButtonRow)
                }
                Rectangle {
                    y: startRow.y
                    x: Style.space(16)
                    width: parent.width - 2 * x
                    height: 1
                    color: Util.alpha(root.ink, 0.10)
                }
                PickerRow {
                    id: startRow
                    y: barButtonRow.y + barButtonRow.height
                    width: parent.width
                    title: strings.t("startTab")
                    help: strings.t("startTabHelp")
                    options: [
                        {value: "preview", label: strings.t("preview")},
                        {value: "apps", label: strings.t("apps")},
                        {value: "omarchy", label: "Omarchy"}
                    ]
                    value: root.startTab
                    onPicked: value => {
                        preferences.startTab = value
                        if (root.setupOpen) root.showStartTab()
                    }
                    onFocused: form.controlFocused(startRow.picker)
                }
                Rectangle {
                    y: sizesRow.y
                    x: Style.space(16)
                    width: parent.width - 2 * x
                    height: 1
                    color: Util.alpha(root.ink, 0.10)
                }
                PickerRow {
                    id: sizesRow
                    y: startRow.y + startRow.height
                    width: parent.width
                    title: strings.t("previewSizes")
                    help: strings.t(root.fixedSizes ? "sizesFixedHelp" : "sizesDynamicHelp")
                    options: [
                        {value: "fixed", label: strings.t("sizesFixed")},
                        {value: "dynamic", label: strings.t("sizesDynamic")}
                    ]
                    value: root.fixedSizes ? "fixed" : "dynamic"
                    onPicked: value => preferences.previewSizes = value
                    onFocused: form.controlFocused(sizesRow.picker)
                }
                Rectangle {
                    y: closeRow.y
                    x: Style.space(16)
                    width: parent.width - 2 * x
                    height: 1
                    color: Util.alpha(root.ink, 0.10)
                }
                ToggleRow {
                    id: closeRow
                    y: sizesRow.y + sizesRow.height
                    width: parent.width
                    title: strings.t("closeButtons")
                    help: strings.t("closeButtonsHelp")
                    checked: preferences.closeButtons
                    onToggled: preferences.closeButtons = !preferences.closeButtons
                    onFocused: form.controlFocused(closeRow)
                }
                Rectangle {
                    y: animationsRow.y
                    x: Style.space(16)
                    width: parent.width - 2 * x
                    height: 1
                    color: Util.alpha(root.ink, 0.10)
                }
                ToggleRow {
                    id: animationsRow
                    y: closeRow.y + closeRow.height
                    width: parent.width
                    title: strings.t("animations")
                    help: strings.t("animationsHelp")
                    checked: preferences.animations
                    onToggled: preferences.animations = !preferences.animations
                    onFocused: form.controlFocused(animationsRow)
                }
                Rectangle {
                    y: cornersRow.y
                    x: Style.space(16)
                    width: parent.width - 2 * x
                    height: 1
                    color: Util.alpha(root.ink, 0.10)
                }
                PickerRow {
                    id: cornersRow
                    y: animationsRow.y + animationsRow.height
                    width: parent.width
                    title: strings.t("corners")
                    help: strings.t(root.ownCorners ? "cornersRoundedHelp" : "cornersMatchHelp")
                    options: [
                        {value: "omarchy", label: strings.t("cornersMatch")},
                        {value: "rounded", label: strings.t("cornersRounded")}
                    ]
                    value: root.ownCorners ? "rounded" : "omarchy"
                    onPicked: value => preferences.corners = value
                    onFocused: form.controlFocused(cornersRow.picker)
                }
            }
        }
        Column {
            width: form.sectionWidth
            spacing: Style.space(8)
            GroupLabel {
                width: parent.width
                text: strings.t("workspaces")
            }
            SettingsCard {
                height: previewRow.y + previewRow.height
                SettingHelp {
                    id: layoutHelp
                    x: Style.space(14)
                    y: x
                    width: parent.width - 2 * x
                    text: strings.t("workspacesHelp")
                }
                OptionGroup {
                    id: layoutPicker
                    onActiveFocusChanged: if (activeFocus) form.controlFocused(layoutPicker)
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: layoutHelp.bottom
                    anchors.margins: Style.space(14)
                    height: layoutRow.height
                    options: [
                        {value: "top", label: strings.t("positionTop")},
                        {value: "left", label: strings.t("positionLeft")},
                        {value: "right", label: strings.t("positionRight")},
                        {value: "bottom", label: strings.t("positionBottom")}
                    ]
                    value: root.workspacePosition
                    onPicked: value => preferences.workspacePosition = value
                    Accessible.role: Accessible.Grouping
                    Accessible.name: strings.t("workspaces")
                    Accessible.description: strings.t("workspacesHelp")
                    Row {
                        id: layoutRow
                        width: parent.width
                        spacing: Style.space(12)
                        Repeater {
                            model: layoutPicker.options
                            Column {
                                id: layoutOption
                                required property var modelData
                                readonly property bool selected: modelData.value === layoutPicker.value
                                width: (layoutRow.width - 3 * layoutRow.spacing) / 4
                                spacing: Style.space(8)
                                Accessible.role: Accessible.RadioButton
                                Accessible.name: modelData.label
                                Accessible.checkable: true
                                Accessible.checked: selected
                                Accessible.onPressAction: layoutPicker.pick(modelData.value)
                                Rectangle {
                                    id: thumb
                                    width: parent.width
                                    height: Math.round(Math.min(width * 0.62, Style.space(68)))
                                    radius: root.corner(Style.space(8))
                                    color: Util.alpha(layoutOption.selected ? root.accent : root.ink,
                                        layoutOption.selected ? 0.12 : layoutHover.hovered ? 0.09 : 0.03)
                                    border.width: layoutOption.selected ? 2 : 1
                                    border.color: !layoutOption.selected ? Util.alpha(root.ink, 0.18) :
                                        layoutPicker.activeFocus ? root.ink : root.accent
                                    HoverHandler { id: layoutHover; cursorShape: Qt.PointingHandCursor }
                                    TapHandler { onTapped: layoutPicker.pick(layoutOption.modelData.value) }
                                    // The rail's side is physical, so place both parts by x.
                                    Item {
                                        id: sketch
                                        readonly property string side: layoutOption.modelData.value
                                        readonly property bool vertical: side === "left" || side === "right"
                                        readonly property real gap: Style.space(5)
                                        readonly property real rail: Math.round((vertical ? width : height) * 0.24)
                                        x: Style.space(9)
                                        y: x
                                        width: parent.width - 2 * x
                                        height: parent.height - 2 * y
                                        Rectangle {
                                            x: sketch.side === "right" ? sketch.width - width : 0
                                            y: sketch.side === "bottom" ? sketch.height - height : 0
                                            width: sketch.vertical ? sketch.rail : sketch.width
                                            height: sketch.vertical ? sketch.height : sketch.rail
                                            radius: root.corner(3)
                                            color: layoutOption.selected ? root.accent : Util.alpha(root.ink, 0.45)
                                        }
                                        Rectangle {
                                            x: sketch.side === "left" ? sketch.rail + sketch.gap : 0
                                            y: sketch.side === "top" ? sketch.rail + sketch.gap : 0
                                            width: sketch.width - (sketch.vertical ? sketch.rail + sketch.gap : 0)
                                            height: sketch.height - (sketch.vertical ? 0 : sketch.rail + sketch.gap)
                                            radius: root.corner(3)
                                            color: Util.alpha(root.ink, 0.13)
                                        }
                                    }
                                }
                                LabelText {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    color: layoutOption.selected ? root.ink : Util.alpha(root.ink, 0.6)
                                    text: layoutOption.modelData.label
                                }
                            }
                        }
                    }
                }
                Rectangle {
                    y: previewRow.y
                    x: Style.space(16)
                    width: parent.width - 2 * x
                    height: 1
                    color: Util.alpha(root.ink, 0.10)
                }
                PickerRow {
                    id: previewRow
                    y: layoutPicker.y + layoutPicker.height + Style.space(14)
                    width: parent.width
                    title: strings.t("livePreviews")
                    help: strings.t({always: "previewsAllHelp", hovered: "previewsHoveredHelp",
                        off: "previewsStillsHelp"}[root.livePreviews] || "previewsAutoHelp")
                    options: [
                        {value: "auto", label: strings.t("previewsAuto")},
                        {value: "always", label: strings.t("previewsAll")},
                        {value: "hovered", label: strings.t("previewsHovered")},
                        {value: "off", label: strings.t("previewsStills")}
                    ]
                    value: root.livePreviews
                    onPicked: value => preferences.livePreviews = value
                    onFocused: form.controlFocused(previewRow.picker)
                }
            }
        }
        Column {
            width: form.sectionWidth
            spacing: Style.space(8)
            GroupLabel {
                width: parent.width
                text: "Omarchy"
            }
            SettingsCard {
                height: viewRow.height
                PickerRow {
                    id: viewRow
                    width: parent.width
                    title: strings.t("omarchyLayout")
                    help: strings.t("omarchyLayoutHelp")
                    options: [
                        {value: "list", label: strings.t("listView")},
                        {value: "grid", label: strings.t("gridView")}
                    ]
                    value: preferences.omarchyView === "grid" ? "grid" : "list"
                    onPicked: value => preferences.omarchyView = value
                    onFocused: form.controlFocused(viewRow.picker)
                }
            }
        }
        Column {
            width: form.sectionWidth
            spacing: Style.space(8)
            visible: form.showBackground
            GroupLabel {
                width: parent.width
                text: strings.t("background")
            }
            SettingsCard {
                height: backgroundRows.height + Style.space(20)
                Column {
                    id: backgroundRows
                    y: Style.space(14)
                    width: parent.width
                    SettingHelp {
                        x: Style.space(16)
                        width: parent.width - 2 * x
                        bottomPadding: Style.space(6)
                        text: strings.t("backgroundHelp")
                    }
                    SliderRow {
                        id: opaqueRow
                        title: strings.t("opaqueBackground")
                        inUse: root.barBackground === "opaque"
                        value: preferences.opaqueTransparency
                        onPicked: value => preferences.opaqueTransparency = value
                        onActiveFocusChanged: if (activeFocus) form.controlFocused(opaqueRow)
                    }
                    SliderRow {
                        id: glassyRow
                        title: strings.t("glassyBackground")
                        inUse: root.barBackground === "glassy"
                        value: preferences.glassyTransparency
                        limit: root.glassyLimit
                        onPicked: value => preferences.glassyTransparency = value
                        onActiveFocusChanged: if (activeFocus) form.controlFocused(glassyRow)
                    }
                    SliderRow {
                        id: clearRow
                        title: strings.t("clearBackground")
                        inUse: root.barBackground === "none"
                        value: preferences.clearTransparency
                        onPicked: value => preferences.clearTransparency = value
                        onActiveFocusChanged: if (activeFocus) form.controlFocused(clearRow)
                    }
                }
            }
        }
    }

    // Shared pointer behavior for grid tiles and search rows.
    component ResultTarget: Item {
        id: resultTarget
        required property var row
        readonly property alias hovered: targetHover.hovered
        HoverHandler {
            id: targetHover
            cursorShape: Qt.PointingHandCursor
        }
        TapHandler {
            onTapped: root.choose(resultTarget.row)
        }
        DragHandler {
            target: null
            enabled: !!resultTarget.row.desktopId || !!resultTarget.row.address
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            grabPermissions: PointerHandler.CanTakeOverFromItems
            cursorShape: Qt.ClosedHandCursor
            onCentroidChanged: if (active && root.dragApp)
                root.dragTo(resultTarget.row, centroid.scenePosition)
            onGrabChanged: function(transition, point) {
                if (transition === PointerDevice.GrabExclusive)
                    root.dragTo(resultTarget.row, point.scenePosition)
                else if (transition === PointerDevice.UngrabExclusive && root.dragApp) {
                    root.dragTo(resultTarget.row, point.scenePosition)
                    root.dropApp()
                } else if (transition === PointerDevice.CancelGrabExclusive)
                    root.cancelDrag()
            }
        }
    }
    // Keep mouse wheels native and apply extra gain only to touchpad pixels.
    component TouchpadScroll: WheelHandler {
        required property Flickable view
        acceptedDevices: PointerDevice.TouchPad
        target: null
        onWheel: function(event) {
            if (!event.pixelDelta.y) {
                event.accepted = false
                return
            }
            const delta = event.pixelDelta.y * Style.touchpadScrollFactor * 2.5
            const bottom = view.originY + Math.max(0, view.contentHeight - view.height)
            view.contentY = Math.max(view.originY, Math.min(bottom, view.contentY - delta))
            event.accepted = true
        }
    }

    component CommandRowContent: Item {
        required property var row
        LabelText {
            id: rowGlyph
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(25)
            height: width
            verticalAlignment: Text.AlignVCenter
            visible: !!row.route
            font.pixelSize: Style.space(20)
            color: root.accent
            font.family: row.glyphFont || Style.font.family
            text: row.glyph || ""
        }
        AppIcon {
            visible: !row.route
            anchors.fill: rowGlyph
            iconName: row.icon || ""
            label: row.name
        }
        LabelText {
            id: rowDetail
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width * 0.4)
            color: root.accent
            text: {
                const detail = row.win
                    ? strings.t("workspace").arg(Commons.I18n.formatNumber(row.ws))
                    : row.path || ""
                const arrow = Commons.I18n.rightToLeft ? "‹" : "›"
                return row.folder ? (detail ? detail + "   " : "") + arrow : detail
            }
        }
        LabelText {
            anchors.left: rowGlyph.right
            anchors.leftMargin: Style.space(12)
            anchors.right: rowDetail.left
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            text: row.name
        }
    }

    // Keep acquired stills attached to their windows when cards scroll or
    // windows move. Start captures with the active and visible workspaces.
    property var stills: ({})
    readonly property var visibleWorkspaces: {
        if (!mounted) return []
        const step = vertical ? strip.tileHeight : strip.tileWidth
        if (step <= 0) return []
        const offset = vertical ? strip.contentY - strip.originY : strip.contentX - strip.originX
        const extent = vertical ? strip.height : strip.width
        const first = Math.max(0, Math.floor(offset / step))
        const end = Math.min(spaces.length, Math.ceil((offset + extent) / step))
        return spaces.slice(first, end)
    }
    readonly property var captureWorkspaces: mounted
        ? [activeId].concat(visibleWorkspaces.filter(id => id !== activeId)) : []

    // Recapture stills on a clock. A live ScreencopyView would redraw the
    // whole overview at the monitor's refresh rate.
    readonly property string livePreviews: ["always", "hovered", "off"].includes(preferences.livePreviews)
        ? preferences.livePreviews : "auto"
    readonly property string previewRefresh: refreshFor(livePreviews, UPower.onBattery,
        PowerProfiles.profile === PowerProfile.PowerSaver)
    // Address of the window under the pointer.
    property string hoveredPreview: ""
    // "all" refreshes every visible window, "hovered" the one under the pointer.
    function refreshFor(choice, onBattery, powerSaver) {
        if (choice === "always") return "all"
        if (choice === "hovered") return "hovered"
        if (choice === "off" || powerSaver) return "none"
        return onBattery ? "hovered" : "all"
    }
    // Clients to show for these workspaces, plus the rest in Preview.
    function clientsToShow(ids) {
        const shown = []
        for (const id of ids) shown.push(...(clientsByWorkspace[id] || []))
        if (previewShown) shown.push(...Hyprland.toplevels.values.filter(client =>
            client.wayland && client.workspace && !shown.includes(client)))
        return shown
    }
    function refreshStills() {
        for (const client of clientsToShow(visibleWorkspaces)) {
            if (previewRefresh === "hovered" && client.address !== hoveredPreview) continue
            const still = stills[client.address]
            // A still without content is on its own first-frame retry timer.
            if (still && still.hasContent) still.captureFrame()
        }
    }
    Timer {
        interval: root.previewRefresh === "all" ? 100 : 200
        repeat: true
        // Leave the zoom animation alone and stop as soon as the overview closes.
        running: root.opened && root.reveal === 1 && (root.previewRefresh === "all" ||
            (root.previewRefresh === "hovered" && !!root.hoveredPreview))
        onTriggered: root.refreshStills()
    }
    onEntranceStartedChanged: if (entranceStarted) Qt.callLater(syncStills)
    onCaptureWorkspacesChanged: Qt.callLater(syncStills)
    onClientsByWorkspaceChanged: Qt.callLater(syncStills)
    onAllWindowsChanged: if (previewShown) Qt.callLater(syncStills)
    onPreviewShownChanged: if (previewShown) Qt.callLater(syncStills)
    function syncStills() {
        const previous = stills
        const next = {}
        if (mounted) {
            for (const client of Hyprland.toplevels.values) {
                const old = previous[client.address]
                if (client.wayland && old && old.client === client.wayland) next[client.address] = old
            }
            for (const client of entranceStarted ? clientsToShow(captureWorkspaces) : []) {
                if (!next[client.address])
                    next[client.address] = stillComponent.createObject(capturePool, {
                        client: client.wayland,
                        // Windows already there on opening are painted.
                        settling: reveal === 1 && Date.now() - entranceTime > 400
                    })
            }
        }
        const keys = Object.keys(previous)
        if (keys.length === Object.keys(next).length && keys.every(key => previous[key] === next[key])) return
        stills = next
        for (const key of keys) {
            if (previous[key] && previous[key] !== next[key]) previous[key].destroy()
        }
    }
    Component {
        id: stillComponent
        ScreencopyView {
            id: still
            required property var client
            property int retries: 0
            property bool paused: false
            property bool settling: false
            // New windows need a chance to paint before taking their one shot.
            Timer {
                interval: 250
                running: still.settling
                onTriggered: still.settling = false
            }
            width: sourceSize.width || 320
            height: sourceSize.height || 200
            captureSource: root.mounted && !settling && !paused && (root.reveal > 0 || !root.captureScreen) ? client : null
            live: false
            paintCursor: false
            // A freshly mapped surface may not have a buffer yet.
            Timer {
                interval: 180 + still.retries * 120
                running: !!still.captureSource && !still.hasContent && still.retries < 3
                onTriggered: {
                    still.retries++
                    still.paused = true
                    Qt.callLater(function() { still.paused = false })
                }
            }
        }
    }

    OverlayWindow {
        id: panel
        shown: root.mounted
        shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        WlrLayershell.namespace: "omarchy-central-hub"
        // Keep the actual bar visible and pass pointer events through to it.
        readonly property real topInset: {
            const bar = root.shell && root.shell.bar
            if (!bar || bar.barHidden || bar.position !== "top") return 0
            const output = root.layoutScreen
            return bar.barSizeFor(output ? output.name : "")
        }
        mask: Region { item: backgroundArea }
        // Hyprland blurs what is behind this region. Wait until the background is
        // half drawn, or sharp windows would turn blurry before it shows.
        BackgroundEffect.blurRegion: root.barBackground === "glassy" && (zoom.visible || root.reveal >= 0.5)
            ? blurredArea : null
        Region { id: blurredArea; item: backgroundArea }
        Item { id: capturePool; visible: false }
        Rectangle {
            id: backgroundArea
            anchors.fill: parent
            anchors.topMargin: panel.topInset
            // Cover the underlying desktop as soon as its still starts moving.
            opacity: zoom.visible ? 1 : root.reveal
            color: root.backdrop
            // Under a glassy bar, start at its opacity so the two join without
            // an edge, and reach the chosen opacity by the end of the search field.
            readonly property real fadeEnd: Math.max(0, Math.min(1,
                (body.y - y + field.y + field.height) / Math.max(1, height)))
            gradient: root.barBackground === "glassy" && panel.topInset > 0 ? barFade : null
            Gradient {
                id: barFade
                GradientStop { position: 0; color: root.fadedBackdrop(0) }
                GradientStop { position: backgroundArea.fadeEnd * 0.2; color: root.fadedBackdrop(0.2) }
                GradientStop { position: backgroundArea.fadeEnd * 0.4; color: root.fadedBackdrop(0.4) }
                GradientStop { position: backgroundArea.fadeEnd * 0.6; color: root.fadedBackdrop(0.6) }
                GradientStop { position: backgroundArea.fadeEnd * 0.8; color: root.fadedBackdrop(0.8) }
                GradientStop { position: backgroundArea.fadeEnd; color: root.fadedBackdrop(1) }
            }
        }
        Item {
            id: body
            enabled: root.opened && !root.setupOpen
            opacity: root.reveal * root.pageShown
            transform: Translate { y: (1 - root.pageShown) * Style.space(10) }
            anchors.centerIn: backgroundArea
            readonly property real screenWidth: root.layoutScreen ? root.layoutScreen.width : parent.width
            readonly property real screenHeight: root.layoutScreen ? root.layoutScreen.height : parent.height
            readonly property real usableHeight: Math.max(0, screenHeight - panel.topInset)
            readonly property real aspect: screenWidth / Math.max(1, screenHeight)
            // The rail and grid share the same outside margin and inter-column gap.
            readonly property int inset: Math.round(Math.min(screenWidth, screenHeight) * 0.03)
            // Both layouts use the vertical layout's grid dimensions. Moving
            // the rail above the apps costs one row, without resizing tiles.
            readonly property real fullWidth: screenWidth - 2 * inset
            readonly property real fullHeight: Math.max(0, usableHeight - 2 * inset)
            readonly property real railWidth: Math.round(Math.min(fullWidth * 0.29,
                Math.max(1, fullHeight / Math.max(1, root.spaces.length) - 24) * aspect + 24))
            readonly property real mainWidth: fullWidth - railWidth - inset + 5
            readonly property real mainX: root.workspacePosition === "left" ? fullWidth - mainWidth : 0
            // Horizontal layouts center a taller body. Compensate for its
            // higher origin so Top uses the same screen y as the side layouts.
            readonly property real searchTop: workspaceCardInset + (height - fullHeight) / 2
            readonly property real baseTopStripY: field.height + Style.space(24)
            readonly property real topStripY: Math.max(baseTopStripY, searchTop + field.height + gridTopGap)
            readonly property real baseTopLayoutTitleY: field.height + Style.space(38) +
                height - fullHeight + Math.min(rowHeight, gridHeight * 0.65)
            readonly property real topLayoutTitleY: baseTopLayoutTitleY + topStripY - baseTopStripY
            readonly property real horizontalStripHeight: Math.max(1,
                baseTopLayoutTitleY - baseTopStripY - Style.space(16))
            readonly property real bottomStripGap: Style.space(12)
            readonly property int workspaceCardInset: 5
            readonly property int appTileInset: 4
            readonly property int gridTopGap: Style.space(14)
            readonly property real verticalTitleY: workspaceCardInset + field.height + gridTopGap + appTileInset
            readonly property real gridHeight: Math.max(1, fullHeight - verticalTitleY -
                title.height - Style.space(14) - hint.height - 18)
            readonly property int rows: Math.max(1, Math.floor(gridHeight / Style.space(120)))
            readonly property real rowHeight: gridHeight / rows
            width: root.vertical ? fullWidth : mainWidth
            height: fullHeight + (root.vertical ? 0 : 2 * Math.max(0, inset - 10))
            LayoutMirroring.enabled: Commons.I18n.rightToLeft
            LayoutMirroring.childrenInherit: true

            Rectangle {
                id: field
                visible: !root.settingsOpen
                x: root.vertical ? title.x : Math.round((body.width - width) / 2)
                y: root.workspacePosition === "bottom" ? 0 : body.searchTop
                width: Math.min(Math.max(0, body.mainWidth - (root.vertical ? 12 : 0)), Style.space(500))
                height: Style.space(50)
                radius: root.corner(height / 2)
                color: Util.alpha(root.ink, 0.08)
                border.color: Util.alpha(root.ink, 0.18)
                LabelText {
                    id: lens
                    x: Style.space(20)
                    anchors.verticalCenter: parent.verticalCenter
                    text: ""
                    color: root.accent
                    font.pixelSize: Style.space(18)
                }
                TextInput {
                    id: search
                    anchors.verticalCenter: parent.verticalCenter
                    x: lens.x + lens.width + Style.space(14)
                    width: parent.width - x - Style.space(20)
                    clip: true
                    focus: true
                    color: root.ink
                    selectionColor: root.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.subtitle
                    Keys.onPressed: event => root.key(event)
                    onTextChanged: {
                        root.refreshMenuGuards()
                        root.inStrip = false
                        // Clears the list until the new rows are ready.
                        root.selectPending = true
                        Qt.callLater(root.selectFirst)
                    }
                    LabelText {
                        visible: !search.text && !search.preeditText
                        text: strings.t("search")
                        opacity: 0.6
                        font.pixelSize: search.font.pixelSize
                    }
                }
            }

            LabelText {
                id: settingsTitle
                visible: root.settingsOpen
                x: settingsPanel.x
                y: Math.max(0, (body.height - body.fullHeight) / 2)
                height: Style.space(35)
                verticalAlignment: Text.AlignVCenter
                font.pixelSize: Style.font.subtitle
                font.bold: true
                text: strings.t("settings")
            }

            ListView {
                id: strip
                visible: !root.settingsOpen
                readonly property real tileHeight: height / Math.max(1, count)
                readonly property int tileWidth: root.vertical
                    ? body.railWidth
                    : Math.floor(body.width / Math.min(5, count || 1))
                x: root.workspacePosition === "right" ? body.width - width
                   : root.vertical ? 0 : Math.round((body.width - width) / 2)
                y: root.vertical ? 0 : root.workspacePosition === "bottom"
                   ? hint.y - height - body.bottomStripGap : body.topStripY
                width: root.vertical ? tileWidth : Math.min(body.width, count * tileWidth)
                height: root.vertical ? body.height : body.horizontalStripHeight
                orientation: root.vertical ? ListView.Vertical : ListView.Horizontal
                clip: true
                // -1 keeps the list's own speed.
                highlightMoveDuration: root.duration(1) ? -1 : 0
                model: root.spaces
                delegate: Item {
                    id: space
                    readonly property alias preview: mini
                    required property int modelData
                    required property int index
                    // Keep delegates stable when a window title or geometry changes.
                    readonly property var clients: root.clientsByWorkspace[modelData] || []
                    readonly property bool current: modelData === root.activeId
                    readonly property bool targeted: modelData === root.dropWorkspace
                    width: strip.tileWidth
                    height: root.vertical ? strip.tileHeight : strip.height
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: body.workspaceCardInset
                        radius: root.corner(Math.min(14, height / 5))
                        color: space.targeted ? Util.alpha(root.accent, 0.36) :
                               Util.alpha(space.current ? root.accent : root.ink, hover.containsMouse || space.current ? 0.15 : 0.06)
                        border.width: space.targeted || root.inStrip && space.ListView.isCurrentItem ? 3 : 2
                        border.color: space.targeted ? root.accent : root.inStrip && space.ListView.isCurrentItem ? root.ink :
                                      space.current ? root.accent :
                                      Util.alpha(root.ink, space.clients.length ? 0.70 : 0.18)
                        MouseArea {
                            id: hover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.chooseSpace(space.modelData)
                        }
                        Item {
                            id: mini
                            anchors.centerIn: parent
                            clip: true
                            // Use logical screen dimensions even during the first frame of the zoom.
                            readonly property real ratio: Math.max(0, Math.min(
                                (parent.width - 14) / Math.max(1, body.screenWidth),
                                (parent.height - 14) / Math.max(1, body.screenHeight)))
                            width: body.screenWidth * ratio
                            height: body.screenHeight * ratio
                            Repeater {
                                model: space.clients
                                Rectangle {
                                    id: pane
                                    required property var modelData
                                    required property int index
                                    readonly property var info: modelData.lastIpcObject || {}
                                    readonly property var win: modelData.wayland
                                    opacity: root.dragApp && root.dragApp.win === win ? 0.4 : 1
                                    readonly property var entry: root.appByClient[modelData.address] || null
                                    readonly property bool placed: !!(info.at && info.size && root.monitor)
                                    readonly property real slotWidth: mini.width / Math.max(1, space.clients.length)
                                    x: placed ? (info.at[0] - root.monitor.x) * mini.ratio : index * slotWidth
                                    y: placed ? (info.at[1] - root.monitor.y) * mini.ratio : 0
                                    width: placed ? info.size[0] * mini.ratio : slotWidth
                                    height: placed ? info.size[1] * mini.ratio : mini.height
                                    z: info.fullscreen ? 2 : info.floating ? 1 : 0
                                    color: Util.alpha(root.ink, 0.09)

                                    readonly property var still: root.stills[modelData.address] || null
                                    readonly property bool ready: !!still && still.hasContent
                                    ShaderEffectSource {
                                        anchors.fill: parent
                                        sourceItem: pane.ready ? pane.still : null
                                        textureSize: Qt.size(Math.max(1, Math.round(width * 2)), Math.max(1, Math.round(height * 2)))
                                        smooth: true
                                    }
                                    Rectangle {
                                        anchors.fill: parent
                                        color: "transparent"
                                        // Keep the hover outline out of the texture scaled by the zoom.
                                        visible: root.opened && !motion.running && paneMouse.containsMouse
                                        border.width: 2
                                        border.color: root.accent
                                    }
                                    Rectangle {
                                        opacity: space.modelData === root.zoomId && pane.ready
                                                 ? Math.max(0, (root.reveal - 0.92) / 0.08) : 1
                                        width: Math.min(pane.ready ? 20 : 32, pane.width * 0.7, pane.height * 0.7)
                                        height: width
                                        x: pane.ready ? parent.width - width - 2 : (parent.width - width) / 2
                                        y: pane.ready ? parent.height - height - 2 : (parent.height - height) / 2
                                        radius: root.corner(width / 4)
                                        color: Util.alpha(Commons.Color.background, 0.88)
                                        AppIcon {
                                            anchors.centerIn: parent
                                            width: parent.width * 0.8
                                            height: width
                                            iconName: pane.entry ? pane.entry.icon : (pane.win ? pane.win.appId : "")
                                            label: pane.win ? pane.win.appId : ""
                                        }
                                    }
                                    MouseArea {
                                        id: paneMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        readonly property string address: pane.modelData.address
                                        onContainsMouseChanged: {
                                            if (containsMouse) root.hoveredPreview = address
                                            else if (root.hoveredPreview === address) root.hoveredPreview = ""
                                        }
                                        // Keep window drags from scrolling the strip.
                                        preventStealing: true
                                        property point origin
                                        property bool moved: false
                                        cursorShape: moved && pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                                        onPressed: mouse => {
                                            origin = Qt.point(mouse.x, mouse.y)
                                            moved = false
                                        }
                                        onPositionChanged: mouse => {
                                            if (!pressed) return
                                            if (!moved) {
                                                if (Math.hypot(mouse.x - origin.x, mouse.y - origin.y) < Qt.styleHints.startDragDistance) return
                                                moved = true
                                                const row = root.windows.find(w => w.win === pane.win)
                                                if (row) root.dragTo(row, mapToItem(null, mouse.x, mouse.y))
                                            } else if (root.dragApp) {
                                                root.dragTo(root.dragApp, mapToItem(null, mouse.x, mouse.y))
                                            }
                                        }
                                        onReleased: mouse => {
                                            if (!moved || !root.dragApp) return
                                            root.dragTo(root.dragApp, mapToItem(null, mouse.x, mouse.y))
                                            root.dropApp()
                                        }
                                        onCanceled: root.cancelDrag()
                                        onClicked: if (!moved) root.choose(root.windows.find(w => w.win === pane.win))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Row {
                id: title
                visible: !root.settingsOpen
                x: body.mainX + 6
                y: root.vertical ? body.verticalTitleY : root.workspacePosition === "bottom"
                    ? field.height + body.gridTopGap + body.appTileInset
                    : body.topLayoutTitleY
                spacing: Style.space(8)
                Repeater {
                    model: [strings.t("preview"), strings.t("apps"), "Omarchy"]
                    Rectangle {
                        required property string modelData
                        required property int index
                        readonly property bool selected: !root.searching &&
                            index === (root.section ? 2 : root.previewOpen ? 0 : 1)
                        width: tabText.implicitWidth + Style.space(30)
                        height: Style.space(35)
                        radius: root.corner(height / 2)
                        color: selected ? Util.alpha(root.accent, 0.18) :
                               tabMouse.containsMouse ? Util.alpha(root.ink, 0.13) : Util.alpha(root.ink, 0.05)
                        LabelText {
                            id: tabText
                            anchors.centerIn: parent
                            text: parent.modelData
                            color: parent.selected ? root.accent : root.ink
                            font.bold: true
                        }
                        MouseArea {
                            id: tabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openTab(parent.index)
                        }
                    }
                }
                Flickable {
                    id: breadcrumb
                    readonly property string path: menu.item ? menu.item.pathFor(root.section) : ""
                    height: Style.space(35)
                    visible: root.searching || !!path
                    width: Math.min(contentWidth, Math.max(0,
                        body.mainWidth - x - 24))
                    clip: true

                    contentWidth: crumbs.implicitWidth
                    contentHeight: height
                    flickableDirection: Flickable.HorizontalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    function revealCurrentCrumb() {
                        contentX = Commons.I18n.rightToLeft ? 0 : Math.max(0, contentWidth - width)
                    }
                    onPathChanged: revealCurrentCrumb()
                    onContentWidthChanged: revealCurrentCrumb()
                    onWidthChanged: revealCurrentCrumb()

                    Row {
                        id: crumbs
                        height: breadcrumb.height
                        spacing: title.spacing
                        Repeater {
                            model: {
                                if (root.searching) return [strings.t("results")]
                                if (!breadcrumb.path) return []
                                const parts = []
                                for (const label of breadcrumb.path.split(" › ")) parts.push("", label)
                                return parts
                            }
                            LabelText {
                                required property string modelData
                                readonly property bool separator: modelData === ""
                                width: Math.ceil(implicitWidth)
                                height: crumbs.height
                                verticalAlignment: Text.AlignVCenter
                                elide: Text.ElideNone
                                text: separator ? (Commons.I18n.rightToLeft ? "‹" : "›") : modelData
                                opacity: separator ? 0.55 : 1
                                color: backMouse.containsMouse ? root.accent : root.ink
                            }
                        }
                    }
                    MouseArea {
                        id: backMouse
                        anchors.fill: crumbs
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.searching ? search.clear() : root.goBack()
                    }
                }
            }
            Flickable {
                id: settingsPanel
                readonly property var controls: settingsForm.controls
                function revealControl(control) {
                    const top = control.mapToItem(contentItem, 0, 0).y - Style.space(40)
                    const bottom = top + control.height + Style.space(56)
                    if (top < contentY) contentY = Math.max(0, top)
                    else if (bottom > contentY + height)
                        contentY = Math.max(0, Math.min(contentHeight - height, bottom - height))
                }
                function key(event) {
                    if (event.key === Qt.Key_Escape ||
                        ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Comma)) {
                        root.showSettings(false)
                    } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
                        root.stepFocus(controls, event.key === Qt.Key_Up ? -1 : 1)
                    } else return
                    event.accepted = true
                }
                visible: root.settingsOpen
                anchors.top: settingsTitle.bottom
                anchors.topMargin: body.gridTopGap
                anchors.bottom: hint.top
                anchors.bottomMargin: body.gridTopGap
                x: Math.round((body.width - width) / 2)
                width: Math.max(0, Math.min(body.fullWidth - Style.space(16), Style.space(1120)))
                contentWidth: width
                contentHeight: settingsForm.height
                interactive: contentHeight > height
                flickableDirection: Flickable.VerticalFlick
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Keys.onPressed: event => key(event)

                SettingsForm {
                    id: settingsForm
                    width: settingsPanel.width
                    onControlFocused: control => settingsPanel.revealControl(control)
                }
            }
            ListView {
                id: parentMenu
                readonly property real nativeMenuWidth: Style.space(300)
                readonly property real gap: Style.space(12)
                readonly property bool sideBySide: !root.settingsOpen && root.commandList && !root.searching &&
                    root.history.length > 0 && body.mainWidth >= Style.space(480)
                visible: sideBySide
                anchors.top: grid.top
                anchors.bottom: grid.bottom
                x: body.mainX + (Commons.I18n.rightToLeft && sideBySide ? width + gap : 0)
                width: sideBySide ? Math.min(nativeMenuWidth, Math.floor((body.mainWidth - gap) / 2)) : 0
                clip: true
                model: visible ? root.commands("", root.history[root.history.length - 1]) : []
                currentIndex: visible ? model.findIndex(row => row.route === root.section) : -1
                highlightMoveDuration: root.duration(1) ? -1 : 0
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: 0
                preferredHighlightEnd: height
                delegate: Item {
                    id: parentRow
                    required property var modelData
                    width: parentMenu.width
                    height: grid.cellHeight
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 4
                        radius: root.corner(Style.space(9))
                        color: parentRow.ListView.isCurrentItem ? Util.alpha(root.ink, 0.08) :
                               parentHover.hovered ? Util.alpha(root.ink, 0.05) : "transparent"
                        border.color: parentRow.ListView.isCurrentItem ? Util.alpha(root.ink, 0.18) : "transparent"
                    }
                    CommandRowContent {
                        anchors.fill: parent
                        anchors.leftMargin: Style.space(16)
                        anchors.rightMargin: Style.space(16)
                        opacity: parentRow.ListView.isCurrentItem ? 0.68 : 0.48
                        row: parentRow.modelData
                    }
                    HoverHandler {
                        id: parentHover
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler { onTapped: root.choose(parentRow.modelData, true) }
                }
            }
            GridView {
                id: grid
                visible: !root.settingsOpen && !root.searching && !root.previewOpen
                anchors.top: title.bottom
                anchors.topMargin: body.gridTopGap
                anchors.bottom: hint.top
                anchors.bottomMargin: root.workspacePosition === "bottom"
                    ? strip.height + 2 * body.bottomStripGap : 10
                x: body.mainX + (parentMenu.sideBySide && !Commons.I18n.rightToLeft
                    ? parentMenu.width + parentMenu.gap : 0)
                width: !root.commandList ? body.mainWidth
                       : parentMenu.sideBySide ? parentMenu.width
                       : Math.min(body.mainWidth, parentMenu.nativeMenuWidth)
                clip: true
                readonly property int columns: root.commandList ? 1 : Math.max(1,
                    Math.floor(width / Style.space(root.section ? 245 : 134)))
                cellWidth: width / columns
                cellHeight: root.commandList ? Style.space(47) : body.rowHeight
                highlightMoveDuration: root.duration(150)
                TouchpadScroll { view: grid }
                model: root.searching ? null : resultModel
                onCountChanged: if (count && currentIndex < 0) currentIndex = 0
                delegate: ResultTarget {
                    id: tile
                    required property var modelData
                    row: modelData
                    width: grid.cellWidth
                    height: grid.cellHeight
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: body.appTileInset
                        radius: root.corner(root.commandList ? Style.space(9) : 14)
                        color: !root.inStrip && tile.GridView.isCurrentItem ? Util.alpha(root.accent, 0.19) :
                               tile.hovered ? Util.alpha(root.ink, 0.09) : "transparent"
                    }
                    // Build only the layout in use, so each icon loads once.
                    Loader {
                        anchors.fill: parent
                        anchors.leftMargin: Style.space(16)
                        anchors.rightMargin: Style.space(16)
                        active: root.commandList
                        sourceComponent: CommandRowContent {
                            row: tile.modelData
                        }
                    }
                    Loader {
                        anchors.centerIn: parent
                        width: parent.width - 16
                        active: !root.commandList
                        sourceComponent: Column {
                            spacing: Style.space(9)
                            Item {
                                width: parent.width
                                height: Style.space(52)
                                LabelText {
                                    visible: !!tile.modelData.route
                                    anchors.centerIn: parent
                                    font.pixelSize: Style.space(34)
                                    font.family: tile.modelData.glyphFont || Style.font.family
                                    text: tile.modelData.glyph || ""
                                    color: root.accent
                                }
                                AppIcon {
                                    visible: !tile.modelData.route
                                    anchors.centerIn: parent
                                    width: parent.height
                                    height: width
                                    iconName: tile.modelData.icon || ""
                                    label: tile.modelData.name
                                }
                            }
                            Column {
                                width: parent.width
                                spacing: Style.space(2)
                                LabelText {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: tile.modelData.name + (tile.modelData.folder ? "  ›" : "")
                                    maximumLineCount: tile.modelData.win || tile.modelData.path ? 1 : 2
                                    wrapMode: Text.WordWrap
                                }
                                LabelText {
                                    width: parent.width
                                    visible: text.length > 0
                                    horizontalAlignment: Text.AlignHCenter
                                    text: tile.modelData.win ? strings.t("workspace").arg(Commons.I18n.formatNumber(tile.modelData.ws)) : tile.modelData.path || ""
                                    color: root.accent
                                }
                            }
                        }
                    }
                }
                LabelText {
                    anchors.centerIn: parent
                    visible: !root.searching && !grid.count && !root.menuLoading
                    text: strings.t("empty")
                }
            }
            Item {
                id: previewArea
                visible: root.previewShown
                anchors.top: grid.top
                anchors.bottom: grid.bottom
                x: body.mainX + body.appTileInset
                width: Math.max(0, body.mainWidth - 2 * body.appTileInset)
                // Room for the selection background around each window.
                readonly property int pad: Style.space(8)
                readonly property int captionHeight: Style.space(46)
                readonly property var spots: root.previewShown
                    ? (root.fixedSizes ? root.layoutSlots : root.spreadWindows)(root.previewWindows, width - 2 * pad, height - 2 * pad,
                                         2 * pad + Style.space(8), captionHeight) : ({})
                // Follow the window, not its position, as others open and close.
                property string selected: ""
                readonly property int count: root.previewWindows.length
                readonly property int currentIndex: root.previewWindows.findIndex(w => w.address === selected)
                onCurrentIndexChanged: if (currentIndex < 0 && count && root.previewShown) Qt.callLater(selectRecent)

                function select(index) {
                    if (index >= 0 && index < count) selected = root.previewWindows[index].address
                }
                function selectRecent() {
                    const active = root.previewWindows.findIndex(w => w.address === root.openedFrom)
                    if (active >= 0) {
                        select(active)
                        return
                    }
                    const recency = row => {
                        const known = root.geometry[row.address]
                        return known && known.recency >= 0 ? known.recency : Number.MAX_SAFE_INTEGER
                    }
                    let best = 0
                    root.previewWindows.forEach((row, index) => {
                        if (recency(row) < recency(root.previewWindows[best])) best = index
                    })
                    select(best)
                }
                // Index of the closest window in a direction, or -1 at the edge.
                function neighbor(key) {
                    const from = spots[selected]
                    if (!from) return -1
                    const across = key === Qt.Key_Left || key === Qt.Key_Right
                    const step = key === Qt.Key_Left || key === Qt.Key_Up ? -1 : 1
                    const center = from.x + from.width / 2
                    let best = -1
                    let distance = Infinity
                    root.previewWindows.forEach((row, index) => {
                        const spot = spots[row.address]
                        if (!spot || spot.row !== from.row + (across ? 0 : step)) return
                        const offset = spot.x + spot.width / 2 - center
                        if (across && offset * step <= 0) return
                        if (Math.abs(offset) >= distance) return
                        best = index
                        distance = Math.abs(offset)
                    })
                    return best
                }

                // Closing a window slides the next one under the pointer. Ignore
                // the rest of a double click so that one stays open.
                Timer { id: closeGuard; interval: 400 }
                // The speeds Omarchy's shell uses for leaving and for moving.
                readonly property int leaveTime: root.duration(100)
                readonly property int glideTime: root.duration(120)
                // Last picture of each window asked to close, by address. Its
                // own preview goes away together with the window.
                property var farewells: ({})
                onVisibleChanged: if (!visible) farewells = {}
                function closeWindow(target) {
                    const win = target.row.win
                    if (closeGuard.running || !win) return
                    closeGuard.restart()
                    target.closing = true
                    const address = target.address
                    const pictured = leaveTime > 0 && target.grabToImage(function(result) {
                        previewArea.farewells[address] = result
                        win.close()
                    }, Qt.size(Math.ceil(target.width * 2), Math.ceil(target.height * 2)))
                    if (!pictured) win.close()
                }
                // Play only once the window is really gone. An app that asks
                // about unsaved work keeps its place.
                function leave(address, place) {
                    const picture = farewells[address]
                    if (!picture || !root.previewShown || root.allWindows.some(w => w.address === address)) return
                    delete farewells[address]
                    farewell.createObject(previewArea, {picture: picture, x: place.x, y: place.y,
                                                        width: place.width, height: place.height})
                }
                Component {
                    id: farewell
                    Image {
                        id: leaving
                        required property var picture
                        source: picture.url
                        z: 2
                        ParallelAnimation {
                            running: true
                            NumberAnimation { target: leaving; property: "scale"; to: 0.7; duration: previewArea.leaveTime; easing.type: Easing.OutQuad }
                            NumberAnimation { target: leaving; property: "opacity"; to: 0; duration: previewArea.leaveTime; easing.type: Easing.OutQuad }
                            onFinished: leaving.destroy()
                        }
                    }
                }
                component Glide: NumberAnimation {
                    duration: previewArea.glideTime
                    easing.type: Easing.OutQuad
                }

                Repeater {
                    model: ScriptModel {
                        objectProp: "key"
                        values: root.previewShown ? root.previewWindows : []
                    }
                    ResultTarget {
                        id: card
                        required property var modelData
                        readonly property string address: modelData.address
                        readonly property var spot: previewArea.spots[address] || null
                        readonly property var still: root.stills[address] || null
                        readonly property bool ready: !!still && still.hasContent
                        row: modelData
                        // Keep the last place while the window leaves.
                        property var lastSpot: null
                        onSpotChanged: if (spot) lastSpot = spot
                        readonly property var place: spot || lastSpot
                        property bool closing: false
                        Timer {
                            interval: 1500
                            running: card.closing
                            onTriggered: card.closing = false
                        }
                        property bool settled: false
                        Component.onCompleted: Qt.callLater(() => { if (card) card.settled = true })
                        Component.onDestruction: if (previewArea) previewArea.leave(address, Qt.rect(x, y, width, height))
                        readonly property bool glides: settled && root.reveal === 1
                        Behavior on x { enabled: card.glides; Glide {} }
                        Behavior on y { enabled: card.glides; Glide {} }
                        Behavior on width { enabled: card.glides; Glide {} }
                        Behavior on height { enabled: card.glides; Glide {} }
                        z: closeButton.visible ? 1 : 0
                        visible: !!place
                        x: place ? place.x : 0
                        y: place ? place.y : 0
                        width: place ? place.width + 2 * previewArea.pad : 0
                        height: place ? place.height + previewArea.captionHeight + 2 * previewArea.pad : 0
                        opacity: root.dragApp && root.dragApp.address === address ? 0.4 : 1
                        onHoveredChanged: {
                            if (hovered) root.hoveredPreview = address
                            else if (root.hoveredPreview === address) root.hoveredPreview = ""
                        }
                        Rectangle {
                            anchors.fill: parent
                            radius: root.corner(14)
                            readonly property bool selected: !root.inStrip && previewArea.selected === card.address
                            color: selected ? Util.alpha(root.accent, 0.19) :
                                   card.hovered ? Util.alpha(root.ink, 0.09) : "transparent"
                            // Tells the selection from the hovered window in muted themes.
                            border.width: selected ? 2 : 0
                            border.color: root.accent
                        }
                        Rectangle {
                            id: frame
                            x: previewArea.pad
                            y: previewArea.pad
                            width: Math.max(0, card.width - 2 * previewArea.pad)
                            height: Math.max(0, card.height - previewArea.captionHeight - 2 * previewArea.pad)
                            radius: root.corner(Style.space(6))
                            color: Util.alpha(root.ink, 0.05)
                        }
                        // The window keeps its shape, centered in its slot.
                        Rectangle {
                            id: picture
                            anchors.centerIn: frame
                            readonly property var size: root.geometry[card.address] || {width: body.screenWidth, height: body.screenHeight}
                            readonly property real ratio: Math.min(1, frame.width / size.width, frame.height / size.height)
                            width: Math.round(size.width * ratio)
                            height: Math.round(size.height * ratio)
                            color: Util.alpha(root.ink, 0.09)
                            ShaderEffectSource {
                                anchors.fill: parent
                                sourceItem: card.ready ? card.still : null
                                // Sized for the final place, so gliding there reuses one texture.
                                readonly property real finalRatio: !card.place ? 0 : Math.min(1,
                                    card.place.width / picture.size.width, card.place.height / picture.size.height)
                                textureSize: Qt.size(Math.max(1, Math.round(picture.size.width * finalRatio * 2)),
                                                     Math.max(1, Math.round(picture.size.height * finalRatio * 2)))
                                smooth: true
                            }
                            // Dark windows would otherwise melt into the backdrop.
                            Rectangle {
                                anchors.fill: parent
                                color: "transparent"
                                border.color: Util.alpha(root.ink, 0.18)
                            }
                            AppIcon {
                                visible: !card.ready
                                anchors.centerIn: parent
                                width: Math.min(Style.space(52), parent.width * 0.7, parent.height * 0.7)
                                height: width
                                iconName: card.modelData.icon || ""
                                label: card.modelData.appId || ""
                            }
                        }
                        Rectangle {
                            id: closeButton
                            // It reaches past the card, so its own hover keeps it there too.
                            visible: preferences.closeButtons && (card.hovered || closeHover.hovered) &&
                                     !card.closing && !root.dragApp
                            // Centered close to the window's corner.
                            x: picture.x + picture.width + previewArea.pad - Style.space(9) - width / 2
                            y: picture.y - previewArea.pad + Style.space(9) - height / 2
                            width: Style.space(33)
                            height: width
                            radius: width / 2
                            color: closeHover.hovered ? root.ink : root.accent
                            Accessible.role: Accessible.Button
                            Accessible.name: strings.t("closeWindow").arg(card.modelData.name)
                            Accessible.onPressAction: previewArea.closeWindow(card)
                            Repeater {
                                model: [45, -45]
                                Rectangle {
                                    required property int modelData
                                    anchors.centerIn: parent
                                    width: parent.width * 0.46
                                    height: 2.5
                                    radius: height / 2
                                    antialiasing: true
                                    rotation: modelData
                                    color: Commons.Color.background
                                }
                            }
                            HoverHandler { id: closeHover; cursorShape: Qt.PointingHandCursor }
                            // Takes the press, so the card neither opens nor drags.
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                preventStealing: true
                                onClicked: previewArea.closeWindow(card)
                            }
                        }
                        Item {
                            anchors.top: frame.bottom
                            anchors.topMargin: Style.space(6)
                            x: previewArea.pad
                            width: frame.width
                            height: previewArea.captionHeight - Style.space(6)
                            clip: true
                            AppIcon {
                                id: cardIcon
                                anchors.verticalCenter: parent.verticalCenter
                                width: Style.space(26)
                                height: width
                                iconName: card.modelData.icon || ""
                                label: card.modelData.appId || ""
                            }
                            Column {
                                id: cardText
                                x: cardIcon.width + Style.space(9)
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(0, parent.width - x)
                                LabelText {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    text: card.modelData.name
                                }
                                LabelText {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    text: root.placeOf(card.modelData)
                                    color: root.accent
                                }
                            }
                        }
                    }
                }
                LabelText {
                    anchors.centerIn: parent
                    visible: !previewArea.count
                    text: strings.t("noWindows")
                }
            }
            ListView {
                id: resultList
                visible: !root.settingsOpen && root.searching
                anchors.top: grid.top
                anchors.bottom: grid.bottom
                width: Math.min(body.mainWidth, Style.space(720))
                // Line up with the search field above.
                x: root.vertical ? body.mainX : Math.round((body.width - width) / 2)
                clip: true
                // Start over with fresh rows for each query. Swapping rows in place
                // can leave removed ones on screen, drawn over the new ones.
                model: root.searching && !root.selectPending ? resultModel : null
                onCountChanged: if (count && currentIndex < 0) Qt.callLater(root.selectFirst)
                highlightMoveDuration: 0
                TouchpadScroll { view: resultList }
                delegate: Item {
                    id: entry
                    required property var modelData
                    required property int index
                    readonly property bool startsGroup: {
                        const previous = index > 0 ? root.results[index - 1] : null
                        return !previous || previous.kind !== modelData.kind
                    }
                    width: resultList.width
                    height: resultRow.y + resultRow.height
                    GroupLabel {
                        visible: entry.startsGroup
                        x: Style.space(16)
                        y: entry.index ? Style.space(14) : 0
                        width: parent.width - 2 * x
                        height: Style.space(26)
                        verticalAlignment: Text.AlignVCenter
                        text: strings.t(entry.modelData.kind === "window" ? "windows" :
                                        entry.modelData.kind === "app" ? "apps" : "commands")
                    }
                    ResultTarget {
                        id: resultRow
                        row: entry.modelData
                        y: !entry.startsGroup ? 0 : Style.space(26) + (entry.index ? Style.space(14) : 0)
                        width: parent.width
                        height: Style.space(47)
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: body.appTileInset
                            radius: root.corner(Style.space(9))
                            color: !root.inStrip && entry.ListView.isCurrentItem ? Util.alpha(root.accent, 0.19) :
                                   resultRow.hovered ? Util.alpha(root.ink, 0.09) : "transparent"
                        }
                        CommandRowContent {
                            anchors.fill: parent
                            anchors.leftMargin: Style.space(16)
                            anchors.rightMargin: Style.space(16)
                            row: entry.modelData
                        }
                    }
                }
                LabelText {
                    anchors.centerIn: parent
                    visible: !resultList.count && !root.menuLoading && !root.selectPending
                    text: strings.t("empty")
                }
            }
            Rectangle {
                readonly property Item view: root.settingsOpen ? settingsPanel : root.searching ? resultList : grid
                anchors.left: view.right
                anchors.leftMargin: 6
                width: 4
                radius: root.corner(2)
                visible: view.visible && view.contentHeight > view.height
                color: Util.alpha(root.ink, 0.32)
                height: view.height * view.visibleArea.heightRatio
                y: view.y + view.height * view.visibleArea.yPosition
            }
            AppIcon {
                visible: !!root.dragApp
                x: root.dragPoint.x - width / 2
                y: root.dragPoint.y - height / 2
                width: Style.space(46)
                height: width
                iconName: root.dragApp ? root.dragApp.icon || "" : ""
                label: root.dragApp ? root.dragApp.name : ""
                z: 10
            }
            LabelText {
                id: hint
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 8
                x: root.settingsOpen ? settingsPanel.x : body.mainX
                width: root.settingsOpen ? settingsPanel.width : body.mainWidth
                horizontalAlignment: Text.AlignHCenter
                opacity: 0.6
                text: strings.t(root.dragApp ? (root.dragApp.address ? "move" : "drop")
                              : root.setupOpen ? "setupHint" : root.settingsOpen ? "settingsHint" : root.searching ? "searchHint" : root.previewOpen ? "previewHint" : root.commandList ? "listHint" : root.section ? "gridHint" : "hint")
            }
        }

        Controls.Button {
            id: settingsButton
            visible: root.opened && !root.setupOpen
            anchors.right: backgroundArea.right
            anchors.bottom: backgroundArea.bottom
            anchors.margins: Style.space(20)
            width: Style.space(44)
            height: width
            opacity: root.reveal
            focusPolicy: Qt.NoFocus
            text: strings.t(root.settingsOpen ? "closeSettings" : "settings")
            Accessible.name: text
            Controls.ToolTip.visible: settingsHover.hovered
            Controls.ToolTip.delay: 500
            Controls.ToolTip.text: text
            onClicked: root.showSettings(!root.settingsOpen)
            HoverHandler { id: settingsHover; cursorShape: Qt.PointingHandCursor }
            background: Rectangle {
                radius: root.corner(width / 2)
                // Quiet until pointed at.
                color: Util.alpha(root.ink, settingsHover.hovered ? 0.20 : 0.05)
                border.color: Util.alpha(root.ink, settingsHover.hovered ? 0.18 : 0.09)
                Behavior on color { ColorAnimation { duration: root.duration(120) } }
                Behavior on border.color { ColorAnimation { duration: root.duration(120) } }
            }
            contentItem: Item {
                LabelText {
                    id: settingsGlyph
                    color: Util.alpha(root.ink, settingsHover.hovered ? 1 : 0.4)
                    opacity: root.pageShown
                    Behavior on color { ColorAnimation { duration: root.duration(120) } }
                    // Icon glyphs overflow their cell, so center the visible shape.
                    x: (parent.width - settingsInk.tightBoundingRect.width) / 2 - settingsInk.tightBoundingRect.x
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: Style.space(20)
                    // The gear of Omarchy's Setup menu. The plain "⚙" character
                    // falls back to a color emoji.
                    text: root.settingsOpen ? "\uf00d" : "\ue615"
                }
                TextMetrics {
                    id: settingsInk
                    font: settingsGlyph.font
                    text: settingsGlyph.text
                }
            }
        }

        // First-launch setup. The overview behind it previews each choice.
        Rectangle {
            id: setup
            visible: root.setupOpen
            enabled: root.opened && root.setupOpen
            anchors.fill: backgroundArea
            opacity: root.reveal
            color: Util.alpha(Commons.Color.background, 0.55)
            LayoutMirroring.enabled: Commons.I18n.rightToLeft
            LayoutMirroring.childrenInherit: true
            readonly property int padding: Style.space(24)
            readonly property var controls: setupForm.controls.concat(setupDone)
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Escape) root.close()
                else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
                    root.stepFocus(controls, event.key === Qt.Key_Up ? -1 : 1)
                else return
                event.accepted = true
            }
            // Keep clicks and scrolling away from the overview.
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onWheel: wheel => wheel.accepted = true
            }
            Rectangle {
                id: setupCard
                anchors.centerIn: parent
                width: Math.min(parent.width - 2 * setup.padding, Style.space(560) + 2 * setup.padding)
                height: setupIntro.height + setupScroll.height + setupDone.height + 4 * setup.padding
                radius: root.corner(Style.space(18))
                color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 1)
                border.color: Util.alpha(root.ink, 0.18)
                Column {
                    id: setupIntro
                    x: setup.padding
                    y: setup.padding
                    width: parent.width - 2 * x
                    spacing: Style.space(6)
                    LabelText {
                        width: parent.width
                        font.pixelSize: Style.font.heading
                        font.bold: true
                        text: strings.t("setupTitle")
                    }
                    LabelText {
                        width: parent.width
                        opacity: 0.75
                        elide: Text.ElideNone
                        wrapMode: Text.WordWrap
                        text: strings.t("setupIntro")
                    }
                }
                Flickable {
                    id: setupScroll
                    x: setup.padding
                    anchors.top: setupIntro.bottom
                    anchors.topMargin: setup.padding
                    width: parent.width - 2 * x
                    height: Math.max(0, Math.min(setupForm.height,
                        setup.height - setupIntro.height - setupDone.height - 6 * setup.padding))
                    contentWidth: width
                    contentHeight: setupForm.height
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    SettingsForm {
                        id: setupForm
                        showBackground: false
                        width: setupScroll.width
                        onControlFocused: control => {
                            const top = control.mapToItem(setupForm, 0, 0).y
                            const lowest = Math.max(0, setupScroll.contentHeight - setupScroll.height)
                            setupScroll.contentY = Math.max(0, Math.min(lowest, setupScroll.contentY,
                                top - Style.space(40)))
                            const bottom = top + control.height + Style.space(16)
                            if (bottom > setupScroll.contentY + setupScroll.height)
                                setupScroll.contentY = Math.min(lowest, bottom - setupScroll.height)
                        }
                    }
                }
                SettingHelp {
                    anchors.left: parent.left
                    anchors.leftMargin: setup.padding
                    anchors.right: setupDone.left
                    anchors.rightMargin: Style.space(12)
                    anchors.verticalCenter: setupDone.verticalCenter
                    text: strings.t("setupLater")
                }
                Controls.Button {
                    id: setupDone
                    anchors.right: parent.right
                    anchors.rightMargin: setup.padding
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: setup.padding
                    width: setupDoneLabel.implicitWidth + Style.space(40)
                    height: Style.space(38)
                    text: strings.t("setupDone")
                    activeFocusOnTab: true
                    onClicked: root.finishSetup()
                    Keys.onReturnPressed: clicked()
                    Keys.onEnterPressed: clicked()
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    background: Rectangle {
                        radius: root.corner(height / 2)
                        color: Util.alpha(root.accent, setupDone.hovered ? 0.85 : 1)
                        border.width: setupDone.activeFocus ? 2 : 0
                        border.color: root.ink
                    }
                    contentItem: LabelText {
                        id: setupDoneLabel
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: Commons.Color.background
                        font.bold: true
                        text: setupDone.text
                    }
                }
            }
        }

        // Crop the bar out of the moving still so it stays fixed on screen.
        Item {
            id: zoom
            readonly property real t: root.reveal
            readonly property bool useDesktop: root.zoomId === root.capturedId && desktop.hasContent
            visible: motion.running && !!root.zoomPreview &&
                     (useDesktop || root.zoomId !== root.capturedId || !root.captureScreen)
            opacity: Math.min(1, (1 - t) / 0.045)
            x: root.slotRect.x * t
            readonly property real croppedTop: panel.topInset * width / Math.max(1, panel.width)
            clip: true
            y: root.slotRect.y * t + croppedTop
            width: panel.width + (root.slotRect.width - panel.width) * t
            height: panel.height + (root.slotRect.height - panel.height) * t - croppedTop
            Rectangle {
                anchors.fill: parent
                color: Commons.Color.background
            }
            Image {
                anchors.fill: parent
                anchors.topMargin: -zoom.croppedTop
                visible: !zoom.useDesktop
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(panel.width, panel.height)
                source: root.mounted && root.zoomId !== root.capturedId
                        ? Util.fileUrl((Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/current/background") : ""
            }
            ShaderEffectSource {
                anchors.fill: parent
                anchors.topMargin: -zoom.croppedTop
                sourceItem: zoom.visible && !zoom.useDesktop ? root.zoomPreview : null
                textureSize: Qt.size(panel.width, panel.height)
                smooth: true
            }
            ScreencopyView {
                id: desktop
                anchors.fill: parent
                anchors.topMargin: -zoom.croppedTop
                paintCursor: false
                live: false
                captureSource: root.captureScreen
                visible: zoom.useDesktop
            }
        }
    }
}
