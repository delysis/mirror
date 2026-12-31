package org.unlatching.mirror

import java.io.File
import kotlin.math.abs

fun main(args: Array<String>) {
    val root = File(args.single())
    val catalog = File(root, "Focus.tsv")
    val targets = FocusTarget.read(catalog.inputStream())
    val (header, first) = catalog.useLines { it.take(2).toList() }
    val fields = first.split('\t')
    check(targets.first().prompts == fields.subList(9, 12))
    check(targets.single { it.name == "Diaphragm" }.teachingAngle == Aspect.Below)
    check(targets.single { it.name == "Left scapula" }.teachingAngle == Aspect.Back)
    check(targets.map { it.teachingAngle }.toSet() == Aspect.entries.toSet())
    for (bad in listOf(first.substringBeforeLast('\t'), first.substringBeforeLast('\t') + "\tfront")) {
        val error = runCatching { FocusTarget.read("$header\n$bad".byteInputStream()) }.exceptionOrNull()
        check(error is IllegalArgumentException)
    }
    val guide = Guide(targets)
    val boxes = File(root, "bounds.bin").inputStream().buffered().use { stream ->
        val source = java.io.DataInputStream(stream)
        Array(175) { FloatArray(6) { source.readFloat() } }
    }
    val full = Geometry.AtlasBounds(boxes)
    for ((w,h) in listOf(320 to 480, 480 to 320, 280 to 900, 840 to 240)) {
        val scale = minOf(h / full.height, w / full.width)
        for (box in boxes) {
            check((full.center - box[4]) * scale <= h * .451f)
            check((box[5] - full.center) * scale <= h * .451f)
            for (x in 0..1) for (y in 2..3) {
                check(kotlin.math.hypot(box[x], box[y] + 90f) * scale <= w * .451f)
            }
        }
    }
    val mesh = File(root, "mesh.bin").inputStream().use { input ->
        val header = java.nio.ByteBuffer.wrap(input.readNBytes(8)).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        header.getInt(4)
    }
    check(targets.size >= 1_136 && targets.count { it.joint } >= 101)
    check(targets.map { it.kind }.toSet() == setOf("Joint", "Muscle", "Tissue", "Bone", "Organ"))
    check(guide.results("psoas RIGHT", "Pelvis").single().let { targets[it].name == "Right psoas major" })
    check(guide.results("psoas", "Head").isEmpty())
    check(guide.results("STAPES", null).size == 2)
    check(guide.results("", null).size == targets.size)
    check(guide.results("", "Feet").all { targets[it].region == "Feet" })
    check(!guide.advance(-1))
    val seen = mutableSetOf<String>()
    do {
        val target = guide.target
        check(target.prompts[guide.phase].isNotBlank())
        check(seen.add("${target.id}/${guide.phase}"))
    } while (guide.advance(1))
    check(seen.size == Guide.TOUR * 3 && guide.index == 23 && guide.phase == 2)
    repeat(seen.size - 1) { check(guide.advance(-1)) }
    check(guide.phase == 0 && guide.index == 0 && guide.touring)
    var previous: FocusView? = null
    for ((index, target) in targets.withIndex()) {
        guide.select(index, false)
        check(guide.target === target && guide.phase == 0 && !guide.touring)
        check(target.indices.size % 2 == 0)
        for (k in target.indices.indices step 2) {
            check(target.indices[k] in 0 until mesh)
            check(target.indices[k + 1] <= mesh - target.indices[k])
        }
        val sizes = List(3) { phase ->
            val view = FocusView(target, phase, false)
            check(view.openingAngle(previous) == if (phase == 0) target.teachingAngle else null)
            check(FocusView(target, phase, true).openingAngle(view) == null)
            previous = view
            view.fit(320, 480)
        }
        check(sizes[1] > sizes[0] && sizes[0] > sizes[2] && sizes[2] > 0f)
        check(abs(sizes[1] * target.radius * 2 / 320 - 0.84034f) < .001f)
    }
    check(guide.advance(1) && guide.advance(1) && !guide.advance(1))
    check(Aspect.entries.size == 6)
    println("PASS   Kotlin search, filters, ${seen.size} tour steps, ${targets.size} focus targets, teaching angles, orbit retention, mesh ranges and framing")
}
