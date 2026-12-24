package org.ufb

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import kotlin.math.sqrt

/**
 * Opens feedback when someone shakes the device. It needs no permission, and does nothing until
 * [start]. Keep a visible way to open feedback too.
 *
 * Call [start] in `onResume` and [stop] in `onPause`, so that the sensor rests while the app is
 * in the background.
 *
 * @param open Opens feedback. Runs on the main thread.
 */
class ShakeToFeedback(context: Context, private val open: Runnable) {
    private val sensors = context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private var listener: SensorEventListener? = null

    /** Returns false if the device can't sense motion. */
    fun start(): Boolean {
        stop()
        val sensors = sensors ?: return false
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return false
        val shakes = Shakes()
        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                val (x, y, z) = event.values
                // A reading can still arrive just after stop().
                if (shakes.add(event.timestamp / 1e6, x, y, z) && listener === this) open.run()
            }

            override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit
        }
        if (!sensors.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_GAME)) return false
        this.listener = listener
        return true
    }

    fun stop() {
        listener?.let { sensors?.unregisterListener(it) }
        listener = null
    }
}

/** Recognizes a shake from acceleration in m/s², with gravity. Keep it in step with web/shake.js. */
internal class Shakes {
    private var time = Double.NaN
    private var gravity = DoubleArray(3)
    private var averaged = 0.0
    private var direction = DoubleArray(3)
    private val swings = ArrayDeque<Double>()
    private var quietUntil = Double.NEGATIVE_INFINITY

    /** Returns true once per shake. The time is in milliseconds. */
    fun add(now: Double, x: Float, y: Float, z: Float): Boolean {
        val reading = doubleArrayOf(x.toDouble(), y.toDouble(), z.toDouble())
        val elapsed = now - time
        time = now
        if (elapsed.isNaN() || elapsed > 500) {
            gravity = reading
            averaged = 0.0
            swings.clear()
            return false
        }
        if (elapsed <= 0) return false
        // An average over about half a second keeps gravity and drops the shaking.
        averaged = minOf(500.0, averaged + elapsed)
        for (i in 0..2) gravity[i] += (reading[i] - gravity[i]) * elapsed / (averaged + elapsed)
        val push = DoubleArray(3) { reading[it] - gravity[it] }
        val strength = sqrt(push.sumOf { it * it })
        if (strength < FORCE) return false
        if (now < quietUntil) {
            // The same shake is still going.
            quietUntil = now + QUIET
            return false
        }
        val unit = DoubleArray(3) { push[it] / strength }
        while (swings.isNotEmpty() && now - swings.first() > WITHIN) swings.removeFirst()
        if (swings.isNotEmpty()) {
            val turned = (0..2).sumOf { unit[it] * direction[it] } < -0.5
            if (!turned || now - swings.last() < APART) return false
        }
        direction = unit
        swings.addLast(now)
        if (swings.size < NEEDED) return false
        swings.clear()
        quietUntil = now + QUIET
        return true
    }

    private companion object {
        // More than free fall, which is as hard as a runner's phone can move downward.
        const val FORCE = 14.0
        const val NEEDED = 4
        const val WITHIN = 1000.0
        const val QUIET = 1000.0
        // A phone put down hard rings faster than a hand can move.
        const val APART = 50.0
    }
}
