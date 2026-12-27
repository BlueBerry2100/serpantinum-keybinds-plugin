import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.sdk

PluginWindow {
    id: host
    readonly property string compositorName: host.plugin && host.plugin.compositor ? host.plugin.compositor.name : ""
    WlrLayershell.keyboardFocus: compositorName === "mango" || compositorName === "sway"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
    layer: "overlay"
    anchors { left: true; right: true; top: true; bottom: true }
    mask: Region { item: panel }

    KeybindsPopup {
        id: panel
        context: host.plugin
        width: Math.min(parent.width, s(920))
        height: Math.min(parent.height, s(700))
        readonly property real limitX: Math.max(0, parent.width - width)
        readonly property real limitY: Math.max(0, parent.height - height)
        readonly property var stateStore: host.plugin.main
        x: stateStore && stateStore.panelX >= 0 ? Math.min(limitX, stateStore.panelX) : Math.round(limitX / 2)
        y: stateStore && stateStore.panelY >= 0 ? Math.min(limitY, stateStore.panelY) : Math.round(limitY / 2)
        onDismiss: host.close()
        Connections {
            target: host.plugin.main
            function onCloseRequested() {
                if (!panel.pending) panel.startExit(() => host.close());
            }
        }
    }
}
