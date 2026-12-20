package org.unlatching.mirror

import java.text.Normalizer
import java.util.Locale
import kotlin.math.PI

/** Atlas coordinates are millimetres. Mesh runs count indices, never bytes. */
internal class FocusTarget private constructor(
    val id: String,
    val region: String,
    val kind: String,
    val name: String,
    @JvmField val indices: IntArray,
    @JvmField val x: Float,
    @JvmField val y: Float,
    @JvmField val z: Float,
    @JvmField val radius: Float,
    val prompts: List<String>,
    val teachingAngle: Aspect
) {
    @JvmField val joint = kind == "Joint"
    private val terms = normalized("$name $region $kind")

    fun matches(words: List<String>): Boolean = words.all { it in terms }

    companion object {
        private val accents = Regex("\\p{M}+")
        private val separators = Regex("[^\\p{L}\\p{N}]+")
        private fun normalized(text: String) =
            Normalizer.normalize(text.lowercase(Locale.ROOT), Normalizer.Form.NFD).replace(accents, "")

        fun words(text: String): List<String> = normalized(text).split(separators).filter { it.isNotEmpty() }

        private const val HEADER = "id\tregion\tkind\tname\tranges\tx\ty\tz\tradius\tlocate\tinhabit\tintegrate\tview"

        fun read(input: java.io.InputStream): List<FocusTarget> = input.bufferedReader().use { reader ->
            require(reader.readLine() == HEADER) { "Unexpected focus columns" }
            reader.lineSequence().filter { it.isNotBlank() }.map { line ->
                val c = line.split('\t')
                require(c.size == 13 && c.none { it.isBlank() }) { "Incomplete focus row ${c.first()}" }
                val runs = c[4].split(',').flatMap { token ->
                    val pair = token.split(':').map { it.toInt() }
                    require(pair.size == 2 && pair[0] >= 0 && pair[1] > 0 && pair.all { it % 3 == 0 })
                    pair
                }.toIntArray()
                val position = c.subList(5, 9).map { it.toFloat() }
                require(position.all { it.isFinite() } && position[3] > 0)
                FocusTarget(c[0], c[1], c[2], c[3], runs,
                    position[0], position[1], position[2], position[3], c.subList(9, 12), Aspect.valueOf(c[12]))
            }.toList()
        }
    }
}

/** Immutable render state. One volatile handoff updates the marker, scale and selection together. */
internal class FocusView(
    @JvmField val target: FocusTarget,
    @JvmField val phase: Int,
    @JvmField val isolated: Boolean
) {
    // First place the structure in its immediate neighborhood, then move in
    // and finally widen to include the region again.
    val framing = when (phase) {
        0 -> 3.6f
        1 -> 2.38f
        else -> 5.5f
    }

    fun fit(width: Int, height: Int): Float = minOf(width, height) / (target.radius * framing)

    // Keep the user's orbit across prompts, Solo, and reselecting the same structure.
    fun openingAngle(previous: FocusView?): Aspect? =
        if (previous?.target === target) null else target.teachingAngle
}

internal enum class Aspect(val yaw: Float, val pitch: Float = 0f) {
    Front(0f), Left((PI / 2).toFloat()), Back(PI.toFloat()),
    Right((-PI / 2).toFloat()), Above(0f, (PI / 2).toFloat()), Below(0f, (-PI / 2).toFloat())
}

/** Explicit pacing so a short prompt can be held for as long as needed. */
internal class Guide(val targets: List<FocusTarget>) {
    companion object {
        const val TOUR = 24
        val phases = listOf("Locate", "Inhabit", "Integrate")
    }

    init {
        require(targets.size >= TOUR)
        require(targets.map { it.id }.distinct().size == targets.size)
    }

    var index = 0
        private set
    var phase = 0
        private set
    var touring = true
        private set
    val total: Int get() = if (touring) TOUR else targets.size
    val target: FocusTarget get() = targets[index]

    fun select(i: Int, tour: Boolean, step: Int = 0) {
        require(i in targets.indices && (!tour || i < TOUR) && step in phases.indices)
        touring = tour
        index = i
        phase = step
    }

    fun advance(delta: Int): Boolean {
        val ordinal = (index * phases.size + phase) + delta
        if (ordinal !in 0 until total * phases.size) return false
        select(ordinal / phases.size, touring, ordinal % phases.size)
        return true
    }

    fun results(text: String, region: String?): List<Int> {
        val words = FocusTarget.words(text)
        return targets.indices.filter {
            val t = targets[it]
            (region == null || t.region == region) && t.matches(words)
        }
    }
}
