package app.swavo.android

import android.content.Context
import android.content.res.Configuration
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

// SWAVO design tokens. See docs/design.md. MainActivity calls adoptTheme() in onCreate,
// which flips darkMode before any screen is built.
var darkMode = false

val INK: Int get() = if (darkMode) Color.parseColor("#F5F0E6") else Color.parseColor("#121212")
val PAPER: Int get() = if (darkMode) Color.parseColor("#121212") else Color.parseColor("#F4EFE6")
val CARD: Int get() = if (darkMode) Color.parseColor("#1B1A18") else Color.parseColor("#FBF8F2")
val RAISED: Int get() = if (darkMode) Color.parseColor("#25231F") else Color.parseColor("#FFFFFF")
val HAIR: Int get() = if (darkMode) Color.parseColor("#353228") else Color.parseColor("#E0D8C8")
val MUTED: Int get() = if (darkMode) Color.parseColor("#ADA59A") else Color.parseColor("#6B655C")
val ORANGE: Int get() = if (darkMode) Color.parseColor("#FF6A3D") else Color.parseColor("#E8471A")
val ACCENT_TEXT: Int get() = if (darkMode) Color.parseColor("#FF8C69") else Color.parseColor("#B83A12")
val OK: Int get() = if (darkMode) Color.parseColor("#59CC8C") else Color.parseColor("#1F7A4D")
val WARN: Int get() = if (darkMode) Color.parseColor("#F2B047") else Color.parseColor("#9A6400")
val BAD: Int get() = if (darkMode) Color.parseColor("#FA786B") else Color.parseColor("#B3261E")
// Liquid Interface tokens: functional layers (header, tab bar) are translucent glass;
// text-heavy cards stay on the regular surface. See docs/design.md.
val GLASS: Int get() = if (darkMode) Color.parseColor("#D9272522") else Color.parseColor("#D9FBF8F2")
val GLASS_STRONG: Int get() = if (darkMode) Color.parseColor("#F72E2C28") else Color.parseColor("#F7FFFDF8")
val GLASS_STROKE: Int get() = if (darkMode) Color.parseColor("#3DFFFFFF") else Color.parseColor("#8CFFFFFF")
val AMBIENT_A: Int get() = if (darkMode) Color.parseColor("#2A211C") else Color.parseColor("#F9E4D2")
val AMBIENT_B: Int get() = if (darkMode) Color.parseColor("#1A1B22") else Color.parseColor("#F1E9DE")

fun Context.ambient(): GradientDrawable = GradientDrawable(
    GradientDrawable.Orientation.TL_BR, intArrayOf(AMBIENT_A, PAPER, AMBIENT_B),
)

fun Context.adoptTheme() {
    darkMode = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
}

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
    setLineSpacing(0f, 1.22f)
}

fun Context.headline(text: String, size: Float = 28f): TextView = label(text, size, INK, bold = true).apply {
    typeface = sans("sans-serif-black")
    setLineSpacing(0f, 1.1f)
}

fun Context.lead(text: String): TextView = label(text, 14.5f, MUTED).apply {
    setPadding(0, dp(4), 0, dp(6))
}

fun Context.btn(text: String, primary: Boolean = false, onClick: () -> Unit): TextView = label(text, 14f, if (primary) PAPER else INK, bold = true).apply {
    gravity = Gravity.CENTER
    setPadding(dp(16), dp(10), dp(16), dp(10))
    background = pill(if (primary) INK else CARD, 10, if (primary) 0 else HAIR)
    isClickable = true
    isFocusable = true
    setOnClickListener { onClick() }
}

fun Context.card(): LinearLayout = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL
    setPadding(dp(20), dp(20), dp(20), dp(20))
    background = pill(CARD, 16, HAIR)
    layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(12) }
}

fun Context.hrow(): LinearLayout = LinearLayout(this).apply {
    orientation = LinearLayout.HORIZONTAL
    gravity = Gravity.CENTER_VERTICAL
}

fun Context.stepRow(n: Int, text: String): LinearLayout {
    val row = hrow()
    val badge = label("$n", 11.5f, ACCENT_TEXT, bold = true).apply {
        gravity = Gravity.CENTER
        background = pill(ORANGE, 999)
        background?.setAlpha(28)
    }
    row.addView(badge, LinearLayout.LayoutParams(dp(22), dp(22)).apply { marginEnd = dp(10) })
    row.addView(label(text, 14f, INK), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
    return row
}

fun Context.emptyState(title: String, detail: String): LinearLayout {
    val card = card()
    card.addView(label(title, 16f, INK, bold = true))
    card.addView(gapV(4))
    card.addView(label(detail, 13.5f, MUTED))
    return card
}

fun Context.statusPill(text: String, color: Int): TextView = label(text, 11.5f, color, bold = true).apply {
    setPadding(dp(9), dp(4), dp(9), dp(4))
    background = pill(color, 999).apply { alpha = 36 }
}

fun Context.input(hint: String, text: String = "", numeric: Boolean = false, mono: Boolean = false): EditText = EditText(this).apply {
    this.hint = hint
    setText(text)
    textSize = 15f
    setTextColor(INK)
    setHintTextColor(MUTED)
    if (numeric) inputType = InputType.TYPE_CLASS_NUMBER
    if (mono) typeface = Typeface.MONOSPACE
    background = pill(RAISED, 8, HAIR)
    setPadding(dp(12), dp(11), dp(12), dp(11))
    layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
}

fun Context.toggle(title: String, sub: String?, checked: Boolean, onChange: (Boolean) -> Unit): LinearLayout {
    val row = hrow()
    val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    col.addView(label(title, 15f, INK, bold = true))
    if (sub != null) col.addView(label(sub, 12.5f, MUTED))
    row.addView(col, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = dp(12) })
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
