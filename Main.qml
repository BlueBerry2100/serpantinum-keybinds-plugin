import QtQuick
import qs.sdk

PluginMain {
    id: root
    property real panelX: -1
    property real panelY: -1
    signal closeRequested()

    Ipc {
        function toggleEditor() {
            if (root.plugin.windows.isOpen("editor"))
                root.closeRequested();
            else
                root.plugin.windows.open("editor");
        }
    }
}
