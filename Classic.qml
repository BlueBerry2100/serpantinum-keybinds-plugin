import QtQuick
import Quickshell

FloatingWindow {
    id: win
    required property var plugin
    required property string windowId
    signal closeEditor()
    property alias panel: editor
    title: plugin.t("title")
    color: "transparent"
    implicitWidth: Math.min(plugin.s(920), screen ? screen.width : Infinity)
    implicitHeight: Math.min(plugin.s(700), screen ? screen.height : Infinity)
    minimumSize: Qt.size(implicitWidth, implicitHeight)
    maximumSize: minimumSize
    visible: true
    property bool closeAfterRequest: false
    onClosed: {
        if (editor.busy) closeAfterRequest = true;
        else closeEditor();
    }

    KeybindsPopup {
        id: editor
        anchors.fill: parent
        context: plugin
        managedWindow: win
        onDismiss: win.closeEditor()
        onBusyChanged: if (!busy && win.closeAfterRequest) Qt.callLater(() => win.closeEditor())
    }
}
