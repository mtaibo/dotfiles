// The wallpaper picker (`wallpaper pick`, SUPER+Shift+W): a full-screen,
// 144 Hz-friendly Quickshell carousel with a floating glass category bar.
// Categories, ordered titles and paths arrive synchronously through the
// WALLPAPER_MANIFEST_JSON env var built by modules/wallpapers.nix.
import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects

PanelWindow {
    id: main

    readonly property real ui: Screen.height / 1080
    readonly property real cardWidth: Math.round(256 * ui)
    readonly property real cardHeight: Math.round(420 * ui)
    readonly property real slotWidth: Math.round(274 * ui)
    readonly property real cardRadius: Math.round(14 * ui)
    readonly property real edgeScale: 0.44
    readonly property real edgeSpacing: 215
    readonly property real falloffRadius: (Screen.width * 0.5)

    readonly property string wallpaperDir: Quickshell.env("WALLPAPER_DIR") ?? ""
    readonly property string thumbsDir: Quickshell.env("WALLPAPER_THUMBS") ?? ""
    readonly property string currentName: Quickshell.env("WALLPAPER_CURRENT") ?? ""
    readonly property string lang: (Quickshell.env("WALLPAPER_LANG") ?? "es") === "en" ? "en" : "es"
    readonly property color accentColor: Quickshell.env("WALLPAPER_ACCENT") || "#6aa9f2"
    readonly property color surfaceColor: Quickshell.env("WALLPAPER_SURFACE") || "#1c1c1e"
    readonly property string uiFont: Quickshell.env("WALLPAPER_FONT") || "Inter"

    property var allItems: []
    property var categories: []
    property string activeGroup: "all"
    property var filteredItems: []
    property bool openVisible: false

    implicitHeight: Screen.height
    implicitWidth: Screen.width
    color: "transparent"
    aboveWindows: true
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "wallpaper-picker"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    function groupLabel(cat) {
        return lang === "en" ? cat.en : cat.es
    }

    function activeGroupIndex() {
        for (let i = 0; i < categories.length; i++) {
            if (categories[i].id === activeGroup) return i
        }
        return 0
    }

    function selectGroup(groupId, focusFile) {
        if (!groupId) return
        activeGroup = groupId
        const next = groupId === "all"
            ? allItems.slice()
            : allItems.filter(it => it.group === groupId)
        list.animEnabled = false
        filteredItems = next

        let targetIdx = 0
        const wanted = focusFile !== undefined ? focusFile : currentName
        if (wanted) {
            const idx = next.findIndex(it => it.file === wanted)
            if (idx >= 0) targetIdx = idx
        }
        list.selectedIndex = targetIdx
        list.contentX = list.centerX(targetIdx)
        Qt.callLater(() => { list.animEnabled = true })
    }

    function stepGroup(delta) {
        if (categories.length <= 1) return
        const idx = (activeGroupIndex() + delta + categories.length) % categories.length
        selectGroup(categories[idx].id)
    }

    Component.onCompleted: {
        let parsed = { groups: [], items: [] }
        try {
            const raw = Quickshell.env("WALLPAPER_MANIFEST_JSON")
            if (raw) parsed = JSON.parse(raw)
        } catch (e) {
            console.error("Failed to parse WALLPAPER_MANIFEST_JSON:", e)
        }

        allItems = parsed.items || []
        const counts = {}
        for (let i = 0; i < allItems.length; i++) {
            const g = allItems[i].group
            counts[g] = (counts[g] || 0) + 1
        }

        const cats = []
        const groups = parsed.groups || []
        for (let i = 0; i < groups.length; i++) {
            const g = groups[i]
            const c = counts[g.id] || 0
            if (c > 0) cats.push({ id: g.id, es: g.es, en: g.en, count: c })
        }
        cats.push({ id: "all", es: "Todos", en: "All", count: allItems.length })
        categories = cats

        // Open directly in the active wallpaper's category so themed sets
        // (e.g. Hollow Knight) stay out of the way until selected.
        const currentItem = allItems.find(it => it.file === currentName)
        const startGroup = currentItem ? currentItem.group : (cats.length > 0 ? cats[0].id : "all")
        selectGroup(startGroup, currentName)

        Qt.callLater(() => {
            openVisible = true
            list.forceActiveFocus()
        })
    }

    // Subtle full-screen scrim so floating cards and glass pills stay readable
    // over bright wallpapers too.
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.30)
        opacity: main.openVisible ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    }

    // Backdrop: click outside closes; drag or wheel anywhere scrolls the carousel.
    MouseArea {
        anchors.fill: parent
        onPressed: function(mouse) { list.dragStart(mouse.x) }
        onPositionChanged: function(mouse) { list.dragMove(mouse.x) }
        onReleased: list.dragEnd()
        onClicked: if (!list.dragged) Qt.quit()
        onWheel: function(wheel) { list.handleWheel(wheel) }
    }

    // Main content fades and settles in smoothly on open.
    Item {
        id: stage
        anchors.fill: parent
        opacity: main.openVisible ? 1 : 0
        scale: main.openVisible ? 1.0 : 0.975
        Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }

        // Floating glass category bar above the carousel.
        Rectangle {
            id: categoryBar
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: list.top
            anchors.bottomMargin: Math.round(28 * main.ui)
            height: Math.round(44 * main.ui)
            width: categoryRow.implicitWidth + Math.round(12 * main.ui)
            radius: height / 2
            color: Qt.rgba(main.surfaceColor.r, main.surfaceColor.g, main.surfaceColor.b, 0.82)
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.14)
            z: 200

            RectangularShadow {
                anchors.fill: parent
                offset: Qt.vector2d(0, 6 * main.ui)
                blur: 20 * main.ui
                spread: 0
                radius: parent.radius
                color: Qt.rgba(0, 0, 0, 0.35)
                cached: true
            }

            // Swallow clicks on the bar itself so they don't close the picker.
            MouseArea {
                anchors.fill: parent
                onWheel: function(wheel) {
                    if (wheel.angleDelta.y > 0 || wheel.angleDelta.x > 0) main.stepGroup(-1)
                    else if (wheel.angleDelta.y < 0 || wheel.angleDelta.x < 0) main.stepGroup(1)
                    wheel.accepted = true
                }
            }

            Row {
                id: categoryRow
                anchors.centerIn: parent
                spacing: Math.round(4 * main.ui)

                Repeater {
                    model: main.categories
                    delegate: Rectangle {
                        id: pill
                        required property var modelData
                        required property int index

                        readonly property bool active: modelData.id === main.activeGroup

                        height: Math.round(32 * main.ui)
                        width: pillContent.implicitWidth + Math.round(24 * main.ui)
                        radius: height / 2
                        color: active
                            ? main.accentColor
                            : (pillMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.10) : "transparent")
                        Behavior on color { ColorAnimation { duration: 130; easing.type: Easing.OutCubic } }

                        Row {
                            id: pillContent
                            anchors.centerIn: parent
                            spacing: Math.round(6 * main.ui)

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: main.groupLabel(pill.modelData)
                                font.family: main.uiFont
                                font.pixelSize: Math.round(13 * main.ui)
                                font.weight: pill.active ? Font.DemiBold : Font.Medium
                                color: pill.active ? "#161618" : Qt.rgba(0.92, 0.92, 0.95, 0.90)
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: pill.modelData.count
                                font.family: main.uiFont
                                font.pixelSize: Math.round(11 * main.ui)
                                font.weight: Font.Medium
                                color: pill.active ? Qt.rgba(0.09, 0.09, 0.10, 0.72) : Qt.rgba(0.70, 0.70, 0.74, 0.75)
                            }
                        }

                        MouseArea {
                            id: pillMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: main.selectGroup(pill.modelData.id)
                        }
                    }
                }
            }
        }

        ListView {
            id: list
            width: parent.width
            height: main.cardHeight + Math.round(90 * main.ui)
            anchors.centerIn: parent
            focus: true
            model: main.filteredItems
            orientation: ListView.Horizontal
            clip: false
            // Keep thumbnails warm in memory so back-and-forth scrolling never
            // recreates delegates or stalls frames.
            cacheBuffer: Math.round(Screen.width * 3)
            boundsBehavior: Flickable.StopAtBounds
            interactive: false

            onWidthChanged: {
                if (width <= 0 || count <= 0) return
                const prev = animEnabled
                animEnabled = false
                contentX = centerX(selectedIndex)
                Qt.callLater(() => { animEnabled = prev })
            }

            property int selectedIndex: 0
            property bool animEnabled: false
            property bool dragging: false
            property bool dragged: false
            property real dragStartX: 0
            property real dragStartContentX: 0
            property real lastDragX: 0
            property double lastDragTime: 0
            property real dragVelocity: 0
            property real wheelAccum: 0

            readonly property real viewportCenterX: width / 2
            readonly property real sideMargin: Math.max(0, viewportCenterX - main.slotWidth / 2)

            leftMargin: sideMargin
            rightMargin: sideMargin

            // Shared rounded mask rendered once on the GPU and reused by every
            // fixed-size card texture (no per-frame FBO reallocation).
            Rectangle {
                id: sharedCardMask
                width: main.cardWidth
                height: main.cardHeight
                radius: main.cardRadius
                color: "white"
                visible: false
                layer.enabled: true
                layer.textureSize: Qt.size(Math.round(width), Math.round(height))
            }

            function clampIndex(i) {
                if (count <= 0) return 0
                return Math.max(0, Math.min(i, count - 1))
            }

            function centerX(i) {
                return i * main.slotWidth - sideMargin
            }

            function indexForContentX(cx) {
                return clampIndex(Math.round((cx + sideMargin) / main.slotWidth))
            }

            function selectIndex(i) {
                if (count <= 0) return
                animEnabled = true
                selectedIndex = clampIndex(i)
                contentX = centerX(selectedIndex)
            }

            function moveSelection(delta) {
                selectIndex(selectedIndex + delta)
            }

            function activateIndex(i) {
                if (i < 0 || i >= main.filteredItems.length) return
                const item = main.filteredItems[i]
                Quickshell.execDetached(["wallpaper", "set", main.wallpaperDir + "/" + item.file])
                Qt.quit()
            }

            function activateCurrent() {
                activateIndex(selectedIndex)
            }

            // Continuous 1:1 drag with gentle edge resistance and momentum snap.
            function dragStart(globalX) {
                snapTimer.stop()
                animEnabled = false
                dragging = true
                dragged = false
                dragStartX = globalX
                dragStartContentX = contentX
                lastDragX = globalX
                lastDragTime = Date.now()
                dragVelocity = 0
            }

            function dragMove(globalX) {
                if (!dragging) return
                const dx = globalX - dragStartX
                if (!dragged && Math.abs(dx) < 8 * main.ui) return
                dragged = true

                const now = Date.now()
                const dt = Math.max(1, now - lastDragTime)
                const v = (globalX - lastDragX) / dt
                dragVelocity = dragVelocity * 0.45 + v * 0.55
                lastDragX = globalX
                lastDragTime = now

                let target = dragStartContentX - dx
                const minX = centerX(0)
                const maxX = centerX(Math.max(0, count - 1))
                if (target < minX) target = minX + (target - minX) * 0.25
                else if (target > maxX) target = maxX + (target - maxX) * 0.25

                contentX = target
                selectedIndex = indexForContentX(target)
            }

            function dragEnd() {
                if (!dragging) return
                dragging = false
                if (!dragged) return

                // Apply brief momentum if the pointer was flicked, then snap cleanly.
                const stale = (Date.now() - lastDragTime) > 90
                const v = stale ? 0 : dragVelocity
                const projected = contentX - v * 150
                selectIndex(indexForContentX(projected))
            }

            // Supports both smooth touchpad pixelDelta and notched mouse wheels.
            function handleWheel(wheel) {
                if (count <= 0) return
                const px = wheel.pixelDelta.x !== 0 ? wheel.pixelDelta.x : wheel.pixelDelta.y
                if (px !== 0) {
                    animEnabled = false
                    const minX = centerX(0)
                    const maxX = centerX(Math.max(0, count - 1))
                    contentX = Math.max(minX, Math.min(maxX, contentX - px * 1.15))
                    selectedIndex = indexForContentX(contentX)
                    snapTimer.restart()
                    return
                }

                wheelAccum += wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : -wheel.angleDelta.x
                wheelResetTimer.restart()
                const steps = Math.trunc(wheelAccum / 120)
                if (steps === 0) return
                wheelAccum -= steps * 120
                moveSelection(-steps)
            }

            Timer {
                id: snapTimer
                interval: 110
                onTriggered: list.selectIndex(list.selectedIndex)
            }

            Timer {
                id: wheelResetTimer
                interval: 250
                onTriggered: list.wheelAccum = 0
            }

            Behavior on contentX {
                enabled: list.animEnabled && !list.dragging
                NumberAnimation {
                    duration: 210
                    easing.type: Easing.OutCubic
                }
            }

            delegate: Item {
                id: delegateItem
                required property var modelData
                required property int index

                width: main.slotWidth
                height: list.height

                readonly property bool isSelected: index === list.selectedIndex
                readonly property bool isCurrent: modelData.file === main.currentName
                readonly property real baseCenterX: x - list.contentX + width / 2
                readonly property real fraction: Math.min(1, Math.abs(baseCenterX - list.viewportCenterX) / main.falloffRadius)
                readonly property real edgeOffset: {
                    const amount = main.edgeSpacing * main.ui * Math.pow(fraction, 2.2)
                    return baseCenterX < list.viewportCenterX ? amount : -amount
                }
                readonly property real scaleFactor: {
                    const t = 1 - fraction * fraction * (3 - 2 * fraction)
                    return main.edgeScale + (1.0 - main.edgeScale) * t
                }

                // Centered tile always renders in front of neighbouring tiles.
                z: 100 - Math.round(fraction * 100)

                // Fixed-size card transformed purely by GPU scale + translation:
                // zero FBO reallocations and zero Gaussian blur passes per frame.
                Item {
                    id: card
                    width: main.cardWidth
                    height: main.cardHeight
                    anchors.verticalCenter: parent.verticalCenter
                    x: (parent.width - width) / 2 + delegateItem.edgeOffset

                    property real hoverBoost: (cardMouse.containsMouse && !delegateItem.isSelected && !list.dragging) ? 1.035 : 1.0
                    Behavior on hoverBoost { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                    transformOrigin: Item.Center
                    scale: delegateItem.scaleFactor * hoverBoost
                    opacity: 0.45 + 0.55 * (1 - delegateItem.fraction * delegateItem.fraction)

                    RectangularShadow {
                        anchors.fill: parent
                        offset: Qt.vector2d(0, 12 * main.ui)
                        blur: 30 * main.ui
                        spread: 0
                        radius: main.cardRadius
                        color: Qt.rgba(0, 0, 0, delegateItem.isSelected ? 0.55 : 0.36)
                        cached: true
                    }

                    // Placeholder dark glass card while thumbnail decodes asynchronously.
                    Rectangle {
                        anchors.fill: parent
                        radius: main.cardRadius
                        color: main.surfaceColor
                    }

                    Image {
                        id: thumb
                        anchors.fill: parent
                        source: "file://" + main.thumbsDir + "/" + delegateItem.modelData.thumb
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        smooth: true
                        mipmap: true
                        layer.enabled: true
                        layer.textureSize: Qt.size(Math.round(main.cardWidth), Math.round(main.cardHeight))
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: sharedCardMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                        }
                    }

                    // Subtle glass edge; centered card takes the wallpaper's accent.
                    Rectangle {
                        anchors.fill: parent
                        radius: main.cardRadius
                        color: "transparent"
                        border.width: delegateItem.isSelected ? Math.max(2, Math.round(2 * main.ui)) : 1
                        border.color: delegateItem.isSelected
                            ? Qt.rgba(main.accentColor.r, main.accentColor.g, main.accentColor.b, 0.85)
                            : (cardMouse.containsMouse
                                ? Qt.rgba(1, 1, 1, 0.34)
                                : Qt.rgba(1, 1, 1, 0.14))
                        Behavior on border.color { ColorAnimation { duration: 130 } }
                    }

                    // Active wallpaper indicator pill in the top-right corner.
                    Rectangle {
                        visible: delegateItem.isCurrent
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: Math.round(12 * main.ui)
                        height: Math.round(24 * main.ui)
                        width: activeRow.implicitWidth + Math.round(16 * main.ui)
                        radius: height / 2
                        color: Qt.rgba(main.surfaceColor.r, main.surfaceColor.g, main.surfaceColor.b, 0.78)
                        border.width: 1
                        border.color: Qt.rgba(1, 1, 1, 0.16)

                        Row {
                            id: activeRow
                            anchors.centerIn: parent
                            spacing: Math.round(6 * main.ui)

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.round(7 * main.ui)
                                height: width
                                radius: width / 2
                                color: main.accentColor
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: main.lang === "en" ? "Active" : "Actual"
                                font.family: main.uiFont
                                font.pixelSize: Math.round(11 * main.ui)
                                font.weight: Font.Medium
                                color: Qt.rgba(0.94, 0.94, 0.96, 0.92)
                            }
                        }
                    }

                    MouseArea {
                        id: cardMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: list.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                        onPressed: function(mouse) {
                            list.dragStart(mapToItem(null, mouse.x, mouse.y).x)
                        }
                        onPositionChanged: function(mouse) {
                            if (pressed) list.dragMove(mapToItem(null, mouse.x, mouse.y).x)
                        }
                        onReleased: list.dragEnd()
                        onClicked: {
                            if (list.dragged) return
                            if (delegateItem.isSelected) list.activateCurrent()
                            else list.selectIndex(delegateItem.index)
                        }
                        onDoubleClicked: {
                            if (!list.dragged) list.activateIndex(delegateItem.index)
                        }
                        onWheel: function(wheel) {
                            list.handleWheel(wheel)
                            wheel.accepted = true
                        }
                    }
                }
            }

            Keys.onPressed: function(event) {
                switch (event.key) {
                case Qt.Key_Left:
                case Qt.Key_A:
                case Qt.Key_H:
                    moveSelection(-1)
                    break
                case Qt.Key_Right:
                case Qt.Key_D:
                case Qt.Key_L:
                    moveSelection(1)
                    break
                case Qt.Key_Up:
                case Qt.Key_Backtab:
                    main.stepGroup(-1)
                    break
                case Qt.Key_Down:
                case Qt.Key_Tab:
                    main.stepGroup(event.modifiers & Qt.ShiftModifier ? -1 : 1)
                    break
                case Qt.Key_Home:
                    selectIndex(0)
                    break
                case Qt.Key_End:
                    selectIndex(count - 1)
                    break
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Space:
                    if (count > 0) activateCurrent()
                    break
                case Qt.Key_W:
                case Qt.Key_Q:
                case Qt.Key_Escape:
                    Qt.quit()
                    break
                default:
                    if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                        const idx = event.key - Qt.Key_1
                        if (idx < main.categories.length) {
                            main.selectGroup(main.categories[idx].id)
                            break
                        }
                    }
                    return
                }
                event.accepted = true
            }
        }

        // Bottom caption: focused wallpaper title, counter and subtle hints.
        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: list.bottom
            anchors.topMargin: Math.round(14 * main.ui)
            spacing: Math.round(10 * main.ui)

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: main.filteredItems.length > 0
                height: Math.round(36 * main.ui)
                width: titleRow.implicitWidth + Math.round(28 * main.ui)
                radius: height / 2
                color: Qt.rgba(main.surfaceColor.r, main.surfaceColor.g, main.surfaceColor.b, 0.78)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.14)

                Row {
                    id: titleRow
                    anchors.centerIn: parent
                    spacing: Math.round(10 * main.ui)

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            const it = main.filteredItems[list.selectedIndex]
                            return it ? it.title : ""
                        }
                        font.family: main.uiFont
                        font.pixelSize: Math.round(14 * main.ui)
                        font.weight: Font.DemiBold
                        color: "#f2f2f7"
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: (list.selectedIndex + 1) + " / " + main.filteredItems.length
                        font.family: main.uiFont
                        font.pixelSize: Math.round(12 * main.ui)
                        font.weight: Font.Medium
                        color: Qt.rgba(0.68, 0.68, 0.72, 0.85)
                    }
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: main.lang === "en"
                    ? "← → navigate  ·  ↑ ↓ category  ·  Click / Enter apply  ·  Esc close"
                    : "← → navegar  ·  ↑ ↓ categoría  ·  Clic / Enter aplicar  ·  Esc cerrar"
                font.family: main.uiFont
                font.pixelSize: Math.round(11 * main.ui)
                color: Qt.rgba(0.90, 0.90, 0.94, 0.58)
            }
        }
    }
}
