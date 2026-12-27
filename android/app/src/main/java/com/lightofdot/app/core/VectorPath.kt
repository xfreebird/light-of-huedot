package com.lightofdot.app.core

/** One drawing instruction of an outline, in the drawing's own units. */
sealed interface VectorCommand {
    data class MoveTo(val x: Float, val y: Float) : VectorCommand
    data class LineTo(val x: Float, val y: Float) : VectorCommand
    data class QuadTo(val cx: Float, val cy: Float, val x: Float, val y: Float) : VectorCommand
    data class CubicTo(
        val c1x: Float,
        val c1y: Float,
        val c2x: Float,
        val c2y: Float,
        val x: Float,
        val y: Float,
    ) : VectorCommand

    data object Close : VectorCommand
}

/** Reads the outlines the show illustrations are stored as. */
object VectorPath {

    /**
     * Turns text such as `M 10 20 L 30 40 Q 1 2 3 4 C 1 2 3 4 5 6 Z` into commands. Only absolute move, line,
     * quadratic, cubic and close are understood, separated by single spaces. Reading stops at the first thing
     * that does not fit, so a damaged outline draws as far as it is sound.
     */
    fun parse(text: String): List<VectorCommand> {
        val tokens = text.split(' ').filter { it.isNotEmpty() }
        val commands = ArrayList<VectorCommand>()
        var index = 0

        fun numbers(count: Int): List<Float>? {
            if (index + count > tokens.size) return null
            val values = ArrayList<Float>(count)
            for (offset in 0 until count) {
                val value = tokens[index + offset].toFloatOrNull() ?: return null
                if (!value.isFinite()) return null
                values += value
            }
            index += count
            return values
        }

        while (index < tokens.size) {
            val letter = tokens[index]
            index += 1
            when (letter) {
                "M" -> {
                    val n = numbers(2) ?: return commands
                    commands += VectorCommand.MoveTo(n[0], n[1])
                }
                "L" -> {
                    val n = numbers(2) ?: return commands
                    commands += VectorCommand.LineTo(n[0], n[1])
                }
                "Q" -> {
                    val n = numbers(4) ?: return commands
                    commands += VectorCommand.QuadTo(n[0], n[1], n[2], n[3])
                }
                "C" -> {
                    val n = numbers(6) ?: return commands
                    commands += VectorCommand.CubicTo(n[0], n[1], n[2], n[3], n[4], n[5])
                }
                "Z" -> commands += VectorCommand.Close
                else -> return commands
            }
        }
        return commands
    }
}
