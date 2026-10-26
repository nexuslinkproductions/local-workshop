import QtQuick

// QuestsTransition.qml - the quest seam, one shader per transition.
//
// Two card states in, one composited frame out. The shaders come from
// gl-transitions (MIT) and are ported by tools/gltr-build.py, not by hand:
// each file's body keeps its own contract, `vec4 transition(vec2 uv)` over
// getFromColor / getToColor / progress, and the generator adds the Qt wrapper.
// Adding a transition is one vendored .glsl plus one line in the generator.
//
// Contract, in words the widget can test:
//   progress 0 -> every pixel shows oldItem (getFromColor)
//   progress 1 -> every pixel shows newItem (getToColor)
// That is not a promise this file makes, it is a property of the shader bodies
// and it is measured on every shipped one: frames5.py renders each body at
// p = 0 and p = 1 in a real GL context and asserts the frame equals the layer
// bit for bit. This item only wires the two textures and the one float.
//
// The r4 square dissolve is still selectable as "Pixels". Its pack reads more
// uniforms than the ported ones (seed, cols, rows, size, slide), so this file
// declares the union: Qt fills the uniforms a pack declares and ignores the
// rest, which is why one ShaderEffect can serve both shapes without a switch.
//
// Cost at rest is zero: the effect is hidden and the new card draws itself.
Item {
    id: root

    // ---- in -------------------------------------------------------------
    property Item oldItem: null
    property Item newItem: null
    property string transition: "DirectionalEased"
    // 0 at the first frame of the seam, 1 at the last. Eased by the caller.
    property real progress: 1
    // True only while the seam runs. Drives visibility and the live grab.
    property bool running: false

    // ---- the r4 square dissolve's own uniforms --------------------------
    property real seed: 7
    readonly property int cellCols: 52
    readonly property int cellRows: 19
    readonly property real cellPx: 8
    property real slideOld: 0
    property real slideNew: 0

    // ---- shader resolution ----------------------------------------------
    // A name with no pack would silently draw nothing, so the file for a name
    // is derived in one place and tst_quests_transition asserts every
    // selectable name has its pack on disk.
    readonly property string shaderName: root.transition === "Pixels"
                                         ? "quests-pixels" : "gltr/" + root.transition
    readonly property url shaderFile: Qt.resolvedUrl("shaders/" + root.shaderName + ".frag.qsb")

    // The old card is frozen at the moment the seam opens: a transition between
    // two stills, not between a still and a card that keeps typing.
    //
    // The two sources and the effect live in one stack that is visible only
    // while the seam runs. That is not tidiness: a ShaderEffectSource draws its
    // own texture, so a source left visible at rest paints a stale copy of the
    // card over the live one (measured on this Mac as doubled text: the rest
    // frame showed the previous quest bleeding through the current one).
    Item {
        id: stack
        anchors.fill: parent
        visible: root.running

        ShaderEffectSource {
            id: texOld
            sourceItem: root.oldItem
            hideSource: true
            live: false
            width: stack.width
            height: stack.height
        }

        // Live while the seam runs, so the new card's title types through it.
        ShaderEffectSource {
            id: texNew
            sourceItem: root.newItem
            hideSource: root.running
            live: root.running
            width: stack.width
            height: stack.height
        }

        ShaderEffect {
            id: fx
            anchors.fill: parent
            visible: root.running
            blending: true
            fragmentShader: root.shaderFile

            property Item srcOld: texOld
            property Item srcNew: texNew
            property real progress: root.progress
            // The r4 pack's uniform is named p, not progress. Same value, both
            // names, so the legacy option is not silently pinned at 0.
            property real p: root.progress
            property real seed: root.seed
            property real cellPx: root.cellPx
            property real cols: root.cellCols
            property real rows: root.cellRows
            property vector2d size: Qt.vector2d(width, height)
            property vector2d slide: Qt.vector2d(root.slideOld, root.slideNew)
        }
    }

    // True only while the seam stack is drawing. The test asserts this is false
    // at rest, which is the difference between "the shader is hidden" and "a
    // stale texture is painted over the card".
    readonly property bool drawing: stack.visible

    // One grab of the old card at the instant the seam opens.
    onRunningChanged: if (root.running) texOld.scheduleUpdate()
}
