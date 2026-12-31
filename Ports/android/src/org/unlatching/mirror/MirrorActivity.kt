package org.unlatching.mirror

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.pm.PackageManager
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.opengl.GLSurfaceView
import android.os.*
import android.util.Log
import android.view.*
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import android.widget.*
import java.io.IOException
import org.unlatching.mirror.Geometry.Facing

internal class MirrorActivity : Activity(), Video.Listener {
    companion object { private const val CAMERA_REQUEST = 8 }

    private lateinit var atlas: Atlas
    private lateinit var surface: GLSurfaceView
    private lateinit var stage: FrameLayout
    private lateinit var aspect: TextView
    private var facing: Facing? = null
    private lateinit var dragModes: LinearLayout
    private var panning = false
    private lateinit var busy: ProgressBar
    private lateinit var normalHeader: HorizontalScrollView
    private lateinit var modes: HorizontalScrollView
    private lateinit var glass: LinearLayout
    private lateinit var plates: LinearLayout
    private lateinit var camera: TextView
    private lateinit var practice: TextView
    private lateinit var scan: TextView
    private lateinit var caption: TextView
    private lateinit var play: TextView
    private lateinit var chapter: TextView
    private lateinit var controls: LinearLayout
    private lateinit var guide: Guide
    private lateinit var panel: FocusPanel
    private lateinit var cues: List<List<String>>
    private val clock = Handler(Looper.getMainLooper())
    private var current = -1
    private var player: MediaPlayer? = null
    private var resumed = false
    private var wantsCamera = false
    private var paused = false
    private var loaded = false
    private var remaining = 0L
    private var deadline = 0L
    private var duration = 0L
    private val studying get() = atlas.focus != null
    private val redraw = Runnable { render() }
    private val next = Runnable { move(1) }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(INK)
        }
        if (Build.VERSION.SDK_INT >= 30) {
            @Suppress("DEPRECATION")
            if (Build.VERSION.SDK_INT < 35) window.setDecorFitsSystemWindows(false)
            root.setOnApplyWindowInsetsListener { v, insets ->
                val safe = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                v.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                insets
            }
        }
        cues = assets.open("practice.tsv").bufferedReader().useLines { lines ->
            lines.map { it.split('\t') }.toList()
        }
        guide = Guide(FocusTarget.read(assets.open("Focus.tsv")))
        atlas = Atlas(assets, { side -> runOnUiThread { showFacing(side) } }) {
            runOnUiThread {
                loaded = true
                camera.isEnabled = true
                camera.alpha = 1f
                busy.visibility = View.GONE
            }
        }
        panel = FocusPanel(this, guide, atlas, ::render, ::endStudy)
        panel.header.visibility = View.GONE
        panel.body.visibility = View.GONE
        val overlay = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val top = row()
        top.action("ⓘ", "About Mirror", ::about).textSize = 21f
        top.action("↺", "Reset framing", ::reset).textSize = 24f
        val study = top.action("Study", "Explore individual anatomy without the camera", ::beginStudy)
        top.spring()
        practice = top.action("Practice", "Choose a guided practice", ::chooseChapter)
        camera = top.action("Start", "Start camera", ::toggleCamera).apply {
            tint(INK, AQUA)
            isEnabled = false
            alpha = .5f
        }
        normalHeader = overlay.fitRow(top)
        for (index in 0 until top.childCount) {
            val button = top.getChildAt(index) as? TextView ?: continue
            if (button !== camera) button.tint(if (button === study) GOLD else PAPER, 0xc0091317.toInt())
        }
        top.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            atlas.headerHeight = top.height
            atlas.headerGap = if (top.width > normalHeader.width) 0
                else minOf(top.width - 2 * study.right, 2 * practice.left - top.width)
            surface.requestRender()
        }
        root.addView(panel.header, MATCH_PARENT, WRAP_CONTENT)

        // Keep the model and the reading pane visible together on narrow phones.
        val landscape = resources.configuration.run { screenWidthDp > screenHeightDp }
        val viewer = LinearLayout(this).apply {
            orientation = if (landscape) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        }
        stage = FrameLayout(this)
        surface = GLSurfaceView(this).apply {
            setEGLContextClientVersion(3)
            setEGLConfigChooser(8, 8, 8, 8, 24, 0)
            preserveEGLContextOnPause = true
            setRenderer(atlas)
            renderMode = GLSurfaceView.RENDERMODE_WHEN_DIRTY
        }
        gestures()
        stage.addView(surface, MATCH_PARENT, MATCH_PARENT)
        val badges = FrameLayout(this)
        aspect = TextView(this).apply {
            textSize = 12f
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            setPadding(dp(9), dp(4), dp(9), dp(4))
            visibility = View.GONE
        }
        badges.addView(aspect, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.START or Gravity.TOP).apply {
            marginStart = dp(10)
            topMargin = dp(10)
        })
        dragModes = row().apply {
            background = GradientDrawable().apply {
                setColor(INK)
                cornerRadius = dp(14).toFloat()
            }
            action("Spin", "Rotate the body with one finger") { dragMode(false) }.textSize = 13f
            action("Pan", "Move the view with one finger") { dragMode(true) }.textSize = 13f
        }
        dragMode(state?.getBoolean("panning") ?: false)
        badges.addView(dragModes, FrameLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT, Gravity.END or Gravity.TOP).apply {
            marginEnd = dp(8)
            topMargin = dp(8)
        })
        overlay.addView(badges, MATCH_PARENT, WRAP_CONTENT)
        stage.addView(overlay, MATCH_PARENT, WRAP_CONTENT)
        busy = ProgressBar(this)
        stage.addView(busy, FrameLayout.LayoutParams(dp(40), dp(40), Gravity.CENTER))
        fun size(weight: Float) = if (landscape) LinearLayout.LayoutParams(0, MATCH_PARENT, weight)
                                 else LinearLayout.LayoutParams(MATCH_PARENT, 0, weight)
        viewer.addView(stage, size(if (landscape) 1.25f else 1.12f))
        viewer.addView(panel.body, size(1f))
        root.addView(viewer, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
        addNarration(root)
        addLayers(root)
        setContentView(root)
        select(state?.getInt("mode", atlas.mode) ?: atlas.mode)

        val id = state?.getString("focus")
        if (id != null) {
            val index = guide.targets.indexOfFirst { it.id == id }
            if (index >= 0) {
                guide.select(index, state.getBoolean("tour") && index < Guide.TOUR, state.getInt("phase"))
                beginStudy()
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT
            ) { if (!backInMirror()) finish() }
        }
    }

    private fun addNarration(root: LinearLayout) {
        caption = TextView(this).apply {
            gravity = Gravity.CENTER
            typeface = Typeface.SERIF
            setTextColor(PAPER)
            textSize = 17f
            setPadding(dp(14), dp(6), dp(14), dp(6))
            visibility = View.GONE
        }
        root.addView(caption, MATCH_PARENT, WRAP_CONTENT)
        controls = row()
        chapter = controls.action("", "Practice chapter", ::chooseChapter).apply {
            tint(GOLD)
            maxWidth = dp(122)
        }
        controls.spring()
        controls.action("‹", "Previous cue") { move(-1) }.textSize = 25f
        play = controls.action("Ⅱ", "Pause narration") { pause(!paused) }.apply { tint(AQUA, TEAL) }
        controls.action("›", "Next cue") { move(1) }.textSize = 25f
        controls.action("×", "Close practice", ::endPractice).textSize = 23f
        controls.visibility = View.GONE
        root.addView(controls, MATCH_PARENT, WRAP_CONTENT)
    }

    private fun addLayers(root: LinearLayout) {
        plates = row()
        Atlas.MODES.forEachIndexed { i, mode -> plates.action(mode, mode) { select(i) } }
        modes = root.fitRow(plates)
        glass = row()
        val opacity = SeekBar(this).apply {
            max = 100
            progress = 84
            contentDescription = "Anatomy opacity"
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(s: SeekBar, n: Int, user: Boolean) {
                    atlas.opacity = n / 100f
                    surface.requestRender()
                }
                override fun onStartTrackingTouch(s: SeekBar) {}
                override fun onStopTrackingTouch(s: SeekBar) {}
            })
        }
        glass.action("◐", "Toggle glass opacity") {
            opacity.progress = if (opacity.progress >= 70) 32 else 90
        }.apply { textSize = 21f; tint(AQUA) }
        glass.addView(opacity, LinearLayout.LayoutParams(0, dp(40), 1f))
        scan = glass.action("Scan", "Toggle illuminated cross-section") {
            effects(!atlas.scan, atlas.opening)
        }.apply { tint(MUTED) }
        root.addView(glass, MATCH_PARENT, WRAP_CONTENT)
    }

    private fun beginStudy() {
        stopCamera()
        endPractice()
        normalHeader.visibility = View.GONE
        modes.visibility = View.GONE
        glass.visibility = View.GONE
        panel.header.visibility = View.VISIBLE
        panel.body.visibility = View.VISIBLE
        panel.show()
        keepAwake()
    }

    private fun endStudy() {
        atlas.focus = null
        atlas.reset()
        panel.header.visibility = View.GONE
        panel.body.visibility = View.GONE
        normalHeader.visibility = View.VISIBLE
        modes.visibility = View.VISIBLE
        glass.visibility = View.VISIBLE
        keepAwake()
        select(atlas.mode)
    }

    private fun backInMirror(): Boolean {
        when {
            studying -> endStudy()
            current >= 0 -> endPractice()
            atlas.video != null -> stopCamera()
            else -> return false
        }
        return true
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onBackPressed() {
        if (!backInMirror()) super.onBackPressed()
    }

    private fun about() {
        fun text(name: String) = assets.open(name).bufferedReader().use { it.readText() }
        val body = """
            Transparency Mirror  ·  Android 0.21.68

            Study opens a guided atlas with the camera off. Follow the tour or search the library. Gold marks the selected structures. A mint circle marks a joint's approximate center. Spin and Pan change the one-finger drag. Pinch to zoom or use two fingers to pan. A mint frame marks a mirror view. Back shows the body from behind.

            Start uses the front camera when available. The overlay estimates one pose. A turn needs visible shoulders and hips. Depth and hidden joints are approximate. Camera images are processed only on the device. The animated light does not measure your pulse.
        """.trimIndent() + "\n\n" + text("Anatomy.txt") + "\n" + text("Voice.txt") +
            "\nMoveNet SinglePose Lightning · Google · Apache 2.0\nhttps://www.kaggle.com/models/google/movenet\n\n" +
            "LiteRT · Google\n" + text("LiteRT.txt") + "\nKotlin · JetBrains\n" + text("Kotlin.txt")
        AlertDialog.Builder(this).setTitle("Mirror").setMessage(body)
            .setPositiveButton(android.R.string.ok, null).show()
    }

    private fun select(index: Int) {
        atlas.mode = index
        for (i in Atlas.MODES.indices) {
            val item = plates.getChildAt(i) as TextView
            item.isSelected = i == index
            item.tint(if (item.isSelected) AQUA else PAPER, if (item.isSelected) TEAL else 0)
        }
        modes.reveal(plates.getChildAt(index))
        render()
    }

    private fun reset() {
        if (studying) panel.angle(Aspect.Front) else {
            atlas.reset()
            surface.requestRender()
        }
    }

    private fun showFacing(side: Facing?) {
        facing = side
        val mirrored = side == Facing.MIRROR
        stage.foreground = if (mirrored) GradientDrawable().apply {
            setColor(0)
            setStroke(dp(2), AQUA)
            cornerRadius = dp(12).toFloat()
        } else null
        if (!mirrored && side != Facing.BACK) {
            aspect.visibility = View.GONE
            return
        }
        aspect.text = if (mirrored) "Mirror" else "Back"
        aspect.contentDescription = if (mirrored) "Mirrored view" else "Unmirrored back view"
        if (mirrored) aspect.tint(AQUA, TEAL) else aspect.tint(PAPER, INK)
        aspect.visibility = View.VISIBLE
    }

    private fun dragMode(pan: Boolean) {
        panning = pan
        for (index in 0..1) {
            val chip = dragModes.getChildAt(index) as TextView
            chip.isSelected = (index == 1) == pan
            if (chip.isSelected) chip.tint(AQUA, TEAL) else chip.tint(PAPER)
        }
    }

    private fun gestures() {
        val tap = GestureDetector(this, object : GestureDetector.SimpleOnGestureListener() {
            override fun onDown(e: MotionEvent) = true
            override fun onDoubleTap(e: MotionEvent): Boolean {
                reset()
                return true
            }
        })
        val scale = ScaleGestureDetector(this, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
            override fun onScale(d: ScaleGestureDetector): Boolean {
                atlas.zoom = (atlas.zoom * d.scaleFactor).coerceIn(.42f, 6f)
                return true
            }
        })
        var lastX = 0f
        var lastY = 0f
        var previous = 0
        var orbitSign = 1f
        surface.setOnTouchListener { v, e ->
            tap.onTouchEvent(e)
            scale.onTouchEvent(e)
            // Keep a continuous drag moving past profile when the reflection changes.
            if (e.actionMasked == MotionEvent.ACTION_DOWN) {
                orbitSign = if (facing == Facing.MIRROR) 1f else -1f
            }
            val n = e.pointerCount
            val x = if (n > 1) (e.x + e.getX(1)) / 2 else e.x
            val y = if (n > 1) (e.y + e.getY(1)) / 2 else e.y
            if (e.actionMasked == MotionEvent.ACTION_MOVE && previous == n && v.width > 0 && v.height > 0) {
                val dx = (x - lastX) / v.width
                val dy = (y - lastY) / v.height
                if (n == 1 && atlas.video == null && !panning) {
                    atlas.angle += orbitSign * dx * 4.7f
                    if (studying) {
                        panel.orbit()
                        atlas.pitch = (atlas.pitch + dy * 3.2f).coerceIn(-1.570797f, 1.570797f)
                    }
                } else {
                    atlas.panX = (atlas.panX + dx).coerceIn(-2f, 2f)
                    atlas.panY = (atlas.panY + dy).coerceIn(-2f, 2f)
                }
            }
            previous = n
            lastX = x
            lastY = y
            surface.requestRender()
            true
        }
    }

    private fun render() {
        if (current >= 0 && duration > 0) {
            val left = if (paused) remaining else maxOf(0L, deadline - SystemClock.uptimeMillis())
            atlas.progress = 1 - left.toFloat() / duration
        }
        clock.removeCallbacks(redraw)
        surface.requestRender()
        if (resumed && !studying && (atlas.video != null || atlas.mode == 9 || atlas.opening || atlas.scan)) {
            clock.postDelayed(redraw, if (atlas.video == null) 50L else 33L)
        }
    }

    private fun keepAwake() {
        if (resumed && (studying || atlas.video != null || (current >= 0 && !paused))) {
            window.addFlags(FLAG_KEEP_SCREEN_ON)
        } else window.clearFlags(FLAG_KEEP_SCREEN_ON)
    }

    private fun toggleCamera() {
        if (atlas.video != null || wantsCamera) {
            stopCamera()
            return
        }
        wantsCamera = true
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), CAMERA_REQUEST)
        } else startCamera()
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != CAMERA_REQUEST) return
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) startCamera()
        else {
            wantsCamera = false
            Toast.makeText(this, "Camera permission denied", Toast.LENGTH_SHORT).show()
        }
    }

    private fun startCamera() {
        if (!resumed || !loaded || !wantsCamera || studying || atlas.video != null ||
            checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) return
        wantsCamera = false
        atlas.reset()
        busy.visibility = View.VISIBLE
        camera.text = "Stop"
        camera.describe("Stop camera")
        camera.tint(INK, CORAL)
        val displayRotation = (surface.display?.rotation ?: Surface.ROTATION_0) * 90
        val stream = Video(this, displayRotation, this)
        atlas.video = stream
        dragModes.visibility = View.GONE
        stream.start()
        keepAwake()
        render()
    }

    private fun stopCamera() {
        wantsCamera = false
        val video = atlas.video ?: return
        atlas.video = null
        dragModes.visibility = View.VISIBLE
        video.close()
        busy.visibility = View.GONE
        camera.text = "Start"
        camera.describe("Start camera")
        camera.tint(INK, AQUA)
        keepAwake()
        render()
    }

    override fun ready(source: Video) = runOnUiThread {
        if (source === atlas.video) busy.visibility = View.GONE
    }

    override fun failed(source: Video) = runOnUiThread {
        if (source === atlas.video) {
            stopCamera()
            Toast.makeText(this, "Camera unavailable", Toast.LENGTH_SHORT).show()
        }
    }

    private fun chooseChapter() {
        val menu = PopupMenu(this, practice)
        cues.forEachIndexed { index, data ->
            if (index == 0 || data[0] != cues[index - 1][0]) menu.menu.add(0, index, index, data[0])
        }
        menu.setOnMenuItemClickListener { cue(it.itemId); true }
        menu.show()
    }

    private fun move(delta: Int) {
        if (current < 0) return
        val target = current + delta
        if (target in cues.indices && cues[current][0] == cues[target][0]) cue(target)
        else if (delta > 0) endPractice()
        else cue(current)
    }

    private fun pause(value: Boolean) {
        if (paused == value || current < 0) return
        paused = value
        if (paused) {
            clock.removeCallbacks(next)
            remaining = maxOf(0L, deadline - SystemClock.uptimeMillis())
            player?.let { if (it.isPlaying) it.pause() }
        } else {
            player?.let { if (it.currentPosition < it.duration) it.start() }
            deadline = SystemClock.uptimeMillis() + remaining
            clock.postDelayed(next, remaining)
        }
        keepAwake()
        play.text = if (paused) "▶" else "Ⅱ"
        play.describe(if (paused) "Resume narration" else "Pause narration")
    }

    private fun silence() {
        clock.removeCallbacks(next)
        player?.release()
        player = null
    }

    private fun effects(slice: Boolean, glow: Boolean) {
        atlas.scan = slice
        atlas.opening = glow
        scan.tint(if (slice) GOLD else MUTED)
        render()
    }

    private fun cue(index: Int) {
        silence()
        current = index
        val data = cues[index]
        if (index == 0 || cues[index - 1][0] != data[0]) {
            select(9)
            atlas.reset()
        }
        chapter.text = data[0]
        chapter.contentDescription = "${data[0]} • ${data[1]}"
        caption.text = data[2]
        caption.visibility = View.VISIBLE
        controls.visibility = View.VISIBLE
        try {
            assets.openFd("Alba/${data[4]}").use {
                val audio = MediaPlayer()
                player = audio
                audio.setAudioAttributes(AudioAttributes.Builder().setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .setUsage(AudioAttributes.USAGE_MEDIA).build())
                audio.setDataSource(it.fileDescriptor, it.startOffset, it.length)
                audio.prepare()
            }
        } catch (error: Exception) {
            if (error !is IOException && error !is IllegalStateException) throw error
            Log.w("Mirror", "Narration unavailable", error)
            silence()
        }
        duration = data[3].toLong()
        remaining = duration
        paused = true
        pause(false)
        atlas.stage = data[5]
        effects(Plane.directed(data[5]), data[0] == "Opening")
    }

    private fun endPractice() {
        silence()
        current = -1
        paused = false
        caption.visibility = View.GONE
        controls.visibility = View.GONE
        keepAwake()
        atlas.stage = "plain"
        effects(false, false)
    }

    override fun onSaveInstanceState(state: Bundle) {
        super.onSaveInstanceState(state)
        state.putInt("mode", atlas.mode)
        state.putBoolean("panning", panning)
        if (studying) {
            state.putString("focus", guide.target.id)
            state.putBoolean("tour", guide.touring)
            state.putInt("phase", guide.phase)
        }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        surface.onResume()
        render()
        startCamera()
        keepAwake()
    }

    override fun onPause() {
        resumed = false
        clock.removeCallbacks(redraw)
        pause(true)
        if (atlas.video != null) stopCamera()
        surface.onPause()
        super.onPause()
    }

    override fun onDestroy() {
        silence()
        clock.removeCallbacksAndMessages(null)
        super.onDestroy()
    }
}
