package app.satoru.phone

import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import android.widget.TextView
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 苹果式悬浮球读屏：AI 请求读屏先经同意卡，同意后悬浮球出现；
 * 她到了要看的页面点球，才在那一刻真正读屏。长按球取消，超时取消。
 * 需要悬浮窗权限（SYSTEM_ALERT_WINDOW，桌宠已在用同一权限）；
 * 没权限返回 false，调用方按拒绝处理，不偷偷直读。
 *
 * 长按在触摸监听里自己判：监听返回 true 会吃掉 View 的长按检测，
 * 单独挂 setOnLongClickListener 永远不会触发，球就删不掉。
 */
object ScreenShareBall {
    private const val LONG_PRESS_MS = 500L

    /** Blocks the calling worker until tap / long-press / timeout. */
    fun awaitTap(context: Context, timeoutMs: Long = 120_000): Boolean {
        val app = context.applicationContext
        if (!Settings.canDrawOverlays(app)) return false
        val latch = CountDownLatch(1)
        val accepted = AtomicBoolean(false)
        val main = Handler(Looper.getMainLooper())
        var ball: TextView? = null
        val wm = app.getSystemService(WindowManager::class.java) ?: return false

        // 撤球只做一次：点按/长按当场撤，超时与调用方被打断走 finally 兜底，
        // 不留删不掉的孤儿球。
        val removed = AtomicBoolean(false)
        fun removeBall() {
            if (!removed.compareAndSet(false, true)) return
            main.post { ball?.let { runCatching { wm.removeView(it) } } }
        }

        main.post {
            val density = app.resources.displayMetrics.density
            val size = (72 * density).toInt()
            val view = TextView(app).apply {
                text = "共享屏幕\n长按取消"
                textSize = 12f
                setTextColor(Color.WHITE)
                gravity = Gravity.CENTER
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(0xE6C96F4A.toInt())
                    setStroke((2 * density).toInt(), Color.WHITE)
                }
                elevation = 12 * density
            }
            var downX = 0f; var downY = 0f; var moved = false; var longPressed = false
            val longPress = Runnable {
                if (!moved) {
                    longPressed = true
                    accepted.set(false)
                    removeBall()
                    latch.countDown()
                }
            }
            val params = WindowManager.LayoutParams(
                size, size,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.END or Gravity.CENTER_VERTICAL
                x = (12 * density).toInt()
            }
            view.setOnTouchListener { v, e ->
                when (e.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        downX = e.rawX; downY = e.rawY; moved = false; longPressed = false
                        main.postDelayed(longPress, LONG_PRESS_MS)
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = e.rawX - downX; val dy = e.rawY - downY
                        if (dx * dx + dy * dy > 400) {
                            moved = true
                            main.removeCallbacks(longPress)
                            params.x = (params.x - dx.toInt()).coerceAtLeast(0)
                            params.y += dy.toInt()
                            downX = e.rawX; downY = e.rawY
                            runCatching { wm.updateViewLayout(v, params) }
                        }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        main.removeCallbacks(longPress)
                        if (!moved && !longPressed) {
                            accepted.set(true)
                            removeBall()
                            latch.countDown()
                        }
                        true
                    }
                    MotionEvent.ACTION_CANCEL -> {
                        main.removeCallbacks(longPress)
                        true
                    }
                    else -> false
                }
            }
            ball = view
            runCatching { wm.addView(view, params) }
                .onFailure { latch.countDown() }
        }
        try {
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } finally {
            removeBall()
        }
        return accepted.get()
    }
}
