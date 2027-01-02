import QtQuick

Loader {
    id: root
    required property var plugin
    required property string windowId
    property bool closing: false

    // Read once per opening so a settings change cannot discard an edit.
    Component.onCompleted: {
        const file = plugin.setting("classicWindow", false) ? "Classic.qml" : "Overlay.qml";
        setSource(Qt.resolvedUrl(file), {plugin: plugin, windowId: windowId});
    }

    Connections {
        target: root.item
        function onCloseEditor() { root.closeEditor(); }
    }

    function closeEditor() {
        if (closing) return;
        closing = true;
        plugin.windows.close(windowId);
    }

    Connections {
        target: root.plugin.main
        function onCloseRequested() {
            const panel = root.item?.panel;
            if (panel && !panel.pending) panel.startExit(() => root.closeEditor());
        }
    }
}
