package com.nvirya.gamepad

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.os.SystemClock
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

private data class ControlZone(
    val id: String,
    val label: String,
    val rect: RectF,
    val isCircle: Boolean,
    val buttonBit: Int = 0,
    val isLT: Boolean = false,
    val isRT: Boolean = false,
    val mouseAction: Int = 0, // 1=ESC, 2=LMB, 3=RMB
    val combo: CustomComboButton? = null
)

class GamepadSurfaceView(
    context: Context,
    private val client: UdpGamepadClient
) : View(context) {

    var config: ControllerConfig = ControllerConfig()
        set(value) {
            field = value
            rebuildGeometry()
            invalidate()
        }

    var isMouseMode: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                resetActivePointers()
                rebuildGeometry()
                invalidate()
            }
        }

    var isEditingLayout: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                resetActivePointers()
                rebuildGeometry()
                invalidate()
            }
        }

    var selectedControlId: String? = null
        set(value) {
            field = value
            invalidate()
        }

    var onSelectControlCallback: ((String?) -> Unit)? = null
    var onBeginDragCallback: (() -> Unit)? = null
    var onUpdateOffsetCallback: ((String, Float, Float) -> Unit)? = null
    var onLtHeldChangedCallback: ((Boolean) -> Unit)? = null

    // Hardware volume key overrides injected from MainActivity
    @Volatile var externalButtonMask: Int = 0
    @Volatile var externalLT: Int = 0
    @Volatile var externalRT: Int = 0

    private val zones = mutableListOf<ControlZone>()
    private var lsBaseX = 0f; private var lsBaseY = 0f; private var lsRadius = 110f
    private var rsBaseX = 0f; private var rsBaseY = 0f; private var rsRadius = 110f
    private val trackpadRect = RectF()

    // Active pointers
    private var lsPointerId = -1
    private var lsOriginX = 0f; private var lsOriginY = 0f
    private var lsKnobX = 0f; private var lsKnobY = 0f

    private var rsPointerId = -1
    private var rsOriginX = 0f; private var rsOriginY = 0f
    private var rsKnobX = 0f; private var rsKnobY = 0f

    private val buttonPointers = mutableMapOf<Int, String>()
    private val pressedIds = mutableSetOf<String>()
    private val toggledComboIds = mutableSetOf<String>()
    private val heldComboIds = mutableSetOf<String>()
    private var analogLT = 0
    private var analogRT = 0
    private var ltPointerId = -1
    private var rtPointerId = -1

    // Trackpad pointers
    private val trackpadPointers = mutableMapOf<Int, Pair<Float, Float>>()
    private var trackpadDownMs = 0L
    private var trackpadMovedPx = 0f

    // Layout editor drag state
    private var editPointerId = -1
    private var editStartX = 0f; private var editStartY = 0f
    private var editInitDx = 0f; private var editInitDy = 0f

    // Paints
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
    }
    private val safeGuidePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = Color.argb(95, 124, 92, 255)
        strokeWidth = 3f
        pathEffect = DashPathEffect(floatArrayOf(14f, 10f), 0f)
    }
    private val gridPaint = Paint().apply {
        color = Color.argb(14, 255, 255, 255)
        strokeWidth = 1.5f
    }

    private val nvViolet = Color.rgb(124, 92, 255)
    private val stealthFill = Color.rgb(28, 28, 34)
    private val density = resources.displayMetrics.density

    private val turboTicker = object : Runnable {
        override fun run() {
            if (heldComboIds.isNotEmpty() && !isMouseMode && !isEditingLayout) {
                recomputeDigitalState()
            }
            postDelayed(this, 24)
        }
    }

    init {
        post(turboTicker)
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(turboTicker)
        super.onDetachedFromWindow()
    }

    fun notifyExternalKeyChanged() {
        recomputeDigitalState()
        invalidate()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        rebuildGeometry()
    }

    private fun resetActivePointers() {
        lsPointerId = -1; rsPointerId = -1
        lsOriginX = lsBaseX; lsOriginY = lsBaseY; lsKnobX = lsBaseX; lsKnobY = lsBaseY
        rsOriginX = rsBaseX; rsOriginY = rsBaseY; rsKnobX = rsBaseX; rsKnobY = rsBaseY
        buttonPointers.clear(); pressedIds.clear(); heldComboIds.clear()
        ltPointerId = -1; rtPointerId = -1; analogLT = 0; analogRT = 0
        onLtHeldChangedCallback?.invoke(false)
        trackpadPointers.clear()
        editPointerId = -1
        client.state.resetAll()
    }

    private fun applyTransform(base: RectF, id: String): RectF {
        val t = config.transformFor(id)
        val nw = base.width() * t.scale
        val nh = base.height() * t.scale
        val cx = base.centerX() + t.dx * width
        val cy = base.centerY() + t.dy * height
        return RectF(cx - nw / 2f, cy - nh / 2f, cx + nw / 2f, cy + nh / 2f)
    }

    private fun rebuildGeometry() {
        if (width < 100 || height < 100) return
        val w = width.toFloat()
        val h = height.toFloat()
        val unit = min(h / 7.0f, 64f * density)
        val isStealth = (config.themeStyle == ControllerThemeStyle.STEALTH_MATTE)

        zones.clear()
        fun addZone(z: ControlZone) {
            if (config.transformFor(z.id).hidden && !isEditingLayout) return
            zones.add(z)
        }

        if (isMouseMode) {
            val lsRect = applyTransform(RectF(w * 0.06f, h * 0.44f, w * 0.06f + unit * 2.3f, h * 0.44f + unit * 2.3f), BuiltInControlID.LEFT_STICK)
            lsBaseX = lsRect.centerX(); lsBaseY = lsRect.centerY(); lsRadius = lsRect.width() * 0.46f
            if (lsPointerId == -1) { lsOriginX = lsBaseX; lsOriginY = lsBaseY; lsKnobX = lsBaseX; lsKnobY = lsBaseY }

            trackpadRect.set(applyTransform(RectF(w * 0.34f, h * 0.16f, w * 0.96f, h * 0.78f), BuiltInControlID.TRACKPAD))
            val btnH = unit * 0.9f
            addZone(ControlZone(BuiltInControlID.MOUSE_ESC, "ESC", applyTransform(RectF(w * 0.04f, h * 0.12f, w * 0.04f + unit * 1.9f, h * 0.12f + btnH), BuiltInControlID.MOUSE_ESC), false, mouseAction = 1))
            addZone(ControlZone(BuiltInControlID.MOUSE_LMB, "LMB", applyTransform(RectF(w * 0.34f, h * 0.82f, w * 0.63f, h * 0.82f + btnH), BuiltInControlID.MOUSE_LMB), false, mouseAction = 2))
            addZone(ControlZone(BuiltInControlID.MOUSE_RMB, "RMB", applyTransform(RectF(w * 0.66f, h * 0.82f, w * 0.95f, h * 0.82f + btnH), BuiltInControlID.MOUSE_RMB), false, mouseAction = 3))
        } else {
            val shW = if (isStealth) unit * 1.38f else unit * 1.85f
            val shH = if (isStealth) unit * 1.38f else unit * 0.92f
            val ltBase = RectF(w * 0.03f, h * 0.14f, w * 0.03f + shW, h * 0.14f + shH)
            val lbBase = if (isStealth) RectF(w * 0.16f, h * 0.17f, w * 0.16f + unit * 1.32f, h * 0.17f + unit * 1.32f)
                else RectF(w * 0.03f, h * 0.33f, w * 0.03f + shW, h * 0.33f + shH)
            val rtBase = RectF(w * 0.97f - shW, h * 0.14f, w * 0.97f, h * 0.14f + shH)
            val rbBase = if (isStealth) RectF(w * 0.84f - unit * 1.32f, h * 0.17f, w * 0.84f, h * 0.17f + unit * 1.32f)
                else RectF(w * 0.97f - shW, h * 0.33f, w * 0.97f, h * 0.33f + shH)

            addZone(ControlZone(BuiltInControlID.LT, "LT", applyTransform(ltBase, BuiltInControlID.LT), isStealth, isLT = true))
            addZone(ControlZone(BuiltInControlID.LB, "LB", applyTransform(lbBase, BuiltInControlID.LB), isStealth, buttonBit = GamepadButtons.LB))
            addZone(ControlZone(BuiltInControlID.RT, "RT", applyTransform(rtBase, BuiltInControlID.RT), isStealth, isRT = true))
            addZone(ControlZone(BuiltInControlID.RB, "RB", applyTransform(rbBase, BuiltInControlID.RB), isStealth, buttonBit = GamepadButtons.RB))

            val smallDia = unit * 0.86f
            addZone(ControlZone(BuiltInControlID.L3, "L3", applyTransform(RectF(w * 0.5f - unit * 1.65f, h * 0.28f, w * 0.5f - unit * 1.65f + smallDia, h * 0.28f + smallDia), BuiltInControlID.L3), true, buttonBit = GamepadButtons.L3))
            addZone(ControlZone(BuiltInControlID.R3, "R3", applyTransform(RectF(w * 0.5f + unit * 0.79f, h * 0.28f, w * 0.5f + unit * 0.79f + smallDia, h * 0.28f + smallDia), BuiltInControlID.R3), true, buttonBit = GamepadButtons.R3))

            if (config.showUtilityRowOnCanvas || isEditingLayout) {
                val uW = unit * 1.15f; val uH = unit * 0.64f; val uY = h * 0.56f
                addZone(ControlZone(BuiltInControlID.SELECT, "≡", applyTransform(RectF(w * 0.5f - uW * 1.65f, uY, w * 0.5f - uW * 0.65f, uY + uH), BuiltInControlID.SELECT), isStealth, buttonBit = GamepadButtons.SELECT))
                addZone(ControlZone(BuiltInControlID.MODE, "MODE", applyTransform(RectF(w * 0.5f - uW * 0.5f, uY, w * 0.5f + uW * 0.5f, uY + uH), BuiltInControlID.MODE), false, buttonBit = GamepadButtons.MODE))
                addZone(ControlZone(BuiltInControlID.START, "▶", applyTransform(RectF(w * 0.5f + uW * 0.65f, uY, w * 0.5f + uW * 1.65f, uY + uH), BuiltInControlID.START), isStealth, buttonBit = GamepadButtons.START))
            }

            val stickDia = unit * 2.35f
            val lsRect = applyTransform(RectF(w * 0.08f, h * 0.50f, w * 0.08f + stickDia, h * 0.50f + stickDia), BuiltInControlID.LEFT_STICK)
            lsBaseX = lsRect.centerX(); lsBaseY = lsRect.centerY(); lsRadius = lsRect.width() * 0.48f
            if (lsPointerId == -1) { lsOriginX = lsBaseX; lsOriginY = lsBaseY; lsKnobX = lsBaseX; lsKnobY = lsBaseY }

            val rsDia = stickDia * 0.92f
            val rsRect = applyTransform(RectF(w * 0.64f - rsDia / 2f, h * 0.56f, w * 0.64f + rsDia / 2f, h * 0.56f + rsDia), BuiltInControlID.RIGHT_STICK)
            rsBaseX = rsRect.centerX(); rsBaseY = rsRect.centerY(); rsRadius = rsRect.width() * 0.48f
            if (rsPointerId == -1) { rsOriginX = rsBaseX; rsOriginY = rsBaseY; rsKnobX = rsBaseX; rsKnobY = rsBaseY }

            // D-Pad
            val dpCx = w * 0.33f; val dpCy = h * 0.72f; val dpS = unit * 0.84f; val dpSp = unit * 0.88f
            addZone(ControlZone(BuiltInControlID.DPAD_UP, "▲", applyTransform(RectF(dpCx - dpS / 2, dpCy - dpSp - dpS / 2, dpCx + dpS / 2, dpCy - dpSp + dpS / 2), BuiltInControlID.DPAD_UP), isStealth, buttonBit = GamepadButtons.DPAD_UP))
            addZone(ControlZone(BuiltInControlID.DPAD_DOWN, "▼", applyTransform(RectF(dpCx - dpS / 2, dpCy + dpSp - dpS / 2, dpCx + dpS / 2, dpCy + dpSp + dpS / 2), BuiltInControlID.DPAD_DOWN), isStealth, buttonBit = GamepadButtons.DPAD_DOWN))
            addZone(ControlZone(BuiltInControlID.DPAD_LEFT, "◀", applyTransform(RectF(dpCx - dpSp - dpS / 2, dpCy - dpS / 2, dpCx - dpSp + dpS / 2, dpCy + dpS / 2), BuiltInControlID.DPAD_LEFT), isStealth, buttonBit = GamepadButtons.DPAD_LEFT))
            addZone(ControlZone(BuiltInControlID.DPAD_RIGHT, "▶", applyTransform(RectF(dpCx + dpSp - dpS / 2, dpCy - dpS / 2, dpCx + dpSp + dpS / 2, dpCy + dpS / 2), BuiltInControlID.DPAD_RIGHT), isStealth, buttonBit = GamepadButtons.DPAD_RIGHT))

            // ABXY Diamond
            val fCx = w * 0.86f; val fCy = h * 0.62f; val fD = unit * 1.12f; val fSp = unit * 1.06f
            val swap = config.swapABXY
            addZone(ControlZone(BuiltInControlID.Y, if (swap) "X" else "Y", applyTransform(RectF(fCx - fD / 2, fCy - fSp - fD / 2, fCx + fD / 2, fCy - fSp + fD / 2), BuiltInControlID.Y), true, buttonBit = if (swap) GamepadButtons.X else GamepadButtons.Y))
            addZone(ControlZone(BuiltInControlID.A, if (swap) "B" else "A", applyTransform(RectF(fCx - fD / 2, fCy + fSp - fD / 2, fCx + fD / 2, fCy + fSp + fD / 2), BuiltInControlID.A), true, buttonBit = if (swap) GamepadButtons.B else GamepadButtons.A))
            addZone(ControlZone(BuiltInControlID.X, if (swap) "Y" else "X", applyTransform(RectF(fCx - fSp - fD / 2, fCy - fD / 2, fCx - fSp + fD / 2, fCy + fD / 2), BuiltInControlID.X), true, buttonBit = if (swap) GamepadButtons.Y else GamepadButtons.X))
            addZone(ControlZone(BuiltInControlID.B, if (swap) "A" else "B", applyTransform(RectF(fCx + fSp - fD / 2, fCy - fD / 2, fCx + fSp + fD / 2, fCy + fD / 2), BuiltInControlID.B), true, buttonBit = if (swap) GamepadButtons.A else GamepadButtons.B))

            // Custom Combos
            config.customCombos.forEachIndexed { idx, combo ->
                val cx = w * 0.5f + (idx - config.customCombos.size / 2f) * unit * 1.45f
                val base = RectF(cx - unit * 0.65f, h * 0.78f, cx + unit * 0.65f, h * 0.78f + unit * 0.76f)
                addZone(ControlZone(combo.elementId, combo.label, applyTransform(base, combo.elementId), false, combo = combo))
            }
        }
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(if (config.oledPureBlack) Color.BLACK else Color.rgb(9, 9, 12))
        val alphaInt = (config.buttonOpacity * 255).roundToInt().coerceIn(50, 255)

        if (isEditingLayout) {
            if (config.snapToGrid) {
                val sx = width * 0.04f; val sy = height * 0.08f
                var x = sx; while (x < width) { canvas.drawLine(x, 0f, x, height.toFloat(), gridPaint); x += sx }
                var y = sy; while (y < height) { canvas.drawLine(0f, y, width.toFloat(), y, gridPaint); y += sy }
            }
            if (config.showSafeAreaGuide) {
                canvas.drawRect(24f * density, 16f * density, width - 24f * density, height - 16f * density, safeGuidePaint)
            }
        }

        if (isMouseMode) {
            drawStick(canvas, BuiltInControlID.LEFT_STICK, lsOriginX, lsOriginY, lsKnobX, lsKnobY, lsRadius, lsPointerId != -1, alphaInt)
            // Trackpad
            val tpSel = isEditingLayout && selectedControlId == BuiltInControlID.TRACKPAD
            fillPaint.color = stealthFill; fillPaint.alpha = (alphaInt * 0.6f).roundToInt()
            canvas.drawRoundRect(trackpadRect, 16f * density, 16f * density, fillPaint)
            strokePaint.color = if (tpSel) nvViolet else Color.argb((alphaInt * 0.16f).roundToInt(), 255, 255, 255)
            strokePaint.strokeWidth = if (tpSel) 3f * density else 1.2f * density
            canvas.drawRoundRect(trackpadRect, 16f * density, 16f * density, strokePaint)
            textPaint.color = Color.argb((alphaInt * 0.55f).roundToInt(), 255, 255, 255)
            textPaint.textSize = 11f * density
            canvas.drawText("TRACKPAD • 1F MOVE / TAP • 2F SCROLL", trackpadRect.centerX(), trackpadRect.centerY() + 4f * density, textPaint)
        } else {
            if (!config.transformFor(BuiltInControlID.LEFT_STICK).hidden || isEditingLayout) {
                drawStick(canvas, BuiltInControlID.LEFT_STICK, lsOriginX, lsOriginY, lsKnobX, lsKnobY, lsRadius, lsPointerId != -1, alphaInt)
            }
            if (!config.transformFor(BuiltInControlID.RIGHT_STICK).hidden || isEditingLayout) {
                drawStick(canvas, BuiltInControlID.RIGHT_STICK, rsOriginX, rsOriginY, rsKnobX, rsKnobY, rsRadius, rsPointerId != -1, alphaInt)
            }
        }

        zones.forEach { z ->
            val isHidden = config.transformFor(z.id).hidden
            val a = if (isHidden) 65 else alphaInt
            val pressed = pressedIds.contains(z.id) || (z.combo != null && toggledComboIds.contains(z.combo.id))
            val selected = isEditingLayout && selectedControlId == z.id

            fillPaint.color = if (pressed) {
                if (config.pressGlow) Color.argb((a * 0.42f).roundToInt(), 124, 92, 255)
                else Color.argb(a, 72, 72, 82)
            } else {
                Color.argb((a * 0.88f).roundToInt(), 28, 28, 34)
            }

            if (z.isCircle) {
                canvas.drawOval(z.rect, fillPaint)
            } else {
                canvas.drawRoundRect(z.rect, 14f * density, 14f * density, fillPaint)
            }

            // Analog Slide progress fill
            if (config.triggerInputMode == TriggerInputMode.ANALOG_SLIDE && (z.isLT || z.isRT)) {
                val v = if (z.isLT) analogLT else analogRT
                if (v > 0) {
                    val fillH = z.rect.height() * (v / 255f)
                    fillPaint.color = Color.argb((a * 0.45f).roundToInt(), 124, 92, 255)
                    canvas.save()
                    canvas.clipRect(z.rect.left, z.rect.bottom - fillH, z.rect.right, z.rect.bottom)
                    if (z.isCircle) canvas.drawOval(z.rect, fillPaint) else canvas.drawRoundRect(z.rect, 14f * density, 14f * density, fillPaint)
                    canvas.restore()
                }
            }

            strokePaint.color = when {
                selected -> nvViolet
                pressed && config.pressGlow -> Color.argb(a, 124, 92, 255)
                else -> Color.argb((a * 0.14f).roundToInt(), 255, 255, 255)
            }
            strokePaint.strokeWidth = when {
                selected -> 2.5f * density
                pressed -> 2f * density
                else -> 1f * density
            }
            if (z.isCircle) canvas.drawOval(z.rect, strokePaint)
            else canvas.drawRoundRect(z.rect, 14f * density, 14f * density, strokePaint)

            textPaint.color = if (pressed) Color.argb(a, 255, 255, 255) else Color.argb((a * 0.82f).roundToInt(), 220, 220, 230)
            textPaint.textSize = (if (z.label.length > 3) 10f else 12f) * density
            val fm = textPaint.fontMetrics
            val textY = z.rect.centerY() - (fm.ascent + fm.descent) / 2f
            canvas.drawText(z.label, z.rect.centerX(), textY, textPaint)
        }
    }

    private fun drawStick(canvas: Canvas, id: String, ox: Float, oy: Float, kx: Float, ky: Float, r: Float, active: Boolean, alpha: Int) {
        val selected = isEditingLayout && selectedControlId == id
        fillPaint.color = Color.argb((alpha * 0.65f).roundToInt(), 28, 28, 34)
        canvas.drawCircle(ox, oy, r, fillPaint)

        strokePaint.color = when {
            selected -> nvViolet
            active && config.pressGlow -> Color.argb((alpha * 0.8f).roundToInt(), 124, 92, 255)
            else -> Color.argb((alpha * 0.14f).roundToInt(), 255, 255, 255)
        }
        strokePaint.strokeWidth = if (selected) 2.5f * density else 1.2f * density
        canvas.drawCircle(ox, oy, r, strokePaint)

        val knobR = r * if (config.themeStyle == ControllerThemeStyle.STEALTH_MATTE) 0.24f else 0.40f
        fillPaint.color = if (active && config.pressGlow) Color.argb(alpha, 124, 92, 255) else Color.argb((alpha * 0.72f).roundToInt(), 110, 110, 122)
        canvas.drawCircle(kx, ky, knobR, fillPaint)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (isEditingLayout) return handleEditorTouch(event)

        val pad = config.hitboxPaddingDp * density
        val action = event.actionMasked
        val idx = event.actionIndex
        val pid = event.getPointerId(idx)

        when (action) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                val x = event.getX(idx); val y = event.getY(idx)
                if (isMouseMode && rectContains(trackpadRect, x, y, pad)) {
                    trackpadPointers[pid] = x to y
                    if (trackpadPointers.size == 1) {
                        trackpadDownMs = SystemClock.uptimeMillis()
                        trackpadMovedPx = 0f
                    }
                    return true
                }
                val zone = zones.lastOrNull { rectContains(it.rect, x, y, pad) }
                if (zone != null) {
                    buttonPointers[pid] = zone.id
                    pressedIds.add(zone.id)
                    if (config.hapticsEnabled) performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                    handleZoneDown(zone, pid, y)
                    recomputeDigitalState()
                    invalidate()
                    return true
                }
                val lsDist = hypot(x - lsBaseX, y - lsBaseY)
                if (lsPointerId == -1 && (lsDist <= lsRadius * 1.45f || (config.stickPositionMode != StickPositionMode.FIXED && x < width * 0.5f && y > height * 0.22f))) {
                    lsPointerId = pid
                    if (config.stickPositionMode != StickPositionMode.FIXED) { lsOriginX = x; lsOriginY = y }
                    updateStick(true, x, y)
                    invalidate()
                    return true
                }
                if (!isMouseMode) {
                    val rsDist = hypot(x - rsBaseX, y - rsBaseY)
                    if (rsPointerId == -1 && (rsDist <= rsRadius * 1.45f || (config.stickPositionMode != StickPositionMode.FIXED && x >= width * 0.5f && y > height * 0.22f))) {
                        rsPointerId = pid
                        if (config.stickPositionMode != StickPositionMode.FIXED) { rsOriginX = x; rsOriginY = y }
                        updateStick(false, x, y)
                        invalidate()
                        return true
                    }
                }
            }

            MotionEvent.ACTION_MOVE -> {
                var dirty = false
                for (i in 0 until event.pointerCount) {
                    val id = event.getPointerId(i)
                    val x = event.getX(i); val y = event.getY(i)
                    if (isMouseMode && trackpadPointers.containsKey(id)) {
                        val (px, py) = trackpadPointers[id]!!
                        val dx = x - px; val dy = y - py
                        trackpadMovedPx += hypot(dx, dy)
                        if (trackpadPointers.size >= 2) {
                            client.state.setMouseScrollStick((-dy / (14f * density)).toDouble().coerceIn(-1.0, 1.0))
                        } else {
                            val sens = config.trackpadSensitivity / density * 1.6f
                            val ix = (dx * sens).roundToInt(); val iy = (dy * sens).roundToInt()
                            if (ix != 0 || iy != 0) client.state.addMouseDelta(ix, iy)
                        }
                        trackpadPointers[id] = x to y
                        continue
                    }
                    if (id == ltPointerId && config.triggerInputMode == TriggerInputMode.ANALOG_SLIDE) {
                        zones.firstOrNull { it.isLT }?.let { z ->
                            val frac = ((z.rect.bottom - y) / z.rect.height().coerceAtLeast(1f)).coerceIn(0.15f, 1f)
                            analogLT = (frac * 255f).roundToInt(); dirty = true
                        }
                    } else if (id == rtPointerId && config.triggerInputMode == TriggerInputMode.ANALOG_SLIDE) {
                        zones.firstOrNull { it.isRT }?.let { z ->
                            val frac = ((z.rect.bottom - y) / z.rect.height().coerceAtLeast(1f)).coerceIn(0.15f, 1f)
                            analogRT = (frac * 255f).roundToInt(); dirty = true
                        }
                    } else if (id == lsPointerId) {
                        updateStick(true, x, y); dirty = true
                    } else if (id == rsPointerId) {
                        updateStick(false, x, y); dirty = true
                    }
                }
                if (dirty) {
                    recomputeDigitalState()
                    invalidate()
                }
            }

            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP, MotionEvent.ACTION_CANCEL -> {
                if (trackpadPointers.remove(pid) != null) {
                    if (trackpadPointers.isEmpty()) {
                        client.state.setMouseScrollStick(0.0)
                        if (SystemClock.uptimeMillis() - trackpadDownMs < 220L && trackpadMovedPx < 14f * density) {
                            client.state.setMouseTapActive(true)
                            client.sendImmediate()
                            postDelayed({
                                client.state.setMouseTapActive(false)
                                client.sendImmediate()
                            }, 50L)
                        }
                    }
                    return true
                }
                val zid = buttonPointers.remove(pid)
                if (zid != null && !buttonPointers.containsValue(zid)) {
                    pressedIds.remove(zid)
                    zones.firstOrNull { it.id == zid }?.let { handleZoneUp(it, pid) }
                }
                if (pid == lsPointerId) {
                    lsPointerId = -1; lsOriginX = lsBaseX; lsOriginY = lsBaseY; lsKnobX = lsBaseX; lsKnobY = lsBaseY
                    if (isMouseMode) client.state.setMouseScrollStick(0.0) else client.state.setLeftStick(0, 0)
                }
                if (pid == rsPointerId) {
                    rsPointerId = -1; rsOriginX = rsBaseX; rsOriginY = rsBaseY; rsKnobX = rsBaseX; rsKnobY = rsBaseY
                    client.state.setRightStick(0, 0)
                }
                recomputeDigitalState()
                invalidate()
            }
        }
        return true
    }

    private fun updateStick(isLeft: Boolean, x: Float, y: Float) {
        val r = if (isLeft) lsRadius else rsRadius
        var ox = if (isLeft) lsOriginX else rsOriginX
        var oy = if (isLeft) lsOriginY else rsOriginY
        var dx = x - ox; var dy = y - oy
        var dist = hypot(dx, dy)

        if (config.stickPositionMode == StickPositionMode.DYNAMIC && dist > r) {
            val excess = dist - r
            ox += (dx / dist) * excess; oy += (dy / dist) * excess
            if (isLeft) { lsOriginX = ox; lsOriginY = oy } else { rsOriginX = ox; rsOriginY = oy }
            dx = x - ox; dy = y - oy; dist = r
        }

        val clamped = min(dist, r)
        val angle = atan2(dy, dx)
        val kx = ox + cos(angle) * clamped
        val ky = oy + sin(angle) * clamped
        if (isLeft) { lsKnobX = kx; lsKnobY = ky } else { rsKnobX = kx; rsKnobY = ky }

        val rawX = ((kx - ox) / r.coerceAtLeast(1f)).toDouble()
        val rawY = ((ky - oy) / r.coerceAtLeast(1f)).toDouble()
        if (isMouseMode && isLeft) {
            client.state.setMouseScrollStick(rawY)
            return
        }
        val curve = if (isLeft) config.leftStickCurve else config.rightStickCurve
        val (sx, sy) = curve.evaluate(rawX, rawY)
        val ix = (sx * 32767.0).roundToInt().coerceIn(-32767, 32767).toShort()
        val iy = (sy * 32767.0).roundToInt().coerceIn(-32767, 32767).toShort()
        if (isLeft) client.state.setLeftStick(ix, iy) else client.state.setRightStick(ix, iy)
    }

    private fun handleZoneDown(z: ControlZone, pid: Int, y: Float) {
        when (z.mouseAction) {
            1 -> { client.state.setMouseEsc(true); client.sendImmediate(); return }
            2 -> { client.state.setMouseLeft(true); client.sendImmediate(); return }
            3 -> { client.state.setMouseRight(true); client.sendImmediate(); return }
        }
        if (z.isLT) {
            ltPointerId = pid
            onLtHeldChangedCallback?.invoke(true)
            analogLT = if (config.triggerInputMode == TriggerInputMode.ANALOG_SLIDE) {
                (((z.rect.bottom - y) / z.rect.height().coerceAtLeast(1f)).coerceIn(0.25f, 1f) * 255f).roundToInt()
            } else 255
            return
        }
        if (z.isRT) {
            rtPointerId = pid
            analogRT = if (config.triggerInputMode == TriggerInputMode.ANALOG_SLIDE) {
                (((z.rect.bottom - y) / z.rect.height().coerceAtLeast(1f)).coerceIn(0.25f, 1f) * 255f).roundToInt()
            } else 255
            return
        }
        z.combo?.let { c ->
            when (c.mode) {
                ComboTriggerMode.PRESS -> {
                    heldComboIds.add(c.id)
                    postDelayed({ heldComboIds.remove(c.id); recomputeDigitalState(); invalidate() }, 90L)
                }
                ComboTriggerMode.HOLD, ComboTriggerMode.TURBO -> heldComboIds.add(c.id)
                ComboTriggerMode.TOGGLE -> {
                    if (!toggledComboIds.remove(c.id)) toggledComboIds.add(c.id)
                }
            }
        }
    }

    private fun handleZoneUp(z: ControlZone, pid: Int) {
        when (z.mouseAction) {
            1 -> { client.state.setMouseEsc(false); client.sendImmediate(); return }
            2 -> { client.state.setMouseLeft(false); client.sendImmediate(); return }
            3 -> { client.state.setMouseRight(false); client.sendImmediate(); return }
        }
        if (z.isLT && pid == ltPointerId) {
            ltPointerId = -1; analogLT = 0; onLtHeldChangedCallback?.invoke(false)
        }
        if (z.isRT && pid == rtPointerId) {
            rtPointerId = -1; analogRT = 0
        }
        z.combo?.let { heldComboIds.remove(it.id) }
    }

    private fun recomputeDigitalState() {
        if (isMouseMode) return
        var mask = externalButtonMask
        var lt = maxOf(analogLT, externalLT)
        var rt = maxOf(analogRT, externalRT)

        pressedIds.forEach { id ->
            zones.firstOrNull { it.id == id }?.let { if (it.buttonBit != 0) mask = mask or it.buttonBit }
        }
        val nowSec = SystemClock.uptimeMillis() / 1000.0
        config.customCombos.forEach { c ->
            val active = when (c.mode) {
                ComboTriggerMode.PRESS, ComboTriggerMode.HOLD -> heldComboIds.contains(c.id)
                ComboTriggerMode.TOGGLE -> toggledComboIds.contains(c.id)
                ComboTriggerMode.TURBO -> heldComboIds.contains(c.id) && (((nowSec * c.turboHz * 2.0).toInt()) % 2 == 0)
            }
            if (active) {
                mask = mask or c.buttonMask
                if (c.includeLT) lt = 255
                if (c.includeRT) rt = 255
            }
        }
        if (client.state.setGamepadDigitalState(mask, lt, rt)) {
            client.sendImmediate()
        }
    }

    private fun handleEditorTouch(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val x = event.x; val y = event.y
                val hitId = zones.lastOrNull { rectContains(it.rect, x, y, 10f * density) }?.id
                    ?: if (hypot(x - lsBaseX, y - lsBaseY) <= lsRadius * 1.15f) BuiltInControlID.LEFT_STICK
                    else if (!isMouseMode && hypot(x - rsBaseX, y - rsBaseY) <= rsRadius * 1.15f) BuiltInControlID.RIGHT_STICK
                    else if (isMouseMode && trackpadRect.contains(x, y)) BuiltInControlID.TRACKPAD
                    else null

                selectedControlId = hitId
                onSelectControlCallback?.invoke(hitId)
                if (hitId != null) {
                    editPointerId = event.getPointerId(0)
                    editStartX = x; editStartY = y
                    val t = config.transformFor(hitId)
                    editInitDx = t.dx; editInitDy = t.dy
                    onBeginDragCallback?.invoke()
                }
                invalidate()
            }
            MotionEvent.ACTION_MOVE -> {
                val id = selectedControlId ?: return true
                if (editPointerId != -1) {
                    val dx = editInitDx + (event.x - editStartX) / width.coerceAtLeast(1)
                    val dy = editInitDy + (event.y - editStartY) / height.coerceAtLeast(1)
                    onUpdateOffsetCallback?.invoke(id, dx, dy)
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                editPointerId = -1
            }
        }
        return true
    }

    private fun rectContains(r: RectF, x: Float, y: Float, pad: Float): Boolean =
        x >= r.left - pad && x <= r.right + pad && y >= r.top - pad && y <= r.bottom + pad
}
