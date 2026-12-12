pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins
import qs.DCommon.Widgets

PluginComponent {
    id: root

    property var popoutService: null

    property string currentState: "stopped"
    property real audioPeak: 0
    property real waveformScrollProgress: 0
    property var waveformSamples: []
    property bool stateFileCheckComplete: false
    property bool stateFileAvailable: false
    property var osdScreen: null
    property int statusFailureCount: 0
    property bool statusFailureNotified: false
    property int audioBridgeRetryCount: 0
    property bool audioBridgeFailureNotified: false

    readonly property real waveformBarWidth: 3
    readonly property real waveformSlotSpacing: 5.5
    readonly property int waveformBarCount: Math.max(2, Math.floor(((root.isVertical ? waveformBars.height : waveformBars.width) - root.waveformBarWidth) / root.waveformSlotSpacing) + 1)
    readonly property int baseWaveformSampleInterval: 120
    readonly property int statusFailureThreshold: 3
    readonly property int audioBridgeMaxRetries: 5
    readonly property int audioBridgeBaseRetryInterval: 1000
    readonly property int audioBridgeMaxRetryInterval: 8000
    readonly property string waveformSpeed: root.pluginData?.waveformSpeed ?? "balanced"
    readonly property real waveformSpeedMultiplier: {
        switch (root.waveformSpeed) {
        case "slow":
            return 0.75
        case "fast":
            return 1.5
        default:
            return 1
        }
    }
    readonly property int waveformSampleInterval: Math.round(root.baseWaveformSampleInterval / root.waveformSpeedMultiplier)
    readonly property real waveformGain: {
        const value = Number(root.pluginData?.waveformSensitivity ?? 3)
        if (isNaN(value))
            return 5

        return Math.max(1, Math.min(10, value))
    }
    readonly property int osdWidth: {
        switch (root.pluginData?.osdWidth ?? "standard") {
        case "compact":
            return 300
        case "wide":
            return 440
        default:
            return 360
        }
    }
    readonly property real osdBottomMargin: {
        switch (root.pluginData?.bottomDistance ?? "standard") {
        case "close":
            return Theme.spacingXL * 2
        case "raised":
            return Theme.spacingXL * 5
        default:
            return Theme.spacingXL * 3
        }
    }
    readonly property bool showWhileTranscribing: root.pluginData?.showWhileTranscribing ?? true
    readonly property string osdPosition: root.pluginData?.osdPosition ?? "bottom_center"
    readonly property string osdOrientationSetting: root.pluginData?.osdOrientation ?? "auto"
    readonly property bool isVertical: osdOrientationSetting === "vertical" || (osdOrientationSetting === "auto" && (osdPosition === "center_left" || osdPosition === "center_right"))
    readonly property bool isCircleMode: (root.pluginData?.osdWidth ?? "standard") === "small"
    readonly property bool m3eDesign: root.pluginData?.m3eDesign ?? false
    readonly property bool showCancelButton: root.pluginData?.showCancelButton ?? true
    readonly property bool operationActive: root.currentState === "recording" || root.currentState === "transcribing"
    readonly property bool osdActive: root.currentState === "recording" || (root.currentState === "transcribing" && root.showWhileTranscribing)
    readonly property string statePath: {
        const runtimeDir = Quickshell.env("XDG_RUNTIME_DIR")
        if (runtimeDir)
            return runtimeDir + "/voxtype/state"

        const uid = Quickshell.env("UID")
        return "/run/user/" + (uid || "1000") + "/voxtype/state"
    }

    readonly property color statusColor: Theme.primary

    onWaveformBarCountChanged: root.resetWaveform()

    onCurrentStateChanged: {
        if (currentState === "recording") {
            root.osdScreen = CompositorService.getFocusedScreen()
            root.resetWaveform()
            root.resetAudioBridgeRetries()
            root.startAudioBridge()
            return
        }

        root.resetAudioBridgeRetries()
        if (audioBridgeProcess.running)
            audioBridgeProcess.running = false

        if (currentState === "transcribing") {
            if (!root.osdScreen)
                root.osdScreen = CompositorService.getFocusedScreen()
            root.audioPeak = 0
            return
        }

        root.resetWaveform()
    }

    function normalizeStatus(rawStatus) {
        const value = String(rawStatus).trim().toLowerCase()

        if (value.includes("recording") || value.includes("streaming"))
            return "recording"
        if (value.includes("transcribing"))
            return "transcribing"
        if (value.includes("idle") || value.includes("ready"))
            return "idle"

        return "stopped"
    }

    function updateStatus(rawStatus) {
        const output = String(rawStatus).trim()

        try {
            const status = JSON.parse(output)
            const nextState = root.normalizeStatus(status["class"] || status.alt || status.text)
            if (!root.stateFileAvailable || nextState === "stopped")
                root.currentState = nextState
        } catch (error) {
            const nextState = root.normalizeStatus(output)
            if (!root.stateFileAvailable || nextState === "stopped")
                root.currentState = nextState
        }
    }

    function processErrorDetails(errorOutput, standardOutput, exitCode) {
        const errorText = String(errorOutput).trim()
        if (errorText)
            return errorText

        const outputText = String(standardOutput).trim()
        if (outputText)
            return outputText

        if (exitCode === 0)
            return I18n.tr("The process stopped unexpectedly.", "Fallback details for a VoxType OSD process that stopped without an error message")

        return I18n.tr("The command exited with code %1.", "Fallback details for a failed VoxType OSD command").arg(exitCode)
    }

    function resetStatusFailures() {
        if (root.statusFailureNotified)
            ToastService.dismissCategory("voxtype-osd-status")
        root.statusFailureCount = 0
        root.statusFailureNotified = false
    }

    function handleStatusProcessExit(exitCode, standardOutput, errorOutput) {
        if (exitCode === 0) {
            root.resetStatusFailures()
            root.updateStatus(standardOutput)
            return
        }

        if (root.stateFileAvailable)
            return

        root.statusFailureCount++
        if (root.statusFailureCount === 1)
            console.warn("VoxType OSD: status command failed with exit code", exitCode)

        if (root.statusFailureCount < root.statusFailureThreshold || root.statusFailureNotified)
            return

        root.statusFailureNotified = true
        ToastService.showError(
            I18n.tr("Unable to read VoxType status", "VoxType OSD error shown after repeated status command failures"),
            root.processErrorDetails(errorOutput, standardOutput, exitCode),
            "",
            "voxtype-osd-status"
        )
    }

    function handleCancelProcessExit(exitCode, standardOutput, errorOutput) {
        if (exitCode !== 0) {
            console.warn("VoxType OSD: cancel command failed with exit code", exitCode)
            ToastService.showError(
                I18n.tr("Failed to cancel VoxType", "VoxType OSD error shown when cancellation fails"),
                root.processErrorDetails(errorOutput, standardOutput, exitCode),
                "",
                "voxtype-osd-cancel"
            )
        }

        delayedRefresh.restart()
    }

    function resetAudioBridgeRetries() {
        audioBridgeRestartTimer.stop()
        audioBridgeStableTimer.stop()
        root.audioBridgeRetryCount = 0
        if (root.audioBridgeFailureNotified)
            ToastService.dismissCategory("voxtype-osd-audio-bridge")
        root.audioBridgeFailureNotified = false
    }

    function startAudioBridge() {
        if (root.currentState !== "recording" || audioBridgeProcess.running)
            return

        audioBridgeProcess.errorOutput = ""
        audioBridgeProcess.running = true
    }

    function handleAudioBridgeExit(exitCode, errorOutput) {
        audioBridgeStableTimer.stop()
        root.audioPeak = 0

        if (root.currentState !== "recording")
            return

        if (root.audioBridgeRetryCount >= root.audioBridgeMaxRetries) {
            if (root.audioBridgeFailureNotified)
                return

            root.audioBridgeFailureNotified = true
            const reason = root.processErrorDetails(errorOutput, "", exitCode)
            const guidance = I18n.tr("The OSD will continue without live waveform input until the next recording.", "VoxType OSD guidance after the audio bridge exhausts its retries")
            console.error("VoxType OSD: audio bridge exhausted its retry limit")
            ToastService.showError(
                I18n.tr("VoxType waveform unavailable", "VoxType OSD error shown after repeated audio bridge failures"),
                reason + "\n\n" + guidance,
                "",
                "voxtype-osd-audio-bridge"
            )
            return
        }

        const retryDelay = Math.min(root.audioBridgeBaseRetryInterval * Math.pow(2, root.audioBridgeRetryCount), root.audioBridgeMaxRetryInterval)
        root.audioBridgeRetryCount++
        audioBridgeRestartTimer.interval = retryDelay
        console.warn("VoxType OSD: audio bridge exited with code", exitCode, "- retrying in", retryDelay, "ms")
        audioBridgeRestartTimer.restart()
    }

    function handleAudioBridgeLine(line) {
        const output = String(line).trim()
        if (!output)
            return

        try {
            const frame = JSON.parse(output)
            if (typeof frame.peak === "number") {
                root.audioPeak = Math.max(0, Math.min(1, frame.peak))
                return
            }

            if (frame.status === "disconnected")
                root.audioPeak = 0
        } catch (error) {
            root.audioPeak = 0
        }
    }

    function resetWaveform() {
        const samples = []
        for (let i = 0; i < root.waveformBarCount; i++)
            samples.push(0)
        root.waveformSamples = samples
        root.waveformScrollProgress = 0
        root.audioPeak = 0
    }

    function appendWaveformSample() {
        if (root.waveformSamples.length !== root.waveformBarCount)
            root.resetWaveform()

        const samples = root.waveformSamples.slice()
        const level = Math.min(1, root.audioPeak * root.waveformGain)
        samples.shift()
        samples.push(level)
        root.waveformSamples = samples
    }

    function refreshStatus() {
        if (statusProcess.running)
            return

        statusProcess.standardOutput = ""
        statusProcess.errorOutput = ""
        statusProcess.running = true
    }

    function cancelCurrentOperation() {
        if (!root.operationActive || cancelProcess.running)
            return

        cancelProcess.standardOutput = ""
        cancelProcess.errorOutput = ""
        cancelProcess.running = true
    }

    FileView {
        id: voxtypeStateFile
        path: root.statePath
        watchChanges: true
        printErrors: false

        onLoaded: {
            root.stateFileCheckComplete = true
            root.stateFileAvailable = true
            root.resetStatusFailures()
            root.currentState = root.normalizeStatus(text())
        }

        onLoadFailed: {
            const shouldRefresh = !root.stateFileCheckComplete || root.stateFileAvailable
            root.stateFileCheckComplete = true
            root.stateFileAvailable = false
            if (shouldRefresh)
                root.refreshStatus()
        }

        onFileChanged: reload()
    }

    Process {
        id: statusProcess

        property string standardOutput: ""
        property string errorOutput: ""

        command: ["voxtype", "status", "--format", "json", "--extended"]

        stdout: StdioCollector {
            onStreamFinished: statusProcess.standardOutput = text
        }

        stderr: StdioCollector {
            onStreamFinished: statusProcess.errorOutput = text
        }

        onExited: exitCode => root.handleStatusProcessExit(exitCode, statusProcess.standardOutput, statusProcess.errorOutput)
    }

    Process {
        id: cancelProcess

        property string standardOutput: ""
        property string errorOutput: ""

        command: ["voxtype", "record", "cancel"]

        stdout: StdioCollector {
            onStreamFinished: cancelProcess.standardOutput = text
        }

        stderr: StdioCollector {
            onStreamFinished: cancelProcess.errorOutput = text
        }

        onExited: exitCode => root.handleCancelProcessExit(exitCode, cancelProcess.standardOutput, cancelProcess.errorOutput)
    }

    Timer {
        interval: 500
        running: root.stateFileCheckComplete && !root.stateFileAvailable
        repeat: true
        onTriggered: root.refreshStatus()
    }

    Timer {
        id: delayedRefresh
        interval: 200
        repeat: false
        onTriggered: {
            if (root.stateFileAvailable) {
                voxtypeStateFile.reload()
                return
            }

            root.refreshStatus()
        }
    }

    Timer {
        interval: 5000
        running: root.stateFileCheckComplete && !root.stateFileAvailable
        repeat: true
        onTriggered: voxtypeStateFile.reload()
    }

    Process {
        id: audioBridgeProcess

        property string errorOutput: ""

        command: ["voxtype-audio-bridge"]

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => root.handleAudioBridgeLine(line)
        }

        stderr: StdioCollector {
            onStreamFinished: audioBridgeProcess.errorOutput = text
        }

        onStarted: audioBridgeStableTimer.restart()
        onExited: exitCode => root.handleAudioBridgeExit(exitCode, audioBridgeProcess.errorOutput)
    }

    Timer {
        id: audioBridgeRestartTimer
        interval: root.audioBridgeBaseRetryInterval
        repeat: false
        onTriggered: root.startAudioBridge()
    }

    Timer {
        id: audioBridgeStableTimer
        interval: 10000
        repeat: false
        onTriggered: {
            if (root.currentState !== "recording" || !audioBridgeProcess.running)
                return

            root.audioBridgeRetryCount = 0
            root.audioBridgeFailureNotified = false
        }
    }

    SequentialAnimation {
        running: root.currentState === "recording"
        loops: Animation.Infinite

        NumberAnimation {
            target: root
            property: "waveformScrollProgress"
            from: 0
            to: 1
            duration: root.waveformSampleInterval
            easing.type: Easing.Linear
        }

        ScriptAction {
            script: {
                root.appendWaveformSample()
                root.waveformScrollProgress = 0
            }
        }
    }

    component VoxTypeStatusIcon: Item {
        id: statusIconItem

        property real size: Theme.iconSize
        readonly property real ringStrokeWidth: Math.max(2, statusIconItem.size / 12)

        implicitWidth: statusIconItem.size
        implicitHeight: statusIconItem.size

        Shape {
            id: activeRing

            anchors.fill: parent
            visible: true
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: root.statusColor
                strokeWidth: statusIconItem.ringStrokeWidth
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap

                PathAngleArc {
                    centerX: activeRing.width / 2
                    centerY: activeRing.height / 2
                    radiusX: Math.max(1, (Math.min(activeRing.width, activeRing.height) - statusIconItem.ringStrokeWidth) / 2)
                    radiusY: radiusX
                    startAngle: -90
                    sweepAngle: root.currentState === "transcribing" ? 270 : 360
                }
            }

            RotationAnimator on rotation {
                from: 0
                to: 360
                duration: 1000
                loops: Animation.Infinite
                running: root.currentState === "transcribing"

                onRunningChanged: {
                    if (!running)
                        activeRing.rotation = 0
                }
            }
        }
    }

    PanelWindow {
        id: recordingOsd

        property bool isWindowVisible: false
        property bool isExpanded: false
        readonly property bool enableBlur: BlurService.enabled && (Theme.connectedSurfaceBlurEnabled !== false)

        screen: root.osdScreen || CompositorService.getFocusedScreen()
        visible: isWindowVisible
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore

        BackgroundEffect.blurRegion: (visible && enableBlur) ? osdBlurRegion : null

        Region {
            id: osdBlurRegion
            item: recordingCardPill
            radius: Math.min(recordingCard.width, recordingCard.height) / 2
        }

        Connections {
            target: root
            function onOsdActiveChanged() {
                if (root.osdActive) {
                    collapseAnim.stop()
                    recordingOsd.isWindowVisible = true
                    recordingCard.opacity = 1.0
                    recordingCard.scale = 1.0
                    expandTimer.restart()
                } else {
                    expandTimer.stop()
                    collapseAnim.restart()
                }
            }
        }

        Timer {
            id: expandTimer
            interval: root.isCircleMode ? 400 : 30
            onTriggered: recordingOsd.isExpanded = true
        }

        SequentialAnimation {
            id: collapseAnim
            PropertyAction { target: recordingOsd; property: "isExpanded"; value: false }
            PauseAnimation { duration: 240 }
            ParallelAnimation {
                NumberAnimation { target: recordingCard; property: "opacity"; to: 0.0; duration: 200; easing.type: Easing.InQuad }
                NumberAnimation { target: recordingCard; property: "scale"; to: 0.75; duration: 200; easing.type: Easing.InBack }
            }
            ScriptAction {
                script: {
                    recordingOsd.isWindowVisible = false
                    BackgroundEffect.blurRegion = null
                }
            }
        }

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        WlrLayershell.namespace: "dms:voxtype-osd"
        WlrLayershell.layer: LayerShell.fromEnv("DMS_OSD_LAYER", WlrLayer.Overlay, {
            "allow": ["top", "overlay"],
            "invalidLayer": WlrLayer.Overlay,
            "label": "VoxType OSD"
        })
        WlrLayershell.exclusiveZone: -1
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        mask: Region {
            item: root.isCircleMode ? recordingCard : cancelButton
        }

        Item {
            id: recordingCard

            HoverHandler {
                id: circleHover
                enabled: root.isCircleMode && root.showCancelButton
            }

            anchors.left: root.osdPosition.endsWith("_left") ? parent.left : undefined
            anchors.right: root.osdPosition.endsWith("_right") ? parent.right : undefined
            anchors.horizontalCenter: (root.osdPosition.endsWith("_center") || root.osdPosition === "center") ? parent.horizontalCenter : undefined
            anchors.top: root.osdPosition.startsWith("top_") ? parent.top : undefined
            anchors.bottom: root.osdPosition.startsWith("bottom_") ? parent.bottom : undefined
            anchors.verticalCenter: (root.osdPosition.startsWith("center_") || root.osdPosition === "center") ? parent.verticalCenter : undefined
            anchors.leftMargin: root.osdBottomMargin
            anchors.rightMargin: root.osdBottomMargin
            anchors.topMargin: root.osdBottomMargin
            anchors.bottomMargin: root.osdBottomMargin
            width: (recordingOsd.isExpanded && !root.isCircleMode && !root.isVertical) ? Math.min(root.osdWidth, parent.width - Theme.spacingL * 2) : 64
            height: (recordingOsd.isExpanded && !root.isCircleMode && root.isVertical) ? Math.min(root.osdWidth, parent.height - Theme.spacingL * 2) : 64
            opacity: 0.0
            scale: 0.8
            clip: true

            Behavior on width {
                NumberAnimation { duration: 320; easing.type: Easing.OutBack; easing.overshoot: 1.15 }
            }
            Behavior on height {
                NumberAnimation { duration: 320; easing.type: Easing.OutBack; easing.overshoot: 1.15 }
            }
            Behavior on opacity {
                NumberAnimation { duration: 200 }
            }
            Behavior on scale {
                NumberAnimation { duration: 200 }
            }

            StyledRect {
                id: recordingCardPill
                anchors.fill: parent
                radius: Math.min(recordingCard.width, recordingCard.height) / 2
                color: Theme.withAlpha(Theme.readableSurface, recordingOsd.enableBlur ? 0.82 : 0.96)
                border.width: 1
                border.color: Theme.outlineMedium

                Grid {
                    anchors.fill: parent
                    anchors.margins: root.isCircleMode ? 10 : (root.isVertical ? 14 : Theme.spacingM)
                    spacing: root.isCircleMode ? 0 : Theme.spacingM
                    columns: root.isVertical ? 1 : 3
                    rows: root.isVertical ? 3 : 1

                    Rectangle {
                        width: root.isCircleMode ? 44 : 36
                        height: root.isCircleMode ? 44 : 36
                        radius: width / 2
                        color: root.m3eDesign ? Theme.withAlpha(Theme.primary, 0.18) : Theme.primaryHover
                        border.width: root.m3eDesign ? 1 : 0
                        border.color: root.m3eDesign ? Theme.withAlpha(Theme.primary, 0.35) : "transparent"
                        visible: !root.isCircleMode || !recordingOsd.isExpanded || root.currentState === "transcribing"
                        opacity: (root.isCircleMode && recordingOsd.isExpanded && root.currentState !== "transcribing") ? 0.0 : 1.0
                        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutQuad } }

                        VoxTypeStatusIcon {
                            anchors.centerIn: parent
                            size: Theme.iconSizeSmall
                            opacity: root.currentState !== "transcribing" ? 1.0 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutQuad } }
                        }

                        DLoadingIndicator {
                            anchors.centerIn: parent
                            size: 32
                            color: Theme.primary
                            running: root.currentState === "transcribing"
                            opacity: root.currentState === "transcribing" ? 1.0 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutQuad } }
                        }
                    }

                    Rectangle {
                        id: waveformBars

                        width: root.isCircleMode ? 44 : (root.isVertical ? 36 : (parent.width - 36 - (root.showCancelButton ? 36 : 0) - parent.spacing * (root.showCancelButton ? 2 : 1)))
                        height: root.isCircleMode ? 44 : (root.isVertical ? (parent.height - 36 - (root.showCancelButton ? 36 : 0) - parent.spacing * (root.showCancelButton ? 2 : 1)) : 36)
                        radius: root.isCircleMode ? 22 : (root.m3eDesign ? Math.min(width, height) / 2 : 0)
                        color: root.isCircleMode ? Theme.withAlpha(Theme.primary, 0.12) : (root.m3eDesign ? Theme.withAlpha(Theme.primary, 0.08) : "transparent")
                        border.width: (root.isCircleMode || root.m3eDesign) ? 1 : 0
                        border.color: root.isCircleMode ? Theme.withAlpha(Theme.primary, 0.25) : (root.m3eDesign ? Theme.withAlpha(Theme.outline, 0.25) : "transparent")
                        clip: true
                        visible: !root.isCircleMode || (recordingOsd.isExpanded && root.currentState !== "transcribing" && !circleHover.hovered)
                        opacity: (recordingOsd.isExpanded && (!root.isCircleMode || (root.currentState !== "transcribing" && !circleHover.hovered))) ? 1.0 : 0.0
                        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutQuad } }

                        Repeater {
                            model: root.waveformBarCount

                            Rectangle {
                                id: waveformBar

                                required property int index
                                readonly property real level: waveformBar.index < root.waveformSamples.length ? root.waveformSamples[waveformBar.index] : 0

                                x: root.isVertical ? (waveformBars.width - waveformBar.width) / 2 : (waveformBars.width - waveformBar.width - (root.waveformBarCount - 1 - waveformBar.index + root.waveformScrollProgress) * root.waveformSlotSpacing)
                                y: root.isVertical ? (waveformBars.height - waveformBar.height - (root.waveformBarCount - 1 - waveformBar.index + root.waveformScrollProgress) * root.waveformSlotSpacing) : (waveformBars.height - waveformBar.height) / 2
                                readonly property real maxBarSpan: {
                                    const span = root.isVertical ? waveformBars.width - 4 : waveformBars.height - 4
                                    if (root.isCircleMode) {
                                        const r = waveformBars.width / 2 - 4
                                        const dx = Math.abs((waveformBar.x + waveformBar.width / 2) - waveformBars.width / 2)
                                        return Math.max(4, 2 * Math.sqrt(Math.max(0, r * r - dx * dx)))
                                    }
                                    if (root.m3eDesign) {
                                        const r = Math.min(waveformBars.width, waveformBars.height) / 2 - 3
                                        const pos = root.isVertical ? (waveformBar.y + waveformBar.height / 2) : (waveformBar.x + waveformBar.width / 2)
                                        const total = root.isVertical ? waveformBars.height : waveformBars.width
                                        const distFromEdge = Math.min(pos, total - pos)
                                        if (distFromEdge < r) {
                                            const d = r - distFromEdge
                                            return Math.max(4, 2 * Math.sqrt(Math.max(0, r * r - d * d)))
                                        }
                                    }
                                    return span
                                }
                                width: root.isVertical ? Math.max(4, waveformBar.level * maxBarSpan) : root.waveformBarWidth
                                height: root.isVertical ? root.waveformBarWidth : Math.max(4, waveformBar.level * maxBarSpan)
                                radius: root.waveformBarWidth / 2
                                color: {
                                    if (!root.m3eDesign) return Theme.primary
                                    const seq = [Theme.primary, Theme.secondary, Theme.tertiary]
                                    return Qt.lighter(seq[waveformBar.index % 3], 1.15)
                                }
                            }
                        }
                    }

                    Rectangle {
                        id: cancelButton

                        visible: root.showCancelButton && (!root.isCircleMode || circleHover.hovered)
                        width: root.showCancelButton ? (root.isCircleMode ? 44 : 36) : 0
                        height: root.showCancelButton ? (root.isCircleMode ? 44 : 36) : 0
                        radius: cancelArea.pressed ? 10 : (root.isCircleMode ? 22 : 18)
                        Behavior on radius { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        clip: true
                        color: cancelArea.containsMouse ? Theme.errorHover : (root.m3eDesign ? Theme.withAlpha(Theme.error, 0.18) : Theme.withAlpha(Theme.error, 0.14))
                        border.width: root.m3eDesign ? 1 : 0
                        border.color: root.m3eDesign ? Theme.withAlpha(Theme.error, 0.35) : "transparent"
                        opacity: (recordingOsd.isExpanded && (!root.isCircleMode || circleHover.hovered)) ? (cancelProcess.running ? 0.5 : 1) : 0.0
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutQuad } }

                        DRipple {
                            id: cancelRipple
                            anchors.fill: parent
                            anchors.margins: cancelButton.border.width
                            rippleColor: Theme.error
                        }

                        DIcon {
                            anchors.centerIn: parent
                            name: "close"
                            size: Theme.iconSizeSmall
                            color: cancelArea.containsMouse ? Theme.error : Theme.surfaceText
                        }

                        MouseArea {
                            id: cancelArea

                            anchors.fill: parent
                            enabled: root.osdActive && !cancelProcess.running
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onPressed: mouse => cancelRipple.trigger(mouse.x, mouse.y)
                            onClicked: root.cancelCurrentOperation()
                        }

                        Behavior on opacity {
                            NumberAnimation {
                                duration: Theme.shortDuration
                                easing.type: Theme.standardEasing
                            }
                        }
                    }
                }
            }

            Behavior on opacity {
                NumberAnimation {
                    duration: Theme.mediumDuration
                    easing.type: Theme.standardEasing
                }
            }

            Behavior on scale {
                NumberAnimation {
                    duration: Theme.mediumDuration
                    easing.type: Theme.emphasizedEasing
                }
            }
        }
    }

    Component.onCompleted: {
        root.osdScreen = CompositorService.getFocusedScreen()
        root.resetWaveform()
    }
}
