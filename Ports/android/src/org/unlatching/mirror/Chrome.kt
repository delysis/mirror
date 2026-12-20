package org.unlatching.mirror

import android.content.Context
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.*
import kotlin.math.roundToInt

internal val INK = 0xff091317.toInt()
internal val PAPER = 0xfff3ebd5.toInt()
internal val AQUA = 0xff79e2ce.toInt()
internal val MUTED = 0xffa5b7af.toInt()
internal val TEAL = 0xff173231.toInt()
internal val GOLD = 0xffffcc6e.toInt()
internal val CORAL = 0xffff8061.toInt()

internal fun Context.dp(value: Int) = (value * resources.displayMetrics.density).roundToInt()
internal fun Context.row() = LinearLayout(this).apply {
    gravity = Gravity.CENTER_VERTICAL
    setPadding(dp(4), dp(3), dp(4), dp(3))
}
internal fun TextView.tint(ink: Int, fill: Int = 0) {
    background = GradientDrawable().apply {
        setColor(fill)
        cornerRadius = context.dp(11).toFloat()
    }
    setTextColor(ink)
}
internal fun View.describe(description: String) {
    contentDescription = description
    tooltipText = description
}
internal fun LinearLayout.action(label: String, description: String, onClick: () -> Unit): TextView =
    TextView(context).apply {
        text = label
        textSize = 15f
        setSingleLine()
        gravity = Gravity.CENTER
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        minWidth = context.dp(46)
        setPadding(context.dp(10), 0, context.dp(10), 0)
        isFocusable = true
        describe(description)
        setOnClickListener { onClick() }
        setOnFocusChangeListener { _, focused -> alpha = if (focused) .72f else 1f }
        tint(PAPER)
        this@action.addView(this, LinearLayout.LayoutParams(WRAP_CONTENT, context.dp(46)))
    }

internal fun LinearLayout.spring() =
    addView(Space(context), LinearLayout.LayoutParams(0, 1, 1f))

internal fun LinearLayout.fitRow(content: LinearLayout) =
    HorizontalScrollView(context).also {
        it.isHorizontalScrollBarEnabled = false
        it.isFillViewport = true
        it.addView(content)
        addView(it, MATCH_PARENT, WRAP_CONTENT)
    }

internal fun HorizontalScrollView.reveal(item: View) = post {
    smoothScrollTo(item.left - (width - item.width) / 2, 0)
}
