package org.unlatching.mirror

import java.io.File
import kotlin.math.abs

fun main(args: Array<String>) {
    val root = File(args.single())
    val targets = FocusTarget.read(File(root, "Focus.tsv").inputStream())
    val guide = Guide(targets)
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
    for ((index, target) in targets.withIndex()) {
        guide.select(index, false)
        check(guide.target === target && guide.phase == 0 && !guide.touring)
        check(target.indices.size % 2 == 0)
        for (k in target.indices.indices step 2) {
            check(target.indices[k] in 0 until mesh)
            check(target.indices[k + 1] <= mesh - target.indices[k])
        }
        val sizes = List(3) { phase -> FocusView(target, phase, false).fit(320, 480) }
        check(sizes[1] > sizes[0] && sizes[0] > sizes[2] && sizes[2] > 0f)
        check(abs(sizes[1] * target.radius * 2 / 320 - 0.84034f) < .001f)
    }
    check(guide.advance(1) && guide.advance(1) && !guide.advance(1))
    check(Aspect.entries.size == 6)
    println("PASS   Kotlin search, filters, ${seen.size} tour steps, ${targets.size} focus targets, mesh ranges and framing")
}
