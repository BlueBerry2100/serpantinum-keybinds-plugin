import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as Controls
import Quickshell
import Quickshell.Io
import qs.sdk
import "PluginActions.js" as Actions

Item {
    id: window
    required property var context
    property var managedWindow: null
    signal dismiss()
    readonly property var theme: context.theme
    focus: true

    function s(val) {
        return context.s(val);
    }

    // ---- shell window lifecycle (same contract as the other popups) ----
    property var exitCallback: null

    function startExit(onFinished) {
        introAnim.stop();
        exitCallback = onFinished;
        exitAnim.restart();
    }

    function resetAndPlayIntro() {
        exitAnim.stop();
        introMain = 0;
        introContent = 0;
        introAnim.restart();
    }

    property real introMain: 0
    property real introContent: 0

    ParallelAnimation {
        id: introAnim
        running: false
        NumberAnimation {
            target: window
            property: "introMain"
            from: 0
            to: 1.0
            duration: 800
            easing.type: Easing.OutExpo
        }
        SequentialAnimation {
            PauseAnimation {
                duration: 200
            }
            NumberAnimation {
                target: window
                property: "introContent"
                from: 0
                to: 1.0
                duration: 700
                easing.type: Easing.OutExpo
            }
        }
    }

    SequentialAnimation {
        id: exitAnim
        running: false
        ParallelAnimation {
            NumberAnimation {
                target: window
                property: "introContent"
                to: 0.0
                duration: 150
                easing.type: Easing.InCubic
            }
            NumberAnimation {
                target: window
                property: "introMain"
                to: 0.0
                duration: 150
                easing.type: Easing.InQuart
            }
        }
        ScriptAction {
            script: {
                if (window.exitCallback) {
                    let cb = window.exitCallback;
                    window.exitCallback = null;
                    cb();
                }
            }
        }
    }

    Timer {
        id: focusTimer
        interval: 50
        repeat: false
        onTriggered: window.forceActiveFocus()
    }

    Component.onCompleted: {
        focusTimer.restart();
        if (!wm) failure = "permissions";
        else if (nativeFile) nativeRequest(null, "");
        resetAndPlayIntro();
    }

    component KeyButton: PluginButton {
        acceptedButtons: Qt.LeftButton
        horizontalPadding: window.s(12)
        cornerRadius: window.theme.borderRadius
        textFontSize: window.s(12)
        iconFontSize: window.s(15)
    }

    component KeyInput: PluginInput {
        baseColor: window.theme.surface0
        accentColor: window.theme.blue
        borderColor: window.theme.surface1
        cornerRadius: window.theme.borderRadius
        fontPixelSize: window.s(12)
    }

    // ---- data ----
    readonly property string wm: context.compositor ? context.compositor.name : ""
    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    readonly property string bindsPath: configHome + "/hypr/keybinds.json"
    readonly property string toggleCommand: "serpantinum plugin ipc blueberry.keybinds toggleEditor"
    property bool nativeFile: wm !== "hyprland"
    property bool busy: false
    property string failure: "format"
    function tr(key) { return context.t(key); }
    function groupIndex(g) {
        let i = typeof g === "number" ? g : groupNames.indexOf(g);
        return i >= 0 && i < 8 ? i : 7;
    }
    readonly property var labels: groupNames.map((g, i) => tr("g" + i))
    function titleFor(b) {
        if (b.cmd === toggleCommand && (b.name === toggleCommand || b.name === "Комбинации клавиш")) return tr("title");
        if (nativeFile && b.label) return tr(b.label);
        if (nativeFile && typeof b.cmd === "string" && b.name === b.cmd) {
            let cmd = b.cmd;
            let names = {"kitty":"terminal","$terminal":"terminal","serpantinum lock":"lock","serpantinum reload":"restart",
                         "serpantinum msg bar autohide":"autohide","playerctl play-pause":"play","playerctl previous":"previous",
                         "playerctl next":"next","serpantinum volume lower":"quieter","serpantinum volume raise":"louder",
                         "serpantinum brightness lower":"dimmer","serpantinum brightness raise":"brighter"};
            if (cmd.startsWith("serpantinum msg toggle ")) return tr(cmd.split(" ").pop());
            if (Object.prototype.hasOwnProperty.call(names, cmd)) return tr(names[cmd]);
        }
        return b.name;
    }
    readonly property string bindsFolder: nativeFile ? (documentData?.folder || "")
                                                     : bindsPath.slice(0, bindsPath.lastIndexOf("/"))

    function openFolder() {
        if (!context.exec(["xdg-open", bindsFolder], (code) => {
            if (code !== 0) setStatus(tr("openFolderFailed"), true);
        })) setStatus(tr("permissions"), true);
    }

    function nativeRequest(request, message) {
        if (busy) return;
        busy = true;
        let argv = ["python3", "-B", context.path + "/bindings.py", wm, JSON.stringify(request)];
        if (!context.exec(argv, (code, out, err) => {
            busy = false;
            let data;
            try { data = JSON.parse(out); } catch (e) { data = {error:"format"}; }
            if (!Array.isArray(data.binds)) {
                failure = data.error || "format";
                if (failure === "changed") loadFailed = true;
                setStatus(tr(failure), true);
                return;
            }
            cancelEdit();
            documentData = data;
            binds = data.binds;
            loadFailed = false;
            if (data.error) setStatus(tr(data.error), true);
            else if (message) setStatus(message, false);
        })) {
            busy = false;
            failure = "permissions";
            setStatus(tr(failure), true);
        }
    }
    function bindShortcut() {
        let b = {name: nativeFile ? toggleCommand : tr("title"), keys: "SUPER + K", type:"exec", cmd: toggleCommand,
                 group: nativeFile ? 1 : groupNames[1]};
        persist(binds.concat([b]), tr("saved"), -2);
    }

    readonly property var groupNames: ["Запуск программ", "Панели оболочки", "Окна", "Рабочие столы", "Язык и сессия", "Медиа и звук", "Скриншоты", "Другое"]

    property var binds: []
    property string search: ""
    property int editIndex: -1       // index into binds, -2 = new entry
    property var draft: ({})
    property string draftKeys: ""
    property bool capturing: false
    property int captureAttempt: 0
    onCapturingChanged: captureAttempt++
    property bool confirmingDelete: false
    property string statusText: ""
    property bool statusError: false
    property bool loadFailed: true
    property var documentData: null
    property var pending: null
    property string successMessage: ""

    FileView {
        id: bindsFile
        path: window.nativeFile ? "" : window.bindsPath
        printErrors: false
        atomicWrites: true
        blockWrites: false
        watchChanges: true
        onFileChanged: {
            if (!window.pending) reload();
        }
        onSaved: {
            if (!window.pending) return;
            window.binds = window.pending;
            window.pending = null;
            window.busy = false;
            window.cancelEdit();
            let message = window.successMessage;
            if (!window.context.exec(["hyprctl", "reload"], (code, out, err) => {
                window.setStatus(code === 0 ? message : window.tr("reload") + ": " + (err || out), code !== 0);
            })) window.setStatus(window.tr("permissions"), true);
        }
        onSaveFailed: {
            window.pending = null;
            window.busy = false;
            window.setStatus(window.tr("write"), true);
            reload();
        }
        onLoaded: {
            try {
                let data = JSON.parse(bindsFile.text());
                if (!Array.isArray(data.binds)) throw Error("binds");
                if (window.editIndex !== -1 && !window.pending && JSON.stringify(data.binds) !== JSON.stringify(window.binds)) {
                    window.cancelEdit();
                    window.setStatus(window.tr("changed"), true);
                }
                window.documentData = data;
                window.binds = data.binds;
                window.loadFailed = false;
            } catch (e) {
                window.loadFailed = true;
                window.setStatus(window.tr("format") + ": " + e, true);
            }
        }
        onLoadFailed: {
            window.loadFailed = true;
            if (!window.nativeFile && window.wm === "hyprland") {
                window.nativeFile = true;
                window.nativeRequest(null, "");
            }
        }
    }

    function setStatus(text, isError) {
        statusText = text;
        statusError = !!isError;
        statusTimer.restart();
    }

    Timer {
        id: statusTimer
        interval: 4000
        onTriggered: window.statusText = ""
    }

    function persist(list, message, index) {
        if (loadFailed || busy || pending || !documentData) return;
        if (nativeFile) {
            let item = list.length < binds.length ? null : list[index === -2 ? list.length - 1 : index];
            nativeRequest({index: index, version: documentData.version, item: item}, message);
            return;
        }
        if (!context.permissions.has("exec")) {
            setStatus(window.tr("permissions"), true);
            return;
        }
        if (JSON.stringify(list) === JSON.stringify(binds)) {
            cancelEdit();
            return;
        }
        successMessage = message;
        busy = true;
        pending = list;
        bindsFile.setText(JSON.stringify(Object.assign({}, documentData, {binds: list}), null, 2) + "\n");
    }

    // ---- key helpers ----
    readonly property var modOrder: ["SUPER", "CTRL", "ALT", "SHIFT"]

    function normalizeKeys(str) {
        let parts = String(str).split("+").map(p => p.trim().toUpperCase()).filter(p => p !== "");
        let mods = [], keys = [];
        for (let p of parts) {
            let m = p === "WIN" || p === "META" || p === "MOD4" || (!nativeFile && (p === "MOD" || p === "$MOD")) ? "SUPER"
                : p === "CONTROL" ? "CTRL" : p === "MOD1" ? "ALT" : p;
            if (modOrder.indexOf(m) !== -1) {
                if (mods.indexOf(m) === -1)
                    mods.push(m);
            } else
                keys.push(p.replace(/^CODE:/, "code:"));
        }
        mods.sort((a, b) => modOrder.indexOf(a) - modOrder.indexOf(b));
        return mods.concat(keys).join(" + ");
    }

    function conflictFor(keys, ignoreIndex) {
        const aliases = documentData && documentData.modifiers || {};
        const comparable = keys => {
            let parts = keys.split("+").map(part => part.trim());
            for (let i = 0; i < parts.length - 1; i++)
                parts[i] = aliases[parts[i]] || aliases[parts[i].toUpperCase()] || parts[i];
            return normalizeKeys(parts.join("+"));
        };
        let norm = comparable(keys);
        for (let i = 0; i < binds.length; i++) {
            if (i === ignoreIndex)
                continue;
            let b = binds[i];
            if (b.type === "workspace_goto" || b.type === "workspace_move") {
                // occupies modifier + digit; compare against the digit combos
                for (let d = 0; d <= 9; d++)
                    if (comparable(b.keys + " + " + d) === norm)
                        return b;
            } else if (comparable(b.keys) === norm) {
                return b;
            }
        }
        if (nativeFile && documentData && (documentData.reserved || []).some(key => comparable(key) === norm))
            return {name: tr("uneditableShortcut")};
        return null;
    }

    readonly property var keyNames: {
        const names = {};
        names[Qt.Key_Return] = "RETURN";
        names[Qt.Key_Enter] = "KP_Enter";
        names[Qt.Key_Space] = "SPACE";
        names[Qt.Key_Tab] = "TAB";
        names[Qt.Key_Backtab] = "TAB";
        names[Qt.Key_Left] = "Left";
        names[Qt.Key_Right] = "Right";
        names[Qt.Key_Up] = "Up";
        names[Qt.Key_Down] = "Down";
        names[Qt.Key_Backspace] = "BackSpace";
        names[Qt.Key_Delete] = "Delete";
        names[Qt.Key_Home] = "Home";
        names[Qt.Key_End] = "End";
        names[Qt.Key_PageUp] = "Prior";
        names[Qt.Key_PageDown] = "Next";
        names[Qt.Key_Print] = "Print";
        names[Qt.Key_Insert] = "Insert";
        names[Qt.Key_Minus] = "minus";
        names[Qt.Key_Equal] = "equal";
        names[Qt.Key_Comma] = "comma";
        names[Qt.Key_Period] = "period";
        names[Qt.Key_Slash] = "slash";
        names[Qt.Key_Semicolon] = "semicolon";
        names[Qt.Key_Apostrophe] = "apostrophe";
        names[Qt.Key_Backslash] = "backslash";
        names[Qt.Key_BracketLeft] = "bracketleft";
        names[Qt.Key_BracketRight] = "bracketright";
        names[Qt.Key_QuoteLeft] = "grave";
        return names;
    }

    function comboFromEvent(event, deliver) {
        const k = event.key;
        if ([Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_Meta, Qt.Key_Super_L,
             Qt.Key_Super_R, Qt.Key_AltGr].includes(k))
            return;
        if (event.modifiers & Qt.GroupSwitchModifier) {
            deliver(null);
            return;
        }

        let parts = [];
        if (event.modifiers & Qt.MetaModifier) parts.push("SUPER");
        if (event.modifiers & Qt.ControlModifier) parts.push("CTRL");
        if (event.modifiers & Qt.AltModifier) parts.push("ALT");
        if (event.modifiers & Qt.ShiftModifier) parts.push("SHIFT");
        const addKey = name => deliver(name ? parts.concat([name]).join(" + ") : null);
        const scanCode = event.nativeScanCode;
        const physicalKey = !nativeFile && scanCode > 0 ? "code:" + scanCode : "";
        const character = k >= 32 && k < 0x01000000 ? String.fromCodePoint(k) : "";
        const asciiLetter = k >= Qt.Key_A && k <= Qt.Key_Z;
        const asciiDigit = k >= Qt.Key_0 && k <= Qt.Key_9;

        // A shifted symbol can have a different base key on each XKB layout.
        // Look up that base from the compositor's keymap instead of guessing it.
        if (character && scanCode > 0 && (parts.includes("SHIFT") || k > 127)) {
            const argv = ["python3", "-B", context.path + "/keymap.py", String(scanCode), character];
            const fallback = asciiLetter ? character : physicalKey;
            if (!context.exec(argv, (code, out, err) => {
                const name = out.trim();
                addKey(code === 0 && /^[a-zA-Z0-9_]+$/.test(name) ? name : fallback);
            })) addKey(fallback);
        } else if (asciiLetter || asciiDigit) {
            addKey(character);
        } else if (k >= Qt.Key_F1 && k <= Qt.Key_F35) {
            addKey("F" + (k - Qt.Key_F1 + 1));
        } else {
            addKey(keyNames[k] || physicalKey);
        }
    }

    // ---- editing ----
    function startEdit(index) {
        if (editIndex !== -1) return;
        let b = binds[index];
        draft = JSON.parse(JSON.stringify(b));
        draftKeys = draft.keys || "";
        editIndex = index;
        capturing = false;
    }

    function startAdd(action, plugin) {
        let target = action ? 1 : category < 0 ? 7 : category;
        collapsed = [];
        draft = {
            group: nativeFile ? target : groupNames[target],
            name: action ? plugin.id + " · " + action.name : "",
            keys: "",
            type: "exec",
            cmd: action ? action.command : ""
        };
        draftKeys = "";
        editIndex = -2;
        capturing = false;
        if (!action) clearSearch();
    }

    function cancelEdit() {
        editIndex = -1;
        capturing = false;
        confirmingDelete = false;
    }

    function saveEdit() {
        let d = Object.assign({}, draft);
        if (!nativeFile) d.keys = normalizeKeys(d.keys);
        else d.keys = d.keys.trim();
        let isWorkspace = d.type === "workspace_goto" || d.type === "workspace_move";
        if (d.keys === "" && (!isWorkspace || nativeFile)) {
            setStatus(window.tr("needKeys"), true);
            return;
        }
        if (d.type === "exec" && (!d.cmd || d.cmd.trim() === "")) {
            setStatus(window.tr("needCommand"), true);
            return;
        }
        if (!d.name || d.name.trim() === "") {
            setStatus(window.tr("needName"), true);
            return;
        }
        let clash = isWorkspace ? null : conflictFor(d.keys, editIndex);
        if (clash) {
            setStatus(window.tr("conflict") + ": " + titleFor(clash), true);
            return;
        }

        let list = binds.slice();
        if (editIndex === -2)
            list.push(d);
        else
            list[editIndex] = d;
        persist(list, window.tr("saved"), editIndex);
    }

    function removeBind(index) {
        if (!confirmingDelete || index < 0 || index !== editIndex) return;
        confirmingDelete = false;
        let list = binds.slice();
        let removed = list.splice(index, 1)[0];
        persist(list, window.tr("deleted") + ": " + titleFor(removed), index);
    }

    property int category: -1
    property var collapsed: []
    property bool pluginsPage: false
    property bool showHiddenActions: false
    property bool scanningActions: false
    property bool scannedActions: false
    property string actionsError: ""
    property var pluginGroups: []
    property var hiddenActions: []
    readonly property var pluginBindIndex: Actions.buildBindIndex(binds)

    readonly property var visiblePluginGroups: {
        const query = search.trim().toLowerCase();
        return pluginGroups.map(plugin => ({
            id: plugin.id,
            actions: plugin.actions.filter(action => {
                if (hiddenActions.includes(action.key) !== showHiddenActions) return false;
                return !query || action.command.toLowerCase().includes(query);
            })
        })).filter(plugin => plugin.actions.length);
    }

    function refreshActions() {
        if (scanningActions) return;
        scanningActions = true;
        actionsError = "";
        if (!context.exec(["serpantinum", "ipc", "call", "plugins", "list", ""], (code, out, err) => {
            let loaded;
            try { loaded = JSON.parse(out); } catch (e) {}
            if (code !== 0 || !loaded || typeof loaded !== "object" || Array.isArray(loaded)) {
                scanningActions = false;
                actionsError = "actionScanFailed";
                return;
            }
            const args = [Quickshell.env("SERPANTINUM_CORE") || "serpantinum-core", "plugins", "list",
                "--extra-lock", Quickshell.env("SERPANTINUM_PLUGINS_NIX_LOCK") || configHome + "/serpantinum/plugins.nix.json"];
            const dir = Quickshell.env("SERPANTINUM_PLUGINS_DIR");
            const lock = Quickshell.env("SERPANTINUM_PLUGINS_LOCK");
            if (dir) args.push("--plugins-dir", dir);
            if (lock) args.push("--lock", lock);
            const finish = (catalog, error) => {
                pluginGroups = Actions.collect(loaded, catalog);
                actionsError = error;
                scannedActions = true;
                scanningActions = false;
            };
            if (!context.exec(args, (code, out, err) => {
                let catalog;
                try { catalog = JSON.parse(out).plugins; } catch (e) {}
                if (code === 0 && Array.isArray(catalog)) finish(catalog, "");
                else finish([], "pluginSurfaceListFailed");
            })) finish([], "pluginSurfaceListFailed");
        })) {
            scanningActions = false;
            actionsError = "permissions";
        }
    }

    function showPlugins() {
        if (editIndex !== -1) return;
        pluginsPage = true;
        showHiddenActions = false;
        clearSearch();
        const stored = context.setting("hiddenPluginActions", []);
        hiddenActions = Array.isArray(stored) ? stored : [];
        if (!scannedActions) refreshActions();
    }

    function setActionHidden(key, hidden) {
        const next = hidden ? [...new Set(hiddenActions.concat([key]))] : hiddenActions.filter(value => value !== key);
        context.setSetting("hiddenPluginActions", next);
        hiddenActions = next;
    }

    function editPluginAction(action, plugin) {
        if (loadFailed || busy || editIndex !== -1) return;
        const matches = pluginBindIndex.get(action.command);
        if (matches) startEdit(matches[0]);
        else startAdd(action, plugin);
    }
    readonly property var icons: ["󰀻","󰍹","󰖲","󰕰","󰗊","󰎆","󰹑","󰇘"]
    readonly property string compositorLabel: ({hyprland:"Hyprland",niri:"Niri",sway:"Sway",mango:"Mango",umbriel:"Umbriel"})[wm] || wm
    readonly property var groups: {
        let result = groupNames.map(() => []);
        let query = search.trim().toLowerCase();
        let compactQuery = query.replace(/\s/g, "");
        for (let i = 0; i < binds.length; ++i) {
            let b = binds[i], g = groupIndex(b.group);
            if (!query || [titleFor(b), b.keys, b.cmd || "", labels[g]].join(" ").toLowerCase().includes(query)
                || b.keys.toLowerCase().replace(/\s/g,"").includes(compactQuery))
                result[g].push(i);
        }
        return result;
    }
    readonly property int matches: groups.reduce((count, items) => count + items.length, 0)
    function filterText(value) {
        if (editIndex !== -1) return;
        search = value;
        if (pluginsPage) {
            pluginList.contentY = 0;
        } else {
            category = -1;
            collapsed = [];
            list.contentY = 0;
        }
    }
    function clearSearch() {
        searchField.text = "";
        search = "";
    }
    function chooseCategory(g) {
        if (editIndex !== -1) return;
        pluginsPage = false;
        clearSearch();
        category = g;
        collapsed = [];
        list.contentY = 0;
    }
    function reveal(item) {
        if (!item || !item.visible) return;
        let y = item.mapToItem(content, 0, 0).y;
        list.contentY = Math.max(0, Math.min(Math.max(0,list.contentHeight-list.height),
            Math.min(y, Math.max(list.contentY,y + item.height + s(6) - list.height))));
    }
    Shortcut {
        sequence: "Ctrl+F"
        enabled: window.editIndex === -1
        onActivated: searchField.forceInputFocus()
    }
    Shortcut {
        sequence: "Escape"
        onActivated: {
            if (window.pending) return;
            if (window.confirmingDelete) window.confirmingDelete = false;
            else if (window.capturing) window.capturing = false;
            else if (window.editIndex !== -1) window.cancelEdit();
            else if (window.search !== "") window.clearSearch();
            else window.startExit(() => window.dismiss());
        }
    }

    component LabelText: Text {
        color: window.theme.text
        font.family: window.theme.fontFamily
        font.pixelSize: window.s(13)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        verticalAlignment: Text.AlignVCenter
    }
    component Glyph: LabelText {
        font.family: window.theme.iconFont
        font.pixelSize: window.s(18)
        horizontalAlignment: Text.AlignHCenter
    }

    Item {
        anchors.fill: parent
        scale: 0.95 + (0.05 * window.introMain)
        opacity: window.introMain
        transform: Translate { y: window.s(20) * (1 - window.introMain) }

        PluginCard {
            anchors.fill: parent
            baseColor: Qt.alpha(window.theme.base, window.theme.elementOpacity)
            border.width: 1
            border.color: window.theme.surface1
        }
        RowLayout {
            anchors.fill: parent
            anchors.margins: 1
            spacing: 0
            opacity: window.introContent
            Rectangle {
                Layout.preferredWidth: window.s(230)
                Layout.fillHeight: true
                color: Qt.alpha(window.theme.mantle, window.theme.glassActive ? 0.52 : 1)
                topLeftRadius: window.theme.borderRadius
                bottomLeftRadius: window.theme.borderRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: window.s(12)
                    spacing: window.s(4)
                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: window.s(46)
                        LabelText {
                            anchors.fill: parent
                            anchors.leftMargin: window.s(8)
                            text: window.tr("title")
                            font.bold: true
                            font.pixelSize: window.s(15)
                        }
                        HoverHandler { cursorShape: Qt.OpenHandCursor }
                        DragHandler {
                            target: null
                            property real fromX
                            property real fromY
                            onActiveChanged: if (active) {
                                if (window.managedWindow) {
                                    window.managedWindow.startSystemMove();
                                    return;
                                }
                                fromX = window.x;
                                fromY = window.y;
                            }
                            onActiveTranslationChanged: if (active && !window.managedWindow && window.context.main) {
                                window.context.main.panelX = Math.max(0, Math.min(window.parent.width - window.width, fromX + activeTranslation.x));
                                window.context.main.panelY = Math.max(0, Math.min(window.parent.height - window.height, fromY + activeTranslation.y));
                            }
                        }
                    }
                    Repeater {
                        model: window.groupNames.length + 2
                        delegate: Rectangle {
                            id: nav
                            required property int index
                            readonly property int g: index - 1
                            readonly property bool pluginEntry: g === window.groupNames.length
                            readonly property bool chosen: pluginEntry ? window.pluginsPage : !window.pluginsPage && window.category === g
                            readonly property int count: pluginEntry ? 0 : g < 0 ? window.matches : window.groups[g].length
                            Layout.fillWidth: true
                            Layout.preferredHeight: window.s(40)
                            Layout.bottomMargin: index === 0 ? window.s(8) : 0
                            radius: window.theme.borderRadius
                            color: chosen ? Qt.alpha(window.theme.blue,0.14) : navMouse.containsMouse ? window.theme.surface0 : "transparent"
                            Behavior on color { ColorAnimation { duration: 130 } }
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: window.s(10)
                                anchors.rightMargin: window.s(10)
                                spacing: window.s(9)
                                Glyph {
                                    text: nav.pluginEntry ? "󰐱" : nav.g < 0 ? "󰌌" : window.icons[nav.g]
                                    color: nav.chosen ? window.theme.blue : window.theme.subtext0
                                    Layout.preferredWidth: window.s(20)
                                }
                                LabelText {
                                    Layout.fillWidth: true
                                    text: nav.pluginEntry ? window.tr("pluginActions") : nav.g < 0 ? window.tr("all") : window.labels[nav.g]
                                    color: nav.chosen ? window.theme.blue : window.theme.text
                                    font.pixelSize: window.s(12)
                                    font.bold: nav.chosen
                                }
                                LabelText {
                                    visible: !nav.pluginEntry
                                    text: nav.count
                                    font.pixelSize: window.s(11)
                                    color: nav.chosen ? window.theme.blue : window.theme.subtext0
                                }
                            }
                            MouseArea {
                                id: navMouse
                                anchors.fill: parent
                                enabled: window.editIndex === -1
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: nav.pluginEntry ? window.showPlugins() : window.chooseCategory(nav.g)
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                    KeyButton {
                        objectName: "openFolder"
                        Layout.fillWidth: true
                        implicitHeight: window.s(36)
                        buttonIcon: ""
                        buttonText: window.tr("openFolder")
                        accentColor: window.theme.surface1
                        enabled: !window.loadFailed && !window.busy && window.bindsFolder !== ""
                        onClicked: window.openFolder()
                    }
                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: window.theme.surface1 }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.margins: window.s(9)
                        spacing: window.s(9)
                        Glyph { text: "󰍹"; color: window.theme.subtext0; font.pixelSize: window.s(16) }
                        LabelText { text: window.compositorLabel; font.pixelSize: window.s(12); Layout.fillWidth: true }
                        LabelText { text: window.tr("total") + " " + window.binds.length; font.pixelSize: window.s(11); color: window.theme.subtext0 }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: window.s(16)
                spacing: window.s(10)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: window.s(10)
                    KeyInput {
                        id: searchField
                        enabled: window.editIndex === -1
                        Layout.fillWidth: true
                        Layout.minimumWidth: window.s(80)
                        Layout.preferredHeight: window.s(38)
                        leadingIcon: "󰍉"
                        placeholderText: window.tr(window.pluginsPage ? "findPluginAction" : "find")
                        showClearButton: true
                        accentColor: window.theme.mauve
                        borderColor: Qt.alpha(window.theme.surface2,0.6)
                        onTextEdited: t => window.filterText(t)
                        onCleared: window.filterText("")
                    }
                    KeyButton {
                        visible: !window.pluginsPage && !window.busy && !window.loadFailed && window.editIndex === -1 && !window.binds.some(b => b.cmd === window.toggleCommand) && !window.conflictFor("SUPER + K", -1)
                        buttonText: window.tr("enable")
                        implicitHeight: window.s(38)
                        onClicked: window.bindShortcut()
                    }
                    KeyButton {
                        visible: !window.pluginsPage
                        enabled: !window.loadFailed && !window.busy && window.editIndex === -1
                        buttonText: window.tr("add")
                        buttonIcon: "󰐕"
                        accentColor: window.theme.blue
                        textColor: window.theme.base
                        implicitHeight: window.s(38)
                        onClicked: window.startAdd()
                    }
                    KeyButton {
                        visible: window.pluginsPage
                        enabled: window.editIndex === -1
                        buttonText: window.tr(window.showHiddenActions ? "showAvailableActions" : "showHiddenActions")
                        implicitHeight: window.s(38)
                        onClicked: {
                            window.showHiddenActions = !window.showHiddenActions;
                            pluginList.contentY = 0;
                        }
                    }
                    KeyButton {
                        visible: window.pluginsPage
                        enabled: !window.scanningActions && window.editIndex === -1
                        buttonText: window.tr("refreshActions")
                        implicitHeight: window.s(38)
                        onClicked: window.refreshActions()
                    }
                }
                LabelText {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: window.loadFailed && !window.busy ? window.tr(window.failure) : window.statusText
                    color: window.statusError || window.loadFailed ? window.theme.red : window.theme.green
                    font.pixelSize: window.s(12)
                }
                PluginCard {
                    Layout.fillWidth: true
                    visible: window.editIndex === -2 || (window.pluginsPage && window.editIndex >= 0)
                    implicitHeight: newLoader.implicitHeight + window.s(28)
                    baseColor: window.theme.surface1
                    Loader {
                        id: newLoader
                        anchors.fill: parent
                        anchors.margins: window.s(14)
                        active: parent.visible
                        sourceComponent: editorComponent
                    }
                }
                Flickable {
                    id: list
                    visible: !window.pluginsPage
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    enabled: !window.busy && !window.loadFailed
                    clip: true
                    contentWidth: width
                    contentHeight: content.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick
                    Controls.ScrollBar.vertical: Controls.ScrollBar {
                        policy: Controls.ScrollBar.AsNeeded
                        visible: list.contentHeight > list.height + 1
                        width: window.s(4)
                        padding: 0
                        contentItem: Rectangle {
                            radius: window.s(2)
                            color: window.theme.surface2
                        }
                    }
                    Column {
                        id: content
                        width: list.width - window.s(9)
                        spacing: window.s(10)
                        LabelText {
                            visible: !window.busy && !window.loadFailed && (window.category < 0 ? window.matches === 0 : !window.groups[window.category].length)
                            text: window.tr("empty")
                            width: content.width
                            height: window.s(100)
                            horizontalAlignment: Text.AlignHCenter
                            color: window.theme.subtext0
                        }
                        Repeater {
                            model: window.groupNames.length
                            delegate: Column {
                                id: sectionBox
                                required property int index
                                readonly property var entries: window.groups[index]
                                readonly property bool folded: window.collapsed.includes(index)
                                visible: (window.category < 0 || window.category === index) && entries.length > 0
                                width: content.width
                                Item {
                                    width: parent.width
                                    height: window.s(38)
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: window.s(6)
                                        anchors.rightMargin: window.s(11)
                                        spacing: window.s(9)
                                        Glyph { text: window.icons[sectionBox.index]; color: window.theme.blue; font.pixelSize: window.s(16) }
                                        LabelText {
                                            text: window.labels[sectionBox.index]
                                            font.bold: true
                                            Layout.fillWidth: true
                                        }
                                        Glyph {
                                            text: "󰅀"
                                            rotation: sectionBox.folded ? -90 : 0
                                            color: window.theme.subtext0
                                            Behavior on rotation { NumberAnimation { duration: 160 } }
                                        }
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: window.editIndex === -1
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: window.collapsed = sectionBox.folded
                                            ? window.collapsed.filter(i => i !== sectionBox.index)
                                            : window.collapsed.concat([sectionBox.index])
                                    }
                                }
                                PluginCard {
                                    width: parent.width
                                    height: sectionBox.folded ? 0 : groupItems.implicitHeight
                                    clip: true
                                    baseColor: window.theme.surface0
                                    Behavior on height { enabled: window.editIndex === -1 && !window.search; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                    Column {
                                        id: groupItems
                                        width: parent.width
                                        Repeater {
                                            model: sectionBox.visible ? sectionBox.entries : []
                                            delegate: BindingRow {
                                                width: groupItems.width
                                                divider: index !== 0
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Flickable {
                    id: pluginList
                    visible: window.pluginsPage
                    enabled: window.editIndex === -1
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    contentWidth: width
                    contentHeight: pluginContent.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick
                    Controls.ScrollBar.vertical: Controls.ScrollBar {}

                    Column {
                        id: pluginContent
                        width: pluginList.width - window.s(10)
                        spacing: window.s(8)

                        LabelText {
                            width: parent.width
                            visible: window.scanningActions || window.actionsError !== "" || !window.visiblePluginGroups.length
                            text: window.scanningActions ? window.tr("scanningActions")
                                : window.actionsError ? window.tr(window.actionsError)
                                : window.tr(window.search ? "empty" : window.showHiddenActions ? "noHiddenActions" : "noPluginActions")
                            color: window.actionsError ? window.theme.red : window.theme.subtext0
                            wrapMode: Text.WordWrap
                        }
                        Repeater {
                            model: pluginList.visible ? window.visiblePluginGroups : []
                            delegate: Column {
                                id: pluginSection
                                required property var modelData
                                width: pluginContent.width
                                spacing: window.s(5)
                                LabelText {
                                    width: parent.width
                                    text: pluginSection.modelData.id
                                    font.bold: true
                                }
                                Repeater {
                                    model: pluginSection.modelData.actions
                                    delegate: PluginActionRow {
                                        width: pluginSection.width
                                        plugin: pluginSection.modelData
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    component PluginActionRow: PluginCard {
        id: actionRow
        required property var modelData
        required property var plugin
        readonly property var matches: window.pluginBindIndex.get(modelData.command) || []
        readonly property string typeLabel: modelData.kind === "ipc" ? "IPC"
            : window.tr(modelData.kind === "popup" ? "pluginPopup" : "pluginWindow")
        implicitHeight: actionControls.implicitHeight + window.s(12)
        baseColor: window.theme.surface0

        RowLayout {
            id: actionControls
            anchors.fill: parent
            anchors.margins: window.s(6)
            spacing: window.s(7)
            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: window.s(6)
                spacing: window.s(3)
                LabelText {
                    Layout.fillWidth: true
                    text: actionRow.typeLabel + " · " + actionRow.modelData.name
                }
                LabelText {
                    visible: actionRow.matches.length > 0
                    Layout.fillWidth: true
                    text: actionRow.matches.map(i => window.binds[i].keys).join(" · ")
                    color: window.theme.subtext0
                    font.pixelSize: window.s(11)
                }
            }
            KeyButton {
                visible: !window.showHiddenActions
                enabled: !window.loadFailed && !window.busy
                buttonText: window.tr(actionRow.matches.length ? "editShortcut" : "assignShortcut")
                implicitHeight: window.s(32)
                onClicked: window.editPluginAction(actionRow.modelData, actionRow.plugin)
            }
            KeyButton {
                buttonText: window.tr(window.showHiddenActions ? "restoreAction" : "hideAction")
                accentColor: window.theme.surface2
                implicitHeight: window.s(32)
                onClicked: window.setActionHidden(actionRow.modelData.key, !window.showHiddenActions)
            }
        }
    }

    component BindingRow: Rectangle {
        id: row
        required property int modelData
        required property int index
        property bool divider
        readonly property var bind: window.binds[modelData]
        readonly property bool editing: window.editIndex === modelData
        readonly property bool workspace: !!bind && (bind.type === "workspace_goto" || bind.type === "workspace_move")
        height: editing ? editor.implicitHeight + window.s(28) : window.s(45)
        color: editing ? window.theme.surface1 : rowHover.hovered ? Qt.alpha(window.theme.surface2,0.42) : "transparent"
        radius: editing || rowHover.hovered ? window.theme.borderRadius : 0
        clip: true
        Behavior on color { ColorAnimation { duration: 120 } }
        Behavior on height { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Timer {
            id: scrollIntoView
            interval: 210
            onTriggered: if (row.editing) window.reveal(row)
        }
        onHeightChanged: if (editing) scrollIntoView.restart()
        HoverHandler { id: rowHover }
        Rectangle {
            visible: row.divider && !row.editing
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: window.s(14)
            color: window.theme.surface1
            height: 1
        }
        RowLayout {
            visible: !row.editing
            anchors.fill: parent
            anchors.leftMargin: window.s(14)
            anchors.rightMargin: window.s(10)
            spacing: window.s(9)
            LabelText {
                Layout.fillWidth: true
                text: row.bind ? window.titleFor(row.bind) : ""
                Controls.ToolTip.visible: truncated && rowHover.hovered
                Controls.ToolTip.text: text
                Controls.ToolTip.delay: 450
            }
            Row {
                id: caps
                spacing: window.s(6)
                Repeater {
                    model: row.bind ? (row.bind.keys + (row.workspace ? " + 1…0" : "")).split("+").map(k => k.trim()).filter(k => k.length > 0) : []
                    delegate: Row {
                        required property int index
                        required property string modelData
                        spacing: window.s(6)
                        LabelText {
                            visible: parent.index > 0
                            text: "+"
                            color: window.theme.subtext0
                            height: window.s(26)
                            font.pixelSize: window.s(11)
                        }
                        Rectangle {
                            height: window.s(26)
                            width: Math.max(window.s(28), legend.implicitWidth + window.s(16))
                            radius: Math.min(window.theme.borderRadius,window.s(6))
                            color: window.theme.base
                            border.width: 1
                            border.color: window.theme.surface2
                            LabelText {
                                id: legend
                                anchors.centerIn: parent
                                text: parent.parent.modelData
                                font.pixelSize: window.s(12)
                            }
                        }
                    }
                }
            }
            Glyph {
                text: "󰏫"
                color: window.theme.blue
                font.pixelSize: window.s(15)
                opacity: rowHover.hovered && rowMouse.enabled ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 110 } }
            }
        }
        MouseArea {
            id: rowMouse
            anchors.fill: parent
            enabled: window.editIndex === -1
            cursorShape: Qt.PointingHandCursor
            onClicked: window.startEdit(row.modelData)
        }
        Loader {
            id: editor
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: window.s(14)
            active: row.editing && !window.pluginsPage
            sourceComponent: editorComponent
        }
    }

    Component {
        id: editorComponent

        ColumnLayout {
            id: ed
            enabled: !window.busy && !window.loadFailed
            spacing: window.s(10)
            readonly property bool isExec: window.draft.type === "exec"
            readonly property var clash: window.draftKeys !== "" && window.draft.type !== "workspace_goto" && window.draft.type !== "workspace_move" ? window.conflictFor(window.draftKeys, window.editIndex) : null

            function startCapture() {
                window.capturing = true;
                capture.forceActiveFocus();
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: window.s(10)
                enabled: !window.confirmingDelete

                Text {
                    text: window.tr("label")
                    color: window.theme.subtext0
                    font.family: window.theme.fontFamily
                    font.pixelSize: window.s(12)
                    Layout.preferredWidth: window.s(76)
                }
                KeyInput {
                    objectName: "shortcutName"
                    Layout.fillWidth: true
                    Layout.preferredHeight: window.s(32)
                    Layout.minimumWidth: window.s(50)
                    text: window.titleFor(window.draft) || ""
                    onTextEdited: t => window.draft.name = t
                }
                PluginDropdown {
                        baseColor: window.theme.surface0
                        accentColor: window.theme.blue
                        hoverColor: Qt.lighter(baseColor, 1.2)
                        dropdownColor: window.theme.base
                        borderColor: window.theme.surface1
                        cornerRadius: window.theme.clampedBorderRadius
                    Layout.preferredWidth: window.s(168)
                    Layout.preferredHeight: window.s(32)
                    options: window.labels
                    currentIndex: window.groupIndex(window.draft.group)
                    onSelected: (i, v) => window.draft.group = window.nativeFile ? i : window.groupNames[i]
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: window.s(10)
                enabled: !window.confirmingDelete

                Text {
                    text: window.tr("keys")
                    color: window.theme.subtext0
                    font.family: window.theme.fontFamily
                    font.pixelSize: window.s(12)
                    Layout.preferredWidth: window.s(76)
                }
                KeyInput {
                    id: keysInput
                    Layout.fillWidth: true
                    Layout.preferredHeight: window.s(32)
                    placeholderText: window.tr("example")
                    text: window.draft.keys || ""
                    hasError: ed.clash !== null
                    onTextEdited: t => {
                        window.draft.keys = t;
                        window.draftKeys = t;
                    }
                }
                KeyButton {
                    buttonText: window.capturing ? window.tr("recording") : window.tr("record")
                    buttonIcon: "󰌌"
                    accentColor: window.capturing ? window.theme.peach : window.theme.surface2
                    textColor: window.capturing ? window.theme.base : window.theme.text
                    implicitHeight: window.s(32)
                    onClicked: {
                        if (window.capturing) {
                            window.capturing = false;
                            window.forceActiveFocus();
                        } else {
                            ed.startCapture();
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                visible: ed.clash !== null
                enabled: !window.confirmingDelete
                LabelText {
                    Layout.fillWidth: true
                    text: ed.clash ? window.tr("taken") + ": " + window.titleFor(ed.clash) : ""
                    color: window.theme.red
                    font.pixelSize: window.s(12)
                }
                KeyButton {
                    objectName: "recordDifferentShortcut"
                    buttonText: window.tr("recordDifferent")
                    implicitHeight: window.s(32)
                    accentColor: window.theme.surface2
                    enabled: !window.capturing
                    onClicked: ed.startCapture()
                }
            }

            Text {
                Layout.fillWidth: true
                visible: window.capturing
                wrapMode: Text.WordWrap
                text: window.tr("hint")
                color: window.theme.subtext0
                font.family: window.theme.fontFamily
                font.pixelSize: window.s(11)
            }

            Item {
                id: capture
                width: 0
                height: 0
                focus: window.capturing
                Keys.onPressed: event => {
                    event.accepted = true;
                    if (event.key === Qt.Key_Escape) {
                        window.capturing = false;
                        return;
                    }
                    if (event.isAutoRepeat) return;
                    const attempt = window.captureAttempt;
                    window.comboFromEvent(event, combo => {
                        if (!window.capturing || attempt !== window.captureAttempt) return;
                        if (combo === null) {
                            window.setStatus(window.tr("keyLayoutUnavailable"), true);
                            return;
                        }
                        window.draft.keys = combo;
                        window.draftKeys = combo;
                        keysInput.text = combo;
                        window.capturing = false;
                        window.forceActiveFocus();
                    });
                }
            }

            RowLayout {
                Layout.fillWidth: true
                visible: ed.isExec
                spacing: window.s(10)
                enabled: !window.confirmingDelete

                Text {
                    text: window.tr("command")
                    color: window.theme.subtext0
                    font.family: window.theme.fontFamily
                    font.pixelSize: window.s(12)
                    Layout.preferredWidth: window.s(76)
                }
                KeyInput {
                    Layout.fillWidth: true
                    Layout.preferredHeight: window.s(32)
                    placeholderText: window.tr("placeholder")
                    text: window.draft.cmd || ""
                    onTextEdited: t => window.draft.cmd = t
                }
            }

            Text {
                Layout.fillWidth: true
                visible: !ed.isExec
                text: window.draft.type === "dispatch" ? window.tr("builtin") : window.tr("workspace")
                color: window.theme.subtext0
                font.family: window.theme.fontFamily
                font.pixelSize: window.s(11)
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: window.s(10)
                visible: !window.confirmingDelete

                KeyButton {
                    objectName: "requestShortcutDelete"
                    buttonText: window.tr("delete")
                    buttonIcon: "󰆴"
                    visible: window.editIndex >= 0
                    accentColor: window.theme.surface2
                    textColor: window.theme.red
                    implicitHeight: window.s(32)
                    onClicked: {
                        window.capturing = false;
                        window.confirmingDelete = true;
                        window.forceActiveFocus();
                    }
                }
                Item {
                    Layout.fillWidth: true
                }
                KeyButton {
                    buttonText: window.tr("cancel")
                    accentColor: window.theme.surface2
                    implicitHeight: window.s(32)
                    onClicked: window.cancelEdit()
                }
                KeyButton {
                    buttonText: window.tr("save")
                    buttonIcon: "󰆓"
                    accentColor: window.theme.blue
                    textColor: window.theme.base
                    implicitHeight: window.s(32)
                    onClicked: window.saveEdit()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: window.s(10)
                visible: window.confirmingDelete

                LabelText {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: window.tr("confirmDelete")
                }
                KeyButton {
                    objectName: "cancelShortcutDelete"
                    buttonText: window.tr("cancel")
                    accentColor: window.theme.surface2
                    implicitHeight: window.s(32)
                    onClicked: window.confirmingDelete = false
                }
                KeyButton {
                    objectName: "confirmShortcutDelete"
                    buttonText: window.tr("delete")
                    accentColor: window.theme.surface2
                    textColor: window.theme.red
                    implicitHeight: window.s(32)
                    onClicked: window.removeBind(window.editIndex)
                }
            }
        }
    }
}
