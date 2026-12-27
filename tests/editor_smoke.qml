import QtQuick
import Quickshell
import "plugin" as Plugin

ShellRoot {
    id: test

    property var requests: []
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
                main: {panelX: -1, panelY: -1},
                t: key => ({terminal: "Terminal", closeWindow: "Close window"})[key] || key,
                theme: {
                    base: "#202020", blue: "#8080ff", borderRadius: 6, clampedBorderRadius: 6,
                    elementOpacity: 1, fontFamily: "Sans", glassActive: false, green: "#00b040",
                    iconFont: "Sans", mantle: "#101010", mauve: "#b080bf", peach: "#ffb080",
                    red: "#ff6060", subtext0: "#c0c0c0", surface0: "#303030", surface1: "#404040",
                    surface2: "#505050", text: "#eeeeee"
                },
                exec: (argv, done) => {
                    let request = JSON.parse(argv[4]);
                    if (request)
                        test.requests.push(request);
                    let binds = request && request.item === null ? [test.closeWindow] : [test.terminal, test.closeWindow];
                    done(0, JSON.stringify({binds: binds, reserved: ["SUPER + M"], version: "fixture"}), "");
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
                testShiftedCapture(editor);
                editor.nativeFile = true;
                testConflictWarning(editor);
                testTitlesAndDeleteConfirmation(editor);
                console.info("EDITOR TESTS PASSED");
            } catch (err) {
                console.error(err, err.stack);
            }
            Qt.quit();
        }
    }

    function testShiftedCapture(editor) {
        let modifiers = Qt.MetaModifier | Qt.ShiftModifier;
        compare(editor.comboFromEvent({key: Qt.Key_Exclam, modifiers: modifiers, nativeScanCode: 10}), "SUPER + SHIFT + 1");
        compare(editor.comboFromEvent({key: Qt.Key_ParenRight, modifiers: modifiers, nativeScanCode: 19}), "SUPER + SHIFT + 0");
        compare(editor.comboFromEvent({key: Qt.Key_Question, modifiers: modifiers, nativeScanCode: 61}), "SUPER + SHIFT + slash");
        compare(editor.comboFromEvent({key: Qt.Key_A, modifiers: modifiers, nativeScanCode: 38}), "SUPER + SHIFT + A");
        editor.nativeFile = false;
        compare(editor.comboFromEvent({key: Qt.Key_Exclam, modifiers: modifiers, nativeScanCode: 10}), "SUPER + SHIFT + code:10");
    }

    function testConflictWarning(editor) {
        editor.startEdit(0);
        let record = findChild(editor, "recordDifferentShortcut");
        compare(record.visible, false);
        compare(editor.conflictFor("Super + Q", 0).name, "kill");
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
}
