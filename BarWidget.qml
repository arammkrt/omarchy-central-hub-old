// Adapted from Omarchy's menu button. See THIRD_PARTY_NOTICES.md.
import QtQuick
import qs.Ui
import "." as Local

BarWidget {
    id: root
    moduleName: "io.github.arammkrt.central-hub"
    // Stays on the bar while hidden, because that is what keeps the plugin on.
    visible: Local.Preferences.setupDone && Local.Preferences.replaceMenuButton
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    BarIconButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        text: "\ue900"
        fontFamily: "omarchy"

        onPressed: function(mouseButton) {
            if (!root.bar) return
            if (mouseButton === Qt.RightButton) {
                root.bar.run("xdg-terminal-exec")
            } else {
                if (!root.bar.shell || typeof root.bar.shell.toggle !== "function" ||
                    !root.bar.shell.toggle("io.github.arammkrt.central-hub", "{}"))
                    root.bar.run("omarchy-shell shell toggle io.github.arammkrt.central-hub")
            }
        }
    }
}
