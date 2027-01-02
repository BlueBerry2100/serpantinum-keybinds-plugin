import QtQuick
import Quickshell
import "plugin" as Plugin

ShellRoot {
    id: test

    QtObject {
        id: mainStub
        property real panelX: -1
        property real panelY: -1
        signal closeRequested()
    }
    property string closedId: ""
    property var requests: []
    property string openedFolder: ""
    property var pluginSettings: ({})
    property bool actionScanFails: false
    property bool windowScanFails: false
    readonly property var terminal: ({name: "$terminal", cmd: "$terminal", keys: "SUPER + Return", group: 0, type: "exec"})
    readonly property var closeWindow: ({name: "kill", label: "closeWindow", cmd: "", keys: "SUPER + Q", group: 2, type: "dispatch"})

    Component {
        id: editorComponent

        Plugin.KeybindsPopup {
            anchors.fill: parent
            context: ({
                compositor: {name: "sway"},
                path: "/unused",
                s: value => value,
                main: mainStub,
                windows: {close: id => test.closedId = id},
                setting: (key, fallback) => test.pluginSettings[key] ?? fallback,
                setSetting: (key, value) => test.pluginSettings[key] = value,
                t: key => ({terminal: "Terminal", closeWindow: "Close window"})[key] || key,
                theme: {
                    base: "#202020", blue: "#8080ff", borderRadius: 6, clampedBorderRadius: 6,
                    elementOpacity: 1, fontFamily: "Sans", glassActive: false, green: "#00b040",
                    iconFont: "Sans", mantle: "#101010", mauve: "#b080bf", peach: "#ffb080",
                    red: "#ff6060", subtext0: "#c0c0c0", surface0: "#303030", surface1: "#404040",
                    surface2: "#505050", text: "#eeeeee"
                },
                exec: (argv, done) => {
                    if (argv[0] === "xdg-open") {
                        test.compare(argv.length, 2);
                        test.openedFolder = argv[1];
                        done(0, "", "");
                        return true;
                    }
                    if (argv[2] === "/unused/keymap.py") {
                        const symbol = argv[4] === "!" ? "1" : argv[4] === "1" ? "ampersand"
                            : argv[4] === "Й" ? "q" : "";
                        done(0, symbol, "");
                        return true;
                    }
                    if (argv[0] === "serpantinum") {
                        test.compare(argv.join("|"), "serpantinum|ipc|call|plugins|list|");
                        if (test.actionScanFails) {
                            done(1, "", "IPC unavailable");
                        } else {
                            done(0, JSON.stringify({
                                "dantyro.quick-games": [],
                                "test.hud": [],
                                "test.panel": [],
                                "test.radio": [],
                                "test.tools": ["run", "run", "runWithArgs", "bad;name"],
                                "test.invalid;id": ["run"]
                            }), "");
                        }
                        return true;
                    }
                    if (argv[1] === "plugins" && argv[2] === "list") {
                        if (test.windowScanFails) {
                            done(1, "", "Catalog unavailable");
                        } else {
                            done(0, JSON.stringify({plugins: [
                                {id: "dantyro.quick-games", manifest: {contributes: {quickActions: [{id: "games"}]}}},
                                {id: "test.hud", manifest: {contributes: {windows: [{id: "hud", autostart: true}]}}},
                                {id: "test.panel", manifest: {contributes: {windows: [{id: "mixer"}, {id: "mixer"}, {id: "bad;name"}]}}},
                                {id: "test.radio", manifest: {contributes: {popups: [{id: "radio"}, {id: "radio"}, {id: "bad;name"}]}}},
                                {id: "test.tools", manifest: {contributes: {windows: [{id: "hud", autostart: true}, {id: "run"}], popups: [{id: "run"}]}}},
                                {id: "test.disabled", manifest: {contributes: {windows: [{id: "editor"}]}}},
                            ]}), "");
                        }
                        return true;
                    }
                    test.compare(argv[0], "python3");
                    let request = JSON.parse(argv[4]);
                    if (request)
                        test.requests.push(request);
                    let binds = request && request.item === null ? [test.closeWindow] : [test.terminal, test.closeWindow];
                    if (request && request.index === -2) binds.push(request.item);
                    done(0, JSON.stringify({binds: binds, reserved: ["SUPER + M"], version: "fixture", folder: "/test config/sway/configDir"}), "");
                    return true;
                }
            })
        }
    }

    FloatingWindow {
        implicitWidth: 920
        implicitHeight: 700
        visible: true
        Item { id: content; anchors.fill: parent }
    }

    function compare(actual, expected) {
        if (actual !== expected)
            throw new Error("Expected " + expected + ", got " + actual);
    }

    function findChild(item, name) {
        if (item.objectName === name)
            return item;
        for (let child of item.children) {
            let found = findChild(child, name);
            if (found)
                return found;
        }
        return null;
    }

    Timer {
        interval: 50
        running: true
        onTriggered: {
            try {
                let editor = editorComponent.createObject(content);
                const folderButton = findChild(editor, "openFolder");
                compare(folderButton.enabled, true);
                folderButton.clicked();
                compare(openedFolder, "/test config/sway/configDir");
                editor.nativeFile = false;
                folderButton.clicked();
                compare(openedFolder, editor.configHome + "/hypr");
                editor.nativeFile = true;
                testWindowMode(editor.context);
                testShiftedCapture(editor);
                editor.nativeFile = true;
                testConflictWarning(editor);
                testTitlesAndDeleteConfirmation(editor);
                testPluginActions(editor);
                console.info("EDITOR TESTS PASSED");
            } catch (err) {
                console.error(err, err.stack);
            }
            Qt.quit();
        }
    }

    function testWindowMode(context) {
        const host = Qt.createComponent("plugin/Editor.qml");
        if (host.status !== Component.Ready) throw new Error(host.errorString());
        pluginSettings.classicWindow = true;
        const loader = host.createObject(content, {plugin: context, windowId: "editor"});
        compare(loader.item.panel.managedWindow, loader.item);
        pluginSettings.classicWindow = false;
        compare(loader.item.panel.managedWindow, loader.item);
        mainStub.closeRequested();
        compare(typeof loader.item.panel.exitCallback, "function");
        loader.item.closed();
        compare(closedId, "editor");
        loader.destroy();
    }

    function testShiftedCapture(editor) {
        const modifiers = Qt.MetaModifier | Qt.ShiftModifier;
        const check = (key, scanCode, expected) =>
            editor.comboFromEvent({key, modifiers, nativeScanCode: scanCode}, value => compare(value, expected));
        check(Qt.Key_Exclam, 10, "SUPER + SHIFT + 1");
        check(Qt.Key_1, 10, "SUPER + SHIFT + ampersand");
        check("Й".charCodeAt(0), 24, "SUPER + SHIFT + q");
        check(Qt.Key_A, 38, "SUPER + SHIFT + A");
        check(Qt.Key_Question, 61, null);
        editor.nativeFile = false;
        check(Qt.Key_Question, 61, "SUPER + SHIFT + code:61");
    }

    function testConflictWarning(editor) {
        editor.startEdit(0);
        let record = findChild(editor, "recordDifferentShortcut");
        compare(record.visible, false);
        compare(editor.conflictFor("Super + Q", 0).name, "kill");
        const source = editor.documentData;
        editor.documentData = Object.assign({}, source, {modifiers: {"$leader": "ALT"}, reserved: ["$leader + F11"]});
        compare(editor.conflictFor("ALT + F11", 0).name, "uneditableShortcut");
        compare(editor.conflictFor("SUPER + F11", 0), null);
        editor.documentData = source;
        editor.draft.keys = "Super + M";
        editor.draftKeys = "Super + M";
        compare(editor.conflictFor(editor.draftKeys, 0).name, "uneditableShortcut");
        compare(record.visible, true);
        editor.saveEdit();
        compare(requests.length, 0);
        record.clicked();
        compare(editor.capturing, true);
        editor.cancelEdit();
    }

    function testTitlesAndDeleteConfirmation(editor) {
        compare(editor.titleFor(editor.binds[0]), "Terminal");
        compare(editor.titleFor(editor.binds[1]), "Close window");
        editor.startEdit(0);
        let input = findChild(editor, "shortcutName");
        compare(input.text, "Terminal");
        compare(editor.draft.name, "$terminal");
        editor.draft.keys = "SUPER + T";
        editor.saveEdit();
        compare(requests.length, 1);
        compare(requests[0].item.name, "$terminal");
        compare(requests[0].item.cmd, "$terminal");
        requests = [];
        editor.startEdit(0);

        let ask = findChild(editor, "requestShortcutDelete");
        let cancel = findChild(editor, "cancelShortcutDelete");
        let confirm = findChild(editor, "confirmShortcutDelete");
        editor.removeBind(0);
        compare(requests.length, 0);
        ask.clicked();
        compare(confirm.visible, true);
        compare(requests.length, 0);
        cancel.clicked();
        compare(confirm.visible, false);
        compare(requests.length, 0);
        ask.clicked();
        confirm.clicked();
        compare(requests.length, 1);
        compare(requests[0].index, 0);
        compare(requests[0].item, null);
        compare(editor.binds.length, 1);
    }

    function testPluginActions(editor) {
        requests = [];
        editor.showPlugins();
        compare(editor.pluginsPage, true);
        compare(editor.scanningActions, false);
        compare(editor.actionsError, "");
        compare(editor.visiblePluginGroups.length, 3);
        const panel = editor.visiblePluginGroups[0];
        compare(panel.id, "test.panel");
        compare(panel.actions.length, 1);
        const mixer = panel.actions[0];
        compare(mixer.command, "serpantinum plugin window test.panel mixer open");
        const radio = editor.visiblePluginGroups[1];
        compare(radio.id, "test.radio");
        compare(radio.actions.length, 1);
        const popup = radio.actions[0];
        compare(popup.command, "serpantinum plugin popup test.radio radio open");
        const tools = editor.visiblePluginGroups[2];
        compare(tools.id, "test.tools");
        compare(tools.actions.length, 4);
        const action = tools.actions[0];
        compare(action.command, "serpantinum plugin ipc test.tools run");
        compare(new Set([action.key, tools.actions[2].key, tools.actions[3].key]).size, 3);

        editor.filterText("dantyro.quick-games");
        compare(editor.visiblePluginGroups.length, 0);
        editor.clearSearch();
        editor.editPluginAction(action, tools);
        compare(editor.editIndex, -2);
        compare(editor.draft.cmd, action.command);
        editor.draft.keys = "SUPER + Q";
        editor.saveEdit();
        compare(requests.length, 0);
        editor.draft.keys = "SUPER + F10";
        editor.draft.cmd += " 40";
        editor.saveEdit();
        compare(requests.length, 1);
        compare(requests[0].item.cmd, action.command + " 40");
        editor.editPluginAction(action, tools);
        compare(editor.editIndex, 2);
        compare(editor.draft.keys, "SUPER + F10");
        editor.cancelEdit();

        editor.setActionHidden(action.key, true);
        compare(editor.visiblePluginGroups[2].actions.length, 3);
        compare(editor.binds.length, 3);
        let reopened = editorComponent.createObject(content);
        reopened.showPlugins();
        compare(reopened.visiblePluginGroups[2].actions.length, 3);
        reopened.showHiddenActions = true;
        compare(reopened.visiblePluginGroups[0].actions[0].key, action.key);
        reopened.setActionHidden(action.key, false);
        compare(reopened.visiblePluginGroups.length, 0);
        reopened.showHiddenActions = false;
        compare(reopened.visiblePluginGroups[2].actions.length, 4);

        reopened.editPluginAction(mixer, panel);
        compare(reopened.editIndex, -2);
        compare(reopened.draft.cmd, mixer.command);
        reopened.draft.keys = "SUPER + F11";
        reopened.saveEdit();
        compare(requests[1].item.cmd, mixer.command);
        reopened.editPluginAction(mixer, panel);
        compare(reopened.editIndex, 2);
        compare(reopened.draft.keys, "SUPER + F11");
        reopened.cancelEdit();

        reopened.editPluginAction(popup, radio);
        compare(reopened.draft.cmd, popup.command);
        reopened.draft.keys = "SUPER + F12";
        reopened.saveEdit();
        compare(requests[2].item.cmd, popup.command);
        reopened.setActionHidden(popup.key, true);
        compare(reopened.visiblePluginGroups.length, 2);
        reopened.showHiddenActions = true;
        compare(reopened.visiblePluginGroups[0].actions[0].key, popup.key);
        reopened.setActionHidden(popup.key, false);
        reopened.showHiddenActions = false;
        compare(reopened.visiblePluginGroups.length, 3);

        windowScanFails = true;
        reopened.refreshActions();
        compare(reopened.actionsError, "pluginSurfaceListFailed");
        compare(reopened.visiblePluginGroups.length, 1);
        compare(reopened.visiblePluginGroups[0].actions.length, 2);
        windowScanFails = false;

        actionScanFails = true;
        reopened.refreshActions();
        compare(reopened.actionsError, "actionScanFailed");
        compare(reopened.scanningActions, false);
        compare(reopened.visiblePluginGroups.length, 1);
        reopened.destroy();
    }
}
