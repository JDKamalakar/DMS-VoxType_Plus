import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins
import qs.DCommon.Widgets

PluginSettings {
    id: root

    pluginId: "voxTypeOsd"

    readonly property real outerR: Theme.cornerRadius || 12
    readonly property real innerR: 4

    readonly property string _pluginDirPath: {
        let u = String(Qt.resolvedUrl(".") || "");
        if (u.startsWith("file://")) {
            u = u.substring(7);
        }
        return u.endsWith("/") ? u.slice(0, -1) : u;
    }

    property bool reqExpanded: !(hasVoxtype && hasAudioBridge)
    property bool hasVoxtype: false
    property bool hasAudioBridge: false
    property bool isDaemonRunning: false
    property bool isCheckingDeps: true
    property bool isInstalling: false
    property string installStatusText: ""

    property string vtEngine: "whisper"
    property string vtModel: "base.en"
    property string vtLanguage: "en"
    property string vtBackend: "local"
    property bool isDownloadingModel: false
    property string vtStatusText: ""

    function checkDependencies() {
        isCheckingDeps = true;
        depCheckProc.running = false;
        depCheckProc.running = true;
        loadVtConfig();
    }

    function loadVtConfig() {
        vtConfigProc.command = ["python3", root._pluginDirPath + "/voxtype_config.py"];
        vtConfigProc.running = false;
        vtConfigProc.running = true;
    }

    function setVtConfig(section, key, value) {
        vtConfigProc.command = ["python3", root._pluginDirPath + "/voxtype_config.py", "set", section, key, value];
        vtConfigProc.running = false;
        vtConfigProc.running = true;
        vtStatusText = I18n.tr("Saved to ~/.config/voxtype/config.toml", "Saved VoxType config");
    }

    function downloadVtModel() {
        isDownloadingModel = true;
        vtStatusText = I18n.tr("Downloading selected model...", "Downloading VoxType model");
        vtDownloadModelProc.running = false;
        vtDownloadModelProc.running = true;
    }

    function restartVtDaemon() {
        vtStatusText = I18n.tr("Starting VoxType daemon...", "Restarting VoxType daemon");
        Quickshell.execDetached(["bash", "-c", "export PATH=\"$HOME/.local/bin:$PATH\"; systemctl --user restart voxtype 2>/dev/null || (pkill -x voxtype 2>/dev/null; sleep 0.2; exec voxtype daemon >/dev/null 2>&1)"]);
        daemonRefreshTimer.restart();
    }

    Timer {
        id: daemonRefreshTimer
        interval: 800
        onTriggered: {
            root.vtStatusText = I18n.tr("VoxType daemon started.", "VoxType daemon restarted");
            root.checkDependencies();
        }
    }

    function runInstaller() {
        isInstalling = true;
        installStatusText = I18n.tr("Installing VoxType...", "Status text while installing VoxType");
        installProc.running = false;
        installProc.running = true;
    }

    Component.onCompleted: checkDependencies()

    Process {
        id: depCheckProc
        command: ["bash", "-c", "command -v voxtype >/dev/null 2>&1 && echo 'VT=1' || echo 'VT=0'; command -v voxtype-audio-bridge >/dev/null 2>&1 && echo 'AB=1' || echo 'AB=0'; (systemctl --user is-active --quiet voxtype 2>/dev/null || pgrep -x voxtype >/dev/null 2>&1) && echo 'DM=1' || echo 'DM=0'"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.isCheckingDeps = false;
                let out = (text || "").trim();
                root.hasVoxtype = out.includes("VT=1");
                root.hasAudioBridge = out.includes("AB=1");
                root.isDaemonRunning = out.includes("DM=1");
            }
        }
    }

    Process {
        id: installProc
        command: ["bash", root._pluginDirPath + "/install_voxtype.sh"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.isInstalling = false;
                let out = (text || "").trim();
                let lines = out.split("\n");
                root.installStatusText = lines.length > 0 ? lines[lines.length - 1] : I18n.tr("Installation finished.", "Status text after installer finishes");
                root.checkDependencies();
            }
        }
    }

    Process {
        id: vtConfigProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    let cfg = JSON.parse((text || "{}").trim());
                    if (cfg.engine) root.vtEngine = cfg.engine;
                    if (cfg.whisper_model) root.vtModel = cfg.whisper_model;
                    if (cfg.whisper_language) root.vtLanguage = cfg.whisper_language;
                    if (cfg.whisper_backend) root.vtBackend = cfg.whisper_backend;
                } catch (e) {
                    console.warn("Failed to parse voxtype config:", e);
                }
            }
        }
    }

    Process {
        id: vtDownloadModelProc
        command: ["bash", "-c", "voxtype setup --download 2>&1"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.isDownloadingModel = false;
                let out = (text || "").trim();
                let lines = out.split("\n");
                root.vtStatusText = lines.length > 0 ? lines[lines.length - 1] : I18n.tr("Model download finished.", "Model download finished");
            }
        }
    }

    Process {
        id: vtRestartProc
        command: ["bash", "-c", "export PATH=\"$HOME/.local/bin:$PATH\"; systemctl --user restart voxtype 2>/dev/null || (pkill -x voxtype 2>/dev/null; setsid -f voxtype daemon >/dev/null 2>&1); sleep 0.5"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.vtStatusText = I18n.tr("VoxType daemon restarted.", "VoxType daemon restarted");
                root.checkDependencies();
            }
        }
    }

    // =========================================================================
    // WAVEFORM & OSD SETTINGS (Modern Segmented Cards)
    // =========================================================================
    Column {
        width: parent.width
        spacing: Theme.spacingS

        RowLayout {
            width: parent.width
            spacing: Theme.spacingS

            DIcon {
                name: "graphic_eq"
                size: 16
                color: Theme.primary
            }
            StyledText {
                Layout.fillWidth: true
                text: I18n.tr("Waveform & OSD", "Section header for Waveform and OSD settings")
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.Bold
                color: Theme.surfaceText
            }
        }

        Column {
            width: parent.width
            spacing: 2

        // 1. Waveform Speed (top of group)
        Rectangle {
            width: parent.width
            height: wfSpeedCol.implicitHeight + Theme.spacingM * 2
            topLeftRadius: root.outerR
            topRightRadius: root.outerR
            bottomLeftRadius: root.innerR
            bottomRightRadius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            ColumnLayout {
                id: wfSpeedCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingS

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingM

                    Rectangle {
                        width: 32; height: 32; radius: 16
                        color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                        DIcon { anchors.centerIn: parent; name: "speed"; size: 18; color: Theme.primary }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        StyledText {
                            text: I18n.tr("Waveform Speed", "VoxType OSD waveform movement speed setting")
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: I18n.tr("Choose how quickly waveform columns move across the OSD", "Description for the VoxType OSD waveform speed setting")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                SelectionSettingV2 {
                    Layout.fillWidth: true
                    settingKey: "waveformSpeed"
                    label: ""
                    description: ""
                    defaultValue: "balanced"
                    options: [
                        { label: I18n.tr("Slow (0.75×)", "Slow VoxType OSD waveform speed option"), value: "slow" },
                        { label: I18n.tr("Balanced (1×)", "Default VoxType OSD waveform speed option"), value: "balanced" },
                        { label: I18n.tr("Fast (1.5×)", "Fast VoxType OSD waveform speed option"), value: "fast" }
                    ]
                }
            }
        }

        // 2. Waveform Sensitivity
        Rectangle {
            width: parent.width
            height: wfSensSlider.implicitHeight + Theme.spacingM * 2
            radius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            SliderSettingV2 {
                id: wfSensSlider
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                settingKey: "waveformSensitivity"
                label: I18n.tr("Waveform Sensitivity", "VoxType OSD microphone waveform sensitivity setting")
                description: I18n.tr("Adjust how strongly the waveform responds to microphone input", "Description for the VoxType OSD waveform sensitivity setting")
                defaultValue: "3"
                minVal: 1
                maxVal: 10
                isFloatBackend: false
                showPercentage: false
                iconName: "mic"
            }
        }

        // 3. OSD Width
        Rectangle {
            width: parent.width
            height: osdWidthCol.implicitHeight + Theme.spacingM * 2
            radius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            ColumnLayout {
                id: osdWidthCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingS

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingM

                    Rectangle {
                        width: 32; height: 32; radius: 16
                        color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                        DIcon { anchors.centerIn: parent; name: "width"; size: 18; color: Theme.primary }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        StyledText {
                            text: I18n.tr("OSD Width", "VoxType OSD width setting")
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: I18n.tr("Choose the horizontal size of the OSD", "Description for the VoxType OSD width setting")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                SelectionSettingV2 {
                    Layout.fillWidth: true
                    settingKey: "osdWidth"
                    label: ""
                    description: ""
                    defaultValue: "standard"
                    options: [
                        { label: I18n.tr("Small (Circle)", "Small circle VoxType OSD width option"), value: "small" },
                        { label: I18n.tr("Compact", "Compact VoxType OSD width option"), value: "compact" },
                        { label: I18n.tr("Standard", "Default VoxType OSD width option"), value: "standard" },
                        { label: I18n.tr("Wide", "Wide VoxType OSD width option"), value: "wide" }
                    ]
                }
            }
        }

        // 4. OSD Position (9 positions across screen)
        Rectangle {
            width: parent.width
            height: osdPosCol.implicitHeight + Theme.spacingM * 2
            radius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            ColumnLayout {
                id: osdPosCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingS

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingM

                    Rectangle {
                        width: 32; height: 32; radius: 16
                        color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                        DIcon { anchors.centerIn: parent; name: "open_with"; size: 18; color: Theme.primary }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        StyledText {
                            text: I18n.tr("OSD Position", "VoxType OSD screen position setting")
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: I18n.tr("Choose where the OSD appears on the screen", "Description for the VoxType OSD position setting")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                SelectionSettingV2 {
                    Layout.fillWidth: true
                    settingKey: "osdPosition"
                    label: ""
                    description: ""
                    defaultValue: "bottom_center"
                    options: [
                        { label: I18n.tr("Top Left", "Top left OSD position"), value: "top_left" },
                        { label: I18n.tr("Top Center", "Top center OSD position"), value: "top_center" },
                        { label: I18n.tr("Top Right", "Top right OSD position"), value: "top_right" },
                        { label: I18n.tr("Center Left", "Center left OSD position"), value: "center_left" },
                        { label: I18n.tr("Center", "Center OSD position"), value: "center" },
                        { label: I18n.tr("Center Right", "Center right OSD position"), value: "center_right" },
                        { label: I18n.tr("Bottom Left", "Bottom left OSD position"), value: "bottom_left" },
                        { label: I18n.tr("Bottom Center", "Bottom center OSD position"), value: "bottom_center" },
                        { label: I18n.tr("Bottom Right", "Bottom right OSD position"), value: "bottom_right" }
                    ]
                }
            }
        }

        // 5. OSD Orientation (Auto, Horizontal, Vertical)
        Rectangle {
            width: parent.width
            height: osdOrientCol.implicitHeight + Theme.spacingM * 2
            radius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            ColumnLayout {
                id: osdOrientCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingS

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingM

                    Rectangle {
                        width: 32; height: 32; radius: 16
                        color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                        DIcon { anchors.centerIn: parent; name: "screen_rotation"; size: 18; color: Theme.primary }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        StyledText {
                            text: I18n.tr("OSD Orientation", "VoxType OSD orientation setting")
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: I18n.tr("Choose horizontal, vertical, or automatic based on position", "Description for the VoxType OSD orientation setting")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                SegmentedSetting {
                    Layout.fillWidth: true
                    settingKey: "osdOrientation"
                    defaultValue: "auto"
                    options: [
                        { title: I18n.tr("Auto", "Automatic OSD orientation"), value: "auto", icon: "auto_awesome" },
                        { title: I18n.tr("Horizontal", "Horizontal OSD orientation"), value: "horizontal", icon: "swap_horiz" },
                        { title: I18n.tr("Vertical", "Vertical OSD orientation"), value: "vertical", icon: "swap_vert" }
                    ]
                }
            }
        }

        // 6. Edge Offset
        Rectangle {
            width: parent.width
            height: bottomDistCol.implicitHeight + Theme.spacingM * 2
            radius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            ColumnLayout {
                id: bottomDistCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingS

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingM

                    Rectangle {
                        width: 32; height: 32; radius: 16
                        color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                        DIcon { anchors.centerIn: parent; name: "vertical_align_bottom"; size: 18; color: Theme.primary }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        StyledText {
                            text: I18n.tr("Edge Offset", "VoxType OSD distance from screen edge setting")
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: I18n.tr("Choose how far the OSD sits from the screen edge", "Description for the VoxType OSD edge offset setting")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                SelectionSettingV2 {
                    Layout.fillWidth: true
                    settingKey: "bottomDistance"
                    label: ""
                    description: ""
                    defaultValue: "standard"
                    options: [
                        { label: I18n.tr("Close", "Close-to-edge VoxType OSD position option"), value: "close" },
                        { label: I18n.tr("Standard", "Default VoxType OSD position option"), value: "standard" },
                        { label: I18n.tr("Raised", "Raised VoxType OSD position option"), value: "raised" }
                    ]
                }
            }
        }

        // 5. Show while transcribing
        Rectangle {
            width: parent.width
            height: transcribingRow.implicitHeight + Theme.spacingM * 2
            radius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            RowLayout {
                id: transcribingRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingM

                Rectangle {
                    width: 32; height: 32; radius: 16
                    color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                    DIcon { anchors.centerIn: parent; name: "subtitles"; size: 18; color: Theme.primary }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    StyledText {
                        text: I18n.tr("Show While Transcribing", "VoxType OSD visibility during transcription setting")
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Font.Medium
                        color: Theme.surfaceText
                    }
                    StyledText {
                        text: I18n.tr("Keep the OSD visible after recording while VoxType transcribes", "Description for the VoxType OSD visibility during transcription setting")
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }
                }

                DankToggle {
                    id: transcribingToggle
                    checked: PluginService.loadPluginData("voxTypeOsd", "showWhileTranscribing", true)
                    onToggled: isChecked => PluginService.savePluginData("voxTypeOsd", "showWhileTranscribing", isChecked)
                }
            }
        }

        // 8. Show cancel button
        Rectangle {
            width: parent.width
            height: cancelRow.implicitHeight + Theme.spacingM * 2
            radius: root.innerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            RowLayout {
                id: cancelRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingM

                Rectangle {
                    width: 32; height: 32; radius: 16
                    color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                    DIcon { anchors.centerIn: parent; name: "close"; size: 18; color: Theme.primary }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    StyledText {
                        text: I18n.tr("Show Cancel Button", "VoxType OSD cancel button visibility setting")
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Font.Medium
                        color: Theme.surfaceText
                    }
                    StyledText {
                        text: I18n.tr("Show the button that cancels the current recording or transcription", "Description for the VoxType OSD cancel button visibility setting")
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }
                }

                DankToggle {
                    id: cancelToggle
                    checked: PluginService.loadPluginData("voxTypeOsd", "showCancelButton", true)
                    onToggled: isChecked => PluginService.savePluginData("voxTypeOsd", "showCancelButton", isChecked)
                }
            }
        }

        // 9. M3E Design (bottom of group)
        Rectangle {
            width: parent.width
            height: m3eRow.implicitHeight + Theme.spacingM * 2
            topLeftRadius: root.innerR
            topRightRadius: root.innerR
            bottomLeftRadius: root.outerR
            bottomRightRadius: root.outerR
            color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
            border.width: 1
            border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

            RowLayout {
                id: m3eRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Theme.spacingM
                spacing: Theme.spacingM

                Rectangle {
                    width: 32; height: 32; radius: 16
                    color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                    DIcon { anchors.centerIn: parent; name: "palette"; size: 18; color: Theme.primary }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    StyledText {
                        text: I18n.tr("M3E Design", "Material 3 Expressive OSD design toggle")
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Font.Medium
                        color: Theme.surfaceText
                    }
                    StyledText {
                        text: I18n.tr("Use Material 3 Expressive pill waveform container and squircle cancel button", "Description for M3E Design toggle")
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }
                }

                DankToggle {
                    id: m3eToggle
                    checked: PluginService.loadPluginData("voxTypeOsd", "m3eDesign", false)
                    onToggled: isChecked => PluginService.savePluginData("voxTypeOsd", "m3eDesign", isChecked)
                }
            }
        }
        }
    }

    // =========================================================================
    // VOXTYPE CORE SETTINGS (~/.config/voxtype/config.toml)
    // =========================================================================
    Column {
        width: parent.width
        spacing: Theme.spacingS

        RowLayout {
            width: parent.width
            spacing: Theme.spacingS

            DIcon {
                name: "tune"
                size: 16
                color: Theme.primary
            }
            StyledText {
                Layout.fillWidth: true
                text: I18n.tr("VoxType Core & Model", "Section header for VoxType core settings")
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.Bold
                color: Theme.surfaceText
            }
            StyledText {
                text: "~/.config/voxtype/config.toml"
                font.pixelSize: Theme.fontSizeSmall - 1
                color: Theme.surfaceVariantText
            }
        }

        Column {
            width: parent.width
            spacing: 2

            // 1. Engine (top of group)
            Rectangle {
                width: parent.width
                height: vtEngineCol.implicitHeight + Theme.spacingM * 2
                topLeftRadius: root.outerR
                topRightRadius: root.outerR
                bottomLeftRadius: root.innerR
                bottomRightRadius: root.innerR
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                border.width: 1
                border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                ColumnLayout {
                    id: vtEngineCol
                    anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Theme.spacingM
                    spacing: Theme.spacingS

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 32; height: 32; radius: 16
                            color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                            DIcon { anchors.centerIn: parent; name: "memory"; size: 18; color: Theme.primary }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            StyledText {
                                text: I18n.tr("Engine", "VoxType transcription engine")
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }
                            StyledText {
                                text: I18n.tr("Speech-to-text engine used by VoxType", "Description for VoxType engine")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    SegmentedSetting {
                        Layout.fillWidth: true
                        settingKey: "_vtEngineDummy"
                        defaultValue: root.vtEngine
                        value: root.vtEngine
                        options: [
                            { title: "Whisper", value: "whisper", icon: "graphic_eq" },
                            { title: "Parakeet", value: "parakeet", icon: "record_voice_over" },
                            { title: "OpenVINO", value: "openvino", icon: "developer_board" }
                        ]
                        onChanged: newVal => root.setVtConfig("", "engine", newVal)
                    }
                }
            }

            // 2. Whisper Model (> 3 options -> DDropdown)
            Rectangle {
                width: parent.width
                height: vtModelCol.implicitHeight + Theme.spacingM * 2
                radius: root.innerR
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                border.width: 1
                border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                ColumnLayout {
                    id: vtModelCol
                    anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Theme.spacingM
                    spacing: Theme.spacingS

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 32; height: 32; radius: 16
                            color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                            DIcon { anchors.centerIn: parent; name: "psychology"; size: 18; color: Theme.primary }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            StyledText {
                                text: I18n.tr("Whisper Model", "VoxType Whisper model selection")
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }
                            StyledText {
                                text: I18n.tr("Model size and accuracy (.en models are faster for English)", "Description for Whisper model")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    DDropdown {
                        Layout.fillWidth: true
                        compactMode: true
                        options: ["tiny.en", "tiny", "base.en", "base", "small.en", "small", "medium.en", "medium", "large-v3-turbo", "large-v3"]
                        currentValue: root.vtModel
                        onValueChanged: newVal => root.setVtConfig("whisper", "model", newVal)
                    }
                }
            }

            // 3. Language (> 3 options -> DDropdown)
            Rectangle {
                width: parent.width
                height: vtLangCol.implicitHeight + Theme.spacingM * 2
                radius: root.innerR
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                border.width: 1
                border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                ColumnLayout {
                    id: vtLangCol
                    anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Theme.spacingM
                    spacing: Theme.spacingS

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 32; height: 32; radius: 16
                            color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                            DIcon { anchors.centerIn: parent; name: "translate"; size: 18; color: Theme.primary }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            StyledText {
                                text: I18n.tr("Language", "VoxType transcription language")
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }
                            StyledText {
                                text: I18n.tr("Target language code or 'auto' for automatic detection", "Description for Whisper language")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    DDropdown {
                        Layout.fillWidth: true
                        compactMode: true
                        readonly property var langMap: ({
                            "en": "English",
                            "auto": "Auto-detect",
                            "es": "Spanish",
                            "fr": "French",
                            "de": "German",
                            "it": "Italian",
                            "pt": "Portuguese",
                            "ja": "Japanese",
                            "zh": "Chinese"
                        })
                        readonly property var langReverseMap: ({
                            "English": "en",
                            "Auto-detect": "auto",
                            "Spanish": "es",
                            "French": "fr",
                            "German": "de",
                            "Italian": "it",
                            "Portuguese": "pt",
                            "Japanese": "ja",
                            "Chinese": "zh"
                        })
                        options: ["English", "Auto-detect", "Spanish", "French", "German", "Italian", "Portuguese", "Japanese", "Chinese"]
                        currentValue: langMap[root.vtLanguage] || root.vtLanguage
                        onValueChanged: newVal => root.setVtConfig("whisper", "language", langReverseMap[newVal] || newVal)
                    }
                }
            }

            // 4. Whisper Backend (<= 3 options -> SegmentedSetting)
            Rectangle {
                width: parent.width
                height: vtBackendCol.implicitHeight + Theme.spacingM * 2
                radius: root.innerR
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                border.width: 1
                border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                ColumnLayout {
                    id: vtBackendCol
                    anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Theme.spacingM
                    spacing: Theme.spacingS

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 32; height: 32; radius: 16
                            color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15)
                            DIcon { anchors.centerIn: parent; name: "dns"; size: 18; color: Theme.primary }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            StyledText {
                                text: I18n.tr("Whisper Backend", "VoxType Whisper backend mode")
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }
                            StyledText {
                                text: I18n.tr("Run whisper.cpp locally or send audio to a remote API", "Description for Whisper backend")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    SegmentedSetting {
                        Layout.fillWidth: true
                        settingKey: "_vtBackendDummy"
                        defaultValue: root.vtBackend
                        value: root.vtBackend
                        options: [
                            { title: "Local", value: "local", icon: "computer" },
                            { title: "Remote", value: "remote", icon: "cloud" }
                        ]
                        onChanged: newVal => root.setVtConfig("whisper", "backend", newVal)
                    }
                }
            }

            // 5. Actions: Download Model & Restart Daemon (bottom of group)
            Rectangle {
                width: parent.width
                height: vtActionsCol.implicitHeight + Theme.spacingM * 2
                topLeftRadius: root.innerR
                topRightRadius: root.innerR
                bottomLeftRadius: root.outerR
                bottomRightRadius: root.outerR
                color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                border.width: 1
                border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                Column {
                    id: vtActionsCol
                    anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Theme.spacingM
                    spacing: Theme.spacingS

                    RowLayout {
                        width: parent.width
                        spacing: Theme.spacingS

                        StyledRect {
                            Layout.fillWidth: true
                            implicitHeight: 34
                            radius: root.innerR + 4
                            color: dlModArea.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer
                            opacity: (root.hasVoxtype && !root.isDownloadingModel) ? 1.0 : 0.5

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                DIcon { name: "cloud_download"; size: 15; color: Theme.surfaceText }
                                StyledText {
                                    text: root.isDownloadingModel ? I18n.tr("Downloading...", "Downloading model") : I18n.tr("Download Model", "Download selected VoxType model")
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceText
                                }
                            }

                            MouseArea {
                                id: dlModArea
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: root.hasVoxtype && !root.isDownloadingModel
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.downloadVtModel()
                            }
                        }

                        StyledRect {
                            Layout.fillWidth: true
                            implicitHeight: 34
                            radius: root.innerR + 4
                            color: rstArea.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer
                            opacity: root.hasVoxtype ? 1.0 : 0.5

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                DIcon { name: "restart_alt"; size: 15; color: Theme.surfaceText }
                                StyledText {
                                    text: I18n.tr("Restart Daemon", "Restart VoxType daemon")
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceText
                                }
                            }

                            MouseArea {
                                id: rstArea
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: root.hasVoxtype
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.restartVtDaemon()
                            }
                        }
                    }

                    StyledText {
                        width: parent.width
                        visible: root.vtStatusText !== ""
                        text: root.vtStatusText
                        font.pixelSize: Theme.fontSizeSmall - 1
                        color: Theme.surfaceVariantText
                        wrapMode: Text.Wrap
                    }
                }
            }
        }
    }


    // =========================================================================
    // REQUIREMENTS & INSTALLATION
    // =========================================================================
    StyledRect {
        width: parent.width
        implicitHeight: reqCol.implicitHeight + Theme.spacingM * 2
        radius: root.outerR
        color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.7)
        border.width: 1
        border.color: (root.hasVoxtype && root.hasAudioBridge) ? Theme.withAlpha(Theme.primary, 0.25) : Theme.withAlpha(Theme.error, 0.35)

        Column {
            id: reqCol
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                margins: Theme.spacingM
            }
            spacing: Theme.spacingS

            Item {
                width: parent.width
                height: 28

                RowLayout {
                    anchors.fill: parent
                    spacing: Theme.spacingS

                    DIcon {
                        name: (root.hasVoxtype && root.hasAudioBridge) ? "inventory_2" : "warning"
                        size: 16
                        color: (root.hasVoxtype && root.hasAudioBridge) ? Theme.primary : Theme.error
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: I18n.tr("Required packages & Backend", "Section header for VoxType requirements")
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Font.Bold
                        color: Theme.surfaceText
                    }

                    DIcon {
                        name: "expand_more"
                        size: 18
                        color: Theme.surfaceVariantText
                        rotation: root.reqExpanded ? 180 : 0
                        Behavior on rotation { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.reqExpanded = !root.reqExpanded;
                        if (root.reqExpanded) root.checkDependencies();
                    }
                }
            }

            Item {
                width: parent.width
                clip: true
                height: root.reqExpanded ? reqBodyCol.implicitHeight : 0
                opacity: root.reqExpanded ? 1.0 : 0.0
                visible: height > 0 || root.reqExpanded

                Behavior on height { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutQuad } }

                Column {
                    id: reqBodyCol
                    width: parent.width
                    spacing: Theme.spacingS

            // Dependency rows (segmented cards matching DMS-Proton_VPN)
            Column {
                width: parent.width
                spacing: 2

                Rectangle {
                    width: parent.width
                    height: vtDepRow.implicitHeight + Theme.spacingM * 2
                    topLeftRadius: root.outerR
                    topRightRadius: root.outerR
                    bottomLeftRadius: root.innerR
                    bottomRightRadius: root.innerR
                    color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                    border.width: 1
                    border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                    RowLayout {
                        id: vtDepRow
                        anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Theme.spacingM
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 32; height: 32; radius: 16
                            color: root.hasVoxtype ? Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15) : Qt.rgba(Theme.error.r, Theme.error.g, Theme.error.b, 0.15)
                            DIcon { anchors.centerIn: parent; name: root.hasVoxtype ? "check_circle" : "cancel"; size: 18; color: root.hasVoxtype ? Theme.primary : Theme.error }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            StyledText {
                                text: "voxtype (VoxType CLI & Daemon)"
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }
                            StyledText {
                                text: I18n.tr("Used for: Speech-to-text recording and transcription", "Description for voxtype dependency")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }
                        }

                        StyledText {
                            text: root.hasVoxtype ? I18n.tr("Installed", "Dependency installed") : I18n.tr("Missing", "Dependency missing")
                            font.pixelSize: Theme.fontSizeSmall
                            color: root.hasVoxtype ? Theme.primary : Theme.error
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: abDepRow.implicitHeight + Theme.spacingM * 2
                    radius: root.innerR
                    color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                    border.width: 1
                    border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                    RowLayout {
                        id: abDepRow
                        anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Theme.spacingM
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 32; height: 32; radius: 16
                            color: root.hasAudioBridge ? Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15) : Qt.rgba(Theme.error.r, Theme.error.g, Theme.error.b, 0.15)
                            DIcon { anchors.centerIn: parent; name: root.hasAudioBridge ? "check_circle" : "cancel"; size: 18; color: root.hasAudioBridge ? Theme.primary : Theme.error }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            StyledText {
                                text: "voxtype-audio-bridge (Audio Level Bridge)"
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }
                            StyledText {
                                text: I18n.tr("Used for: Live microphone waveform visualization", "Description for voxtype-audio-bridge dependency")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }
                        }

                        StyledText {
                            text: root.hasAudioBridge ? I18n.tr("Installed", "Dependency installed") : I18n.tr("Missing", "Dependency missing")
                            font.pixelSize: Theme.fontSizeSmall
                            color: root.hasAudioBridge ? Theme.primary : Theme.error
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: dmDepRow.implicitHeight + Theme.spacingM * 2
                    topLeftRadius: root.innerR
                    topRightRadius: root.innerR
                    bottomLeftRadius: root.outerR
                    bottomRightRadius: root.outerR
                    color: Theme.withAlpha(Theme.surfaceContainerHigh, 0.5)
                    border.width: 1
                    border.color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.10)

                    RowLayout {
                        id: dmDepRow
                        anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Theme.spacingM
                        spacing: Theme.spacingM

                        Rectangle {
                            width: 32; height: 32; radius: 16
                            color: root.isDaemonRunning ? Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.15) : Qt.rgba(Theme.error.r, Theme.error.g, Theme.error.b, 0.15)
                            DIcon { anchors.centerIn: parent; name: root.isDaemonRunning ? "play_circle" : "stop_circle"; size: 18; color: root.isDaemonRunning ? Theme.primary : Theme.error }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            StyledText {
                                text: "VoxType Daemon (voxtype.service)"
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Font.Medium
                                color: Theme.surfaceText
                            }
                            StyledText {
                                text: I18n.tr("Used for: Background speech-to-text service", "Description for VoxType daemon")
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.surfaceVariantText
                            }
                        }

                        StyledRect {
                            visible: !root.isDaemonRunning && root.hasVoxtype
                            implicitWidth: dmRstRow.implicitWidth + Theme.spacingS * 2
                            implicitHeight: 28
                            radius: root.innerR + 2
                            color: dmRstArea.containsMouse ? Theme.primaryHover : Theme.primary

                            RowLayout {
                                id: dmRstRow
                                anchors.centerIn: parent
                                spacing: 4
                                DIcon { name: "restart_alt"; size: 14; color: Theme.primaryText }
                                StyledText {
                                    text: I18n.tr("Restart", "Restart VoxType daemon")
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: Font.Medium
                                    color: Theme.primaryText
                                }
                            }

                            MouseArea {
                                id: dmRstArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.restartVtDaemon();
                                    root.checkDependencies();
                                }
                            }
                        }

                        StyledText {
                            text: root.isDaemonRunning ? I18n.tr("Running", "Daemon running") : I18n.tr("Stopped", "Daemon stopped")
                            font.pixelSize: Theme.fontSizeSmall
                            color: root.isDaemonRunning ? Theme.primary : Theme.error
                        }
                    }
                }
            }

            // Install & Links
            RowLayout {
                width: parent.width
                spacing: Theme.spacingS
                visible: !root.hasVoxtype || !root.hasAudioBridge

                StyledRect {
                    Layout.fillWidth: true
                    implicitHeight: 34
                    radius: root.innerR + 4
                    color: installArea.containsMouse ? Theme.primaryHover : Theme.primary
                    opacity: root.isInstalling ? 0.6 : 1.0

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 6
                        DIcon {
                            name: "download"
                            size: 16
                            color: Theme.primaryText
                        }
                        StyledText {
                            text: root.isInstalling ? I18n.tr("Installing...", "Installing VoxType") : I18n.tr("Download & Install VoxType", "Button to install VoxType")
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Font.Bold
                            color: Theme.primaryText
                        }
                    }

                    MouseArea {
                        id: installArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !root.isInstalling
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.runInstaller()
                    }
                }

                StyledRect {
                    implicitWidth: guideRow.implicitWidth + Theme.spacingM * 2
                    implicitHeight: 34
                    radius: root.innerR + 4
                    color: guideArea.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainer

                    RowLayout {
                        id: guideRow
                        anchors.centerIn: parent
                        spacing: 6
                        DIcon {
                            name: "open_in_new"
                            size: 15
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: I18n.tr("Install Guide", "Link to VoxType installation guide")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceText
                        }
                    }

                    MouseArea {
                        id: guideArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Qt.openUrlExternally("https://github.com/peteonrails/voxtype#installation")
                    }
                }
            }

            StyledText {
                width: parent.width
                visible: root.installStatusText !== ""
                text: root.installStatusText
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                wrapMode: Text.Wrap
            }

            StyledText {
                width: parent.width
                visible: !root.hasVoxtype || !root.hasAudioBridge
                text: I18n.tr("Arch: paru -S voxtype / yay -S voxtype  •  Other distros: cargo install voxtype  •  GitHub: github.com/peteonrails/voxtype", "Cross-distro installation instructions")
                font.pixelSize: Theme.fontSizeSmall - 1
                color: Theme.surfaceVariantText
                wrapMode: Text.Wrap
            }
                }
            }
        }
    }

}
