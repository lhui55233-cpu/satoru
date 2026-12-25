package app.satoru.phone

import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.Window
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import app.satoru.R
import app.satoru.i18n.AppStrings
import app.satoru.phone.a11y.injectGuard

/** Fixed application chrome; request text is never parsed as markup, links or actions. */
internal object PhonePromptUi {
    fun title(ctx: Context, kind: PromptKind): String = AppStrings.get(ctx, when (kind) {
        PromptKind.APPROVAL -> R.string.phone_prompt_approval_title
        PromptKind.REVIEW -> R.string.phone_prompt_review_title
        PromptKind.NATIVE_CONFIRM -> R.string.phone_prompt_native_title
        PromptKind.HANDOFF -> R.string.phone_prompt_handoff_title
    })

    /** The card's title: a handoff behind a hard rule names the rule (「密码和验证码需要你来输入」). */
    fun title(ctx: Context, content: PromptContent): String =
        if (content.native?.danger == true) AppStrings.get(ctx, R.string.phone_prompt_danger_title)
        else content.cause?.let { "Satoru · " + handoffCause(ctx, it) } ?: title(ctx, content.kind)

    fun handoffCause(ctx: Context, cause: HandoffCause): String = AppStrings.get(ctx, when (cause) {
        HandoffCause.SECRET -> R.string.overlay_handoff_secret
        HandoffCause.SYSTEM -> R.string.overlay_handoff_system
        HandoffCause.DENY_LIST -> R.string.overlay_handoff_deny_list
    })

    fun label(ctx: Context, choice: PromptChoice): String = AppStrings.get(ctx, when (choice) {
        PromptChoice.ALLOW_ONCE -> R.string.phone_prompt_allow_once
        PromptChoice.ALLOW_TASK -> R.string.phone_prompt_allow_task
        PromptChoice.ALLOW_APP -> R.string.phone_prompt_allow_app
        PromptChoice.ALLOW_VISUAL -> R.string.phone_prompt_allow_visual
        PromptChoice.REJECT -> R.string.phone_prompt_reject
        PromptChoice.OPEN -> R.string.phone_prompt_open
        PromptChoice.LATER -> R.string.phone_prompt_later
        PromptChoice.STOP -> R.string.phone_prompt_stop
        PromptChoice.CONTINUE -> R.string.phone_prompt_continue
    })

