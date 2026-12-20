package org.unlatching.mirror

import android.app.AlertDialog
import android.content.Context
import android.graphics.Typeface
import android.text.Editable
import android.text.TextWatcher
import android.view.*
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.*

/** Text, model selection and view angles all follow the same lesson cursor. */
internal class FocusPanel(
    private val context: Context,
    private val guide: Guide,
    private val atlas: Atlas,
    private val render: () -> Unit,
    private val close: () -> Unit
) {
    val header = context.row()
    val body = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(context.dp(6), 0, context.dp(6), context.dp(5))
    }
    private val tour = header.action("Tour", "Restart the guided tour") {
        guide.select(0, true)
        show()
    }
    private val count = TextView(context)
    private val heading = TextView(context)
    private val name = TextView(context)
    private val prompt = TextView(context)
    private val views = context.row()
    private val angles: HorizontalScrollView
    private val previous: TextView
    private val next: TextView
    private val stages: List<TextView>
    private val isolated: TextView
    private val phaseStrip: HorizontalScrollView
    private val reading = ScrollView(context)
    private var solo = false
    private var selected: Aspect? = Aspect.Front

    init {
        count.setTextColor(MUTED)
        count.textSize = 13f
        count.gravity = Gravity.CENTER
        header.addView(count, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        isolated = header.action("Solo", "Isolate the selected anatomy") {
            solo = !solo
            show(reset = false)
        }
        header.action("Library", "Search the anatomy library", ::library).tint(AQUA)
        header.action("×", "Leave anatomy study", close).textSize = 24f

        for (view in Aspect.entries) {
            views.action(view.name, "View from ${view.name.lowercase()}") { angle(view) }
        }
        angles = body.fitRow(views)
        val text = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(context.dp(14), context.dp(4), context.dp(14), context.dp(8))
        }
        heading.setTextColor(AQUA)
        heading.textSize = 13f
        name.setTextColor(GOLD)
        name.textSize = 20f
        name.typeface = Typeface.create(Typeface.SERIF, Typeface.BOLD)
        prompt.setTextColor(PAPER)
        prompt.textSize = 17f
        prompt.typeface = Typeface.SERIF
        prompt.accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        for (label in listOf(heading, name, prompt)) text.addView(label, MATCH_PARENT, WRAP_CONTENT)
        reading.addView(text)
        body.addView(reading, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))

        val buttons = context.row()
        previous = buttons.action("‹", "Previous prompt") { advance(-1) }.apply { textSize = 27f }
        val steps = context.row()
        steps.gravity = Gravity.CENTER
        stages = Guide.phases.mapIndexed { i, stage ->
            steps.action(stage, stage) {
                guide.select(guide.index, guide.touring, i)
                show(reset = false)
            }.apply {
                textSize = 14f
                setPadding(context.dp(6), 0, context.dp(6), 0)
            }
        }
        phaseStrip = buttons.fitRow(steps)
        phaseStrip.layoutParams = LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f)
        next = buttons.action("›", "Next prompt") { advance(1) }.apply { textSize = 27f }
        body.addView(buttons, MATCH_PARENT, WRAP_CONTENT)
    }

    private fun advance(offset: Int) {
        val before = guide.index
        if (guide.advance(offset)) show(before != guide.index) else if (offset > 0) close()
    }

    fun show(reset: Boolean = true) {
        val target = guide.target
        heading.text = "${target.region}   ·   ${target.kind}"
        name.text = target.name
        prompt.text = target.prompts[guide.phase]
        reading.scrollTo(0, 0)
        tour.tint(if (guide.touring) AQUA else PAPER, if (guide.touring) TEAL else 0)
        count.text = "${guide.index + 1} / ${guide.total}"
        stages.forEachIndexed { i, item ->
            item.isSelected = guide.phase == i
            item.tint(if (item.isSelected) INK else MUTED, if (item.isSelected) AQUA else 0)
        }
        phaseStrip.reveal(stages[guide.phase])
        previous.isEnabled = guide.index > 0 || guide.phase > 0
        previous.alpha = if (previous.isEnabled) 1f else .3f
        val last = guide.index == guide.total - 1 && guide.phase == Guide.phases.lastIndex
        next.text = if (last) "✓" else "›"
        next.describe(if (last) "Finish study" else "Next prompt")
        next.tint(AQUA, TEAL)
        isolated.isSelected = solo
        isolated.tint(if (solo) GOLD else PAPER, if (solo) TEAL else 0)
        isolated.describe(if (solo) "Show nearby anatomy" else "Isolate the selection")
        atlas.focus = FocusView(target, guide.phase, solo)
        if (reset) angle(Aspect.Front) else render()
    }

    fun angle(view: Aspect) {
        atlas.reset()
        atlas.angle = view.yaw
        atlas.pitch = view.pitch
        selected = view
        syncAngle()
        angles.reveal(views.getChildAt(view.ordinal))
        render()
    }

    fun orbit() {
        if (selected != null) {
            selected = null
            syncAngle()
        }
    }

    private fun syncAngle() {
        for (i in 0 until views.childCount) {
            val chip = views.getChildAt(i) as TextView
            chip.isSelected = selected?.ordinal == i
            chip.tint(if (chip.isSelected) AQUA else MUTED, if (chip.isSelected) TEAL else 0)
        }
    }

    private fun library() {
        val layout = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val search = EditText(context).apply {
            setSingleLine()
            hint = "Search"
            contentDescription = "Search by name, part or region"
        }
        val filter = context.row()
        var region: String? = null
        val regions = guide.targets.map { it.region }.distinct().sorted()
        val list = ListView(context)
        var results = emptyList<Int>()
        val adapter = object : BaseAdapter() {
            override fun getCount() = results.size
            override fun getItem(position: Int) = guide.targets[results[position]]
            override fun getItemId(position: Int) = results[position].toLong()
            override fun getView(i: Int, convertView: View?, parent: ViewGroup): View {
                val view = (convertView as? TextView) ?: TextView(context).apply {
                    textSize = 16f
                    minHeight = context.dp(53)
                    gravity = Gravity.CENTER_VERTICAL
                    setPadding(context.dp(14), context.dp(6), context.dp(14), context.dp(6))
                }
                val t = getItem(i)
                view.text = "${t.name}\n${t.region} · ${t.kind}"
                view.setTextColor(if (results[i] == guide.index) AQUA else PAPER)
                return view
            }
        }
        fun update() {
            results = guide.results(search.text.toString(), region)
            adapter.notifyDataSetChanged()
            list.setSelection(0)
        }
        filter.addView(search, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
        val pick = filter.action("All", "Choose a region") {}
        pick.maxWidth = context.dp(135)
        pick.setOnClickListener {
            val menu = PopupMenu(context, pick)
            menu.menu.add(0, 0, 0, "All")
            regions.forEachIndexed { i, value -> menu.menu.add(0, i + 1, i + 1, value) }
            menu.setOnMenuItemClickListener {
                region = regions.getOrNull(it.itemId - 1)
                pick.text = region ?: "All"
                update()
                true
            }
            menu.show()
        }
        list.adapter = adapter
        val empty = TextView(context).apply {
            text = "∅"
            contentDescription = "No matches"
            textSize = 26f
            gravity = Gravity.CENTER
        }
        layout.addView(filter, MATCH_PARENT, WRAP_CONTENT)
        layout.addView(list, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
        layout.addView(empty, MATCH_PARENT, context.dp(72))
        list.emptyView = empty
        update()
        search.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = update()
            override fun afterTextChanged(s: Editable?) {}
        })
        val dialog = AlertDialog.Builder(context).setView(layout)
            .setNegativeButton(android.R.string.cancel, null).create()
        list.setOnItemClickListener { _, _, i, _ ->
            guide.select(results[i], false)
            dialog.dismiss()
            show()
        }
        @Suppress("DEPRECATION")
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
            WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN)
        dialog.show()
        dialog.window?.setLayout(MATCH_PARENT, MATCH_PARENT)
    }
}
