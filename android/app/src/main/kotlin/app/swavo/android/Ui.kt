package app.swavo.android

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.Space
import android.widget.Switch
import android.widget.TextView

val INK = Color.parseColor("#121212")
val PAPER = Color.parseColor("#F4EFE6")
val CARD = Color.parseColor("#FBF8F2")
val HAIR = Color.parseColor("#E0D8C8")
val MUTED = Color.parseColor("#6B655C")
val ORANGE = Color.parseColor("#FF4D1C")

fun Context.dp(v: Int): Int = (v * resources.displayMetrics.density + 0.5f).toInt()

fun Context.pill(color: Int, radiusDp: Int = 999, stroke: Int = 0): GradientDrawable = GradientDrawable().apply {
    shape = GradientDrawable.RECTANGLE
    cornerRadius = dp(radiusDp).toFloat()
    setColor(color)
    if (stroke != 0) setStroke(dp(1), stroke)
}

fun Context.sans(weight: String = "sans-serif"): Typeface = Typeface.create(weight, Typeface.NORMAL)

fun Context.label(text: String, size: Float = 15f, color: Int = INK, bold: Boolean = false, mono: Boolean = false): TextView = TextView(this).apply {
    this.text = text
    textSize = size
    setTextColor(color)
    typeface = when {
        mono -> Typeface.MONOSPACE
        bold -> sans("sans-serif-medium")
        else -> sans()
    }
    setLineSpacing(0f, 1.18f)
}

fun Context.headline(text: String, size: Float = 26f): TextView = label(text, size, INK, bold = true).apply { typeface = sans("sans-serif-black") }

fun Context.btn(text: String, primary: Boolean = false, onClick: () -> Unit): TextView = label(text, 14.5f, if (primary) PAPER else INK, bold = true).apply {
    gravity = Gravity.CENTER
    setPadding(dp(18), dp(11), dp(18), dp(11))
    background = pill(if (primary) INK else Color.TRANSPARENT, 999, if (primary) 0 else HAIR)
    isClickable = true
    setOnClickListener { onClick() }
}

fun Context.card(): LinearLayout = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL
    setPadding(dp(16), dp(16), dp(16), dp(16))
    background = pill(CARD, 20, HAIR)
    layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(12) }
}

fun Context.hrow(): LinearLayout = LinearLayout(this).apply {
    orientation = LinearLayout.HORIZONTAL
    gravity = Gravity.CENTER_VERTICAL
}

fun Context.input(hint: String, text: String = "", numeric: Boolean = false, mono: Boolean = false): EditText = EditText(this).apply {
    this.hint = hint
    setText(text)
    textSize = 15f
    setTextColor(INK)
    setHintTextColor(MUTED)
    if (numeric) inputType = InputType.TYPE_CLASS_NUMBER
    if (mono) typeface = Typeface.MONOSPACE
    background = pill(Color.WHITE, 12, HAIR)
    setPadding(dp(12), dp(10), dp(12), dp(10))
    layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
}

fun Context.toggle(title: String, sub: String?, checked: Boolean, onChange: (Boolean) -> Unit): LinearLayout {
    val row = hrow()
    val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    col.addView(label(title, 15f, INK, bold = true))
    if (sub != null) col.addView(label(sub, 12.5f, MUTED))
    row.addView(col, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
    val sw = Switch(this)
    sw.isChecked = checked
    sw.setOnCheckedChangeListener { _, v -> onChange(v) }
    row.addView(sw)
    return row
}

fun Context.gapH(n: Int = 8): Space = Space(this).apply {
    layoutParams = LinearLayout.LayoutParams(0, 1).apply { weight = 1f }
}

fun Context.gapV(n: Int): Space = Space(this).apply {
    layoutParams = LinearLayout.LayoutParams(1, dp(n))
}

fun bytesLabel(n: Long): String = when {
    n >= 1_000_000_000L -> String.format("%.1f GB", n / 1_000_000_000.0)
    n >= 1_000_000L -> String.format("%.1f MB", n / 1_000_000.0)
    n >= 1_000L -> String.format("%.0f KB", n / 1_000.0)
    else -> "$n B"
}

fun agoLabel(ts: Long): String {
    if (ts <= 0L) return "never"
    val s = (System.currentTimeMillis() - ts) / 1000
    return when {
        s < 60 -> "just now"
        s < 3600 -> "${s / 60}m ago"
        s < 86400 -> "${s / 3600}h ago"
        else -> "${s / 86400}d ago"
    }
}