    fun card(ctx: Context, p: PromptPresentation): View {
        val dark = ctx.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val bg = if (dark) 0xFF262320.toInt() else 0xFFFAF7F2.toInt()
        val ink = if (dark) 0xFFF0EAE2.toInt() else 0xFF2B2620.toInt()
        val muted = if (dark) 0xFFB8AEA2.toInt() else 0xFF7A7064.toInt()
        val well = if (dark) 0xFF1E1B18.toInt() else 0xFFF1EAE0.toInt()
        val accent = if (dark) 0xFFD97757.toInt() else 0xFFC15F3C.toInt()
        val onAccent = Color.WHITE
        val main = Handler(Looper.getMainLooper())
        val card = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(ctx, 20), dp(ctx, 18), dp(ctx, 20), dp(ctx, 18))
            background = GradientDrawable().apply { setColor(bg); cornerRadius = dp(ctx, 24).toFloat() }
            filterTouchesWhenObscured = true
        }
        card.addView(TextView(ctx).apply {
            text = title(ctx, p.ticket.content)
            textSize = 13f; setTextColor(muted); typeface = Typeface.DEFAULT_BOLD
            setPadding(0, 0, 0, dp(ctx, 10))
        })
        val danger = p.ticket.content.native?.danger == true
        if (danger) {
            val red = if (dark) 0xFFFF8A80.toInt() else 0xFFB3261E.toInt()
            card.addView(LinearLayout(ctx).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(ctx, 14), dp(ctx, 12), dp(ctx, 14), dp(ctx, 12))
                background = GradientDrawable().apply {
                    setColor(if (dark) 0xFF3A1714.toInt() else 0xFFFDECEA.toInt())
                    cornerRadius = dp(ctx, 16).toFloat(); setStroke(dp(ctx, 1), red)
                }
                addView(TextView(ctx).apply {
                    text = AppStrings.get(ctx, R.string.phone_prompt_danger_banner)
                    textSize = 16f; setTextColor(red); typeface = Typeface.DEFAULT_BOLD
                })
                addView(TextView(ctx).apply {
                    text = AppStrings.get(ctx, R.string.phone_prompt_danger_body)
                    textSize = 13f; setTextColor(red); setLineSpacing(0f, 1.3f)
                    setPadding(0, dp(ctx, 4), 0, 0)
                })
            }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(ctx, 12) })
        }
        // Keep attribution outside the scroll area, including short landscape windows/large text.
        val content = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        val prompt = p.ticket.content
        if (prompt.summary != null) {
            content.addView(TextView(ctx).apply {
                text = prompt.summary
                textSize = 19f; setTextColor(ink); typeface = Typeface.DEFAULT_BOLD; setLineSpacing(0f, 1.25f)
                setPadding(0, 0, 0, dp(ctx, 6))
            })
            prompt.reason?.let { reason ->
                content.addView(TextView(ctx).apply {
                    text = reason
                    textSize = 14f; setTextColor(muted); setLineSpacing(0f, 1.3f)
                    setPadding(0, 0, 0, dp(ctx, 12))
                })
            }
            // 完整命令折叠:默认只露摘要,点开才看全文,不删不截。
            val full = TextView(ctx).apply {
                text = prompt.text
                textSize = 12f; setTextColor(muted); typeface = Typeface.MONOSPACE; setLineSpacing(0f, 1.3f)
                setPadding(dp(ctx, 12), dp(ctx, 10), dp(ctx, 12), dp(ctx, 10))
                background = GradientDrawable().apply { setColor(well); cornerRadius = dp(ctx, 14).toFloat() }
                visibility = View.GONE
            }
            val toggle = TextView(ctx).apply {
                text = AppStrings.get(ctx, R.string.phone_prompt_expand)
                textSize = 13f; setTextColor(accent); typeface = Typeface.DEFAULT_BOLD
                setPadding(0, dp(ctx, 4), 0, dp(ctx, 12))
                isClickable = true; filterTouchesWhenObscured = true
                setOnClickListener {
                    val show = full.visibility != View.VISIBLE
                    full.visibility = if (show) View.VISIBLE else View.GONE
                    text = AppStrings.get(ctx, if (show) R.string.phone_prompt_collapse else R.string.phone_prompt_expand)
                }
            }
            content.addView(toggle)
            content.addView(full, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(ctx, 12) })
        } else {
            content.addView(TextView(ctx).apply {
                text = prompt.text
                textSize = 16f; setTextColor(ink); setLineSpacing(0f, 1.2f)
                setPadding(0, 0, 0, dp(ctx, 12))
            })
        }
        val time = TextView(ctx).apply { textSize = 12f; setTextColor(muted); setPadding(0, 0, 0, dp(ctx, 12)) }
        content.addView(time)
        val tick = object : Runnable {
            override fun run() {
                if (!p.live) return
                time.text = AppStrings.get(ctx, R.string.phone_prompt_remaining, ((p.ticket.remainingMs + 999) / 1000).toInt())
                main.postDelayed(this, 500)
            }
        }
        tick.run()
        p.ticket.onFinished { main.removeCallbacks(tick) }
        val armedAt = SystemClock.elapsedRealtime() + 600
        fun outlined(b: TextView) = b.apply {
            textSize = 15f; typeface = Typeface.DEFAULT_BOLD; setTextColor(ink)
            minimumHeight = dp(ctx, 48); minimumWidth = dp(ctx, 48)
            setPadding(dp(ctx, 16), dp(ctx, 10), dp(ctx, 16), dp(ctx, 10))
            background = RippleDrawable(ColorStateList.valueOf(if (dark) 0x22D97757 else 0x22C15F3C),
                GradientDrawable().apply { cornerRadius = dp(ctx, 16).toFloat(); setColor(bg); setStroke(dp(ctx, 1), muted) }, null)
        }
        p.ticket.content.takeover?.let { takeover ->
            content.addView(takeOverButton(ctx, p, takeover, armedAt, main, ::outlined), LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(ctx, 8) })
        }
        fun choiceButton(choice: PromptChoice): PromptButton {
            val primary = choice in setOf(PromptChoice.ALLOW_ONCE, PromptChoice.ALLOW_APP, PromptChoice.ALLOW_VISUAL,
                PromptChoice.OPEN, PromptChoice.CONTINUE)
            val tonal = choice == PromptChoice.ALLOW_TASK
            return PromptButton(ctx, armedAt) { p.live }.apply {
                text = if (danger && choice == PromptChoice.ALLOW_ONCE)
                    AppStrings.get(ctx, R.string.phone_prompt_danger_authorize) else label(ctx, choice)
                textSize = 15f; typeface = Typeface.DEFAULT_BOLD
                setTextColor(if (primary) onAccent else if (tonal) accent else ink)
                minimumHeight = dp(ctx, 50); minimumWidth = dp(ctx, 48)
                setPadding(dp(ctx, 16), dp(ctx, 10), dp(ctx, 16), dp(ctx, 10))
                background = RippleDrawable(ColorStateList.valueOf(if (dark) 0x22D97757 else 0x22C15F3C),
                    GradientDrawable().apply {
                        cornerRadius = dp(ctx, 16).toFloat()
                        setColor(if (danger && primary) 0xFFB3261E.toInt()
                            else if (primary) accent else if (tonal) well else bg)
                        if (!primary && !tonal) setStroke(dp(ctx, 1), muted)
                    }, null)
                setOnClickListener { p.choose(choice) }
            }
        }
        val choices = p.ticket.content.choices
        if (p.ticket.content.kind == PromptKind.APPROVAL) {
            // 取消 / 允许一次并排,本任务都允许降为下方整行,避免误触批量授权。
            val row = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
            for (choice in listOf(PromptChoice.REJECT, PromptChoice.ALLOW_ONCE)) {
                if (choice !in choices) continue
                row.addView(choiceButton(choice), LinearLayout.LayoutParams(0,
                    LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    if (choice == PromptChoice.ALLOW_ONCE) leftMargin = dp(ctx, 12)
                })
            }
            content.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(ctx, 4) })
            if (PromptChoice.ALLOW_TASK in choices) {
                content.addView(choiceButton(PromptChoice.ALLOW_TASK),
                    LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(ctx, 10) })
            }
        } else {
            for (choice in choices) {
                content.addView(choiceButton(choice), LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(ctx, 8) })
            }
        }
        val max = (ctx.resources.displayMetrics.heightPixels * 0.72).toInt().coerceAtLeast(dp(ctx, 80))
        card.addView(object : ScrollView(ctx) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val limit = minOf(max, if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED) max else MeasureSpec.getSize(heightMeasureSpec))
                super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(limit, MeasureSpec.AT_MOST))
            }
        }.apply { addView(content); isFillViewport = false },
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT))
        return card
    }

    fun showDialog(activity: Activity, p: PromptPresentation): (() -> Unit)? {
        if (!p.live || activity.isFinishing || activity.isDestroyed || !AppVisibility.isResumed(activity)) return null
        val dialog = Dialog(activity)
        return try {
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
            dialog.setContentView(card(activity, p))
            dialog.setCanceledOnTouchOutside(false)
            dialog.setOnCancelListener { p.dismiss() }
            dialog.window?.apply {
                setBackgroundDrawableResource(android.R.color.transparent)
                addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            dialog.show()
            dialog.window?.setLayout(minOf(activity.resources.displayMetrics.widthPixels - dp(activity, 24), dp(activity, 472)),
                WindowManager.LayoutParams.WRAP_CONTENT)
            if (!p.markShown()) { dialog.dismiss(); null } else ({ runCatching { dialog.dismiss() } })
        } catch (_: Exception) {
            runCatching { dialog.dismiss() }
            null
        }
    }

    /**
     * 在主屏接手: moves the app kept on the background screen to the main screen. The card stays,
     * so Continue still ends the handoff; the button reports the move and then steps aside.
     */
    private fun takeOverButton(ctx: Context, p: PromptPresentation, takeover: HandoffTakeover, armedAt: Long, main: Handler,
                               style: (TextView) -> TextView): View {
        val idle = AppStrings.get(ctx, R.string.overlay_take_over)
        lateinit var button: PromptButton
        fun ready() { button.text = idle; button.isEnabled = true; button.alpha = 1f }
        fun answered(reply: Map<String, Any?>?) {
            if (!p.live) return
            when (reply?.get("state")) {
                "moved" -> {
                    val pkg = (reply?.get("packageName") as? String)?.takeIf { reply?.get("foregroundConfirmed") == true }
                    button.text = if (pkg == null) AppStrings.get(ctx, R.string.overlay_took_over_unconfirmed)
                        else AppStrings.get(ctx, R.string.overlay_took_over, PhoneControl.peek()?.label(pkg) ?: pkg)
                    button.isEnabled = false; button.alpha = 0.7f
                }
                // An earlier request is still moving it; let that one finish before offering again.
                "pending" -> main.postDelayed({ if (p.live) ready() }, 3_000)
                else -> { ready(); button.text = AppStrings.get(ctx, R.string.overlay_take_over_failed) }
            }
        }
        button = PromptButton(ctx, armedAt) { p.live }.apply {
            text = idle
            style(this)
            setOnClickListener {
                val control = PhoneControl.peek()
                if (!isEnabled || control == null) return@setOnClickListener
                isEnabled = false; alpha = 0.55f
                text = AppStrings.get(ctx, R.string.overlay_taking_over)
                // The move waits for the task's own lane; keep it off the main thread.
                Thread({
                    try { control.takeOverBackgroundTask(takeover.owner.taskId, takeover) { reply -> main.post { answered(reply) } } }
                    catch (_: Exception) { main.post { answered(null) } }
                }, "dsh-take-over").apply { isDaemon = true }.start()
            }
        }
        return button
    }

    private fun dp(ctx: Context, value: Int) = (ctx.resources.displayMetrics.density * value).toInt()

    /** Same injected/obscured-input boundary as ControlOverlay, also used by the Activity fallback. */
    internal class PromptButton(ctx: Context, private val armedAt: Long, private val live: () -> Boolean) : TextView(ctx) {
        private val a11y = ctx.getSystemService(AccessibilityManager::class.java)
        private var rejected = false
        init { filterTouchesWhenObscured = true; isClickable = true; isFocusable = true; gravity = Gravity.CENTER }

        override fun dispatchTouchEvent(event: MotionEvent): Boolean {
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                rejected = !PromptInputPolicy.allows(SystemClock.elapsedRealtime(), armedAt, live(), injectGuard.active(),
                    event.flags and (MotionEvent.FLAG_WINDOW_IS_OBSCURED or MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED) != 0)
            }
            if (rejected) {
                if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) isPressed = false
                return true
            }
            return super.dispatchTouchEvent(event)
        }

        override fun performClick(): Boolean {
            if (!PromptInputPolicy.allows(SystemClock.elapsedRealtime(), armedAt, live(), injectGuard.active(), false)) return false
            return super.performClick()
        }

        override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
            if ((action == AccessibilityNodeInfo.ACTION_CLICK || action == AccessibilityNodeInfo.ACTION_LONG_CLICK) &&
                (!live() || SystemClock.elapsedRealtime() < armedAt || injectGuard.active() || !a11y.isTouchExplorationEnabled)) return false
            return super.performAccessibilityAction(action, arguments)
        }
    }
}
