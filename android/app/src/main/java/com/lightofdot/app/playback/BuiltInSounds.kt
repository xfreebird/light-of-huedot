package com.lightofdot.app.playback

/**
 * A sound that comes with the app (spec/show-sound.md, section 5): the one made for a built-in show. Its file
 * is in the repository's `sounds/builtin`, which the build puts into the app as it is, so the file is not a
 * second time in the Android sources.
 */
data class BuiltInSound(val showId: String, val file: String) {
    /** Where the player finds it: among the app's own assets. */
    val uri: String get() = BuiltInSounds.ASSETS + file
}

/**
 * The sounds the built-in shows come with, one for each show but Live Sound, which listens and would hear
 * itself. The list is `sounds/builtin/sounds.json` of the repository, and a test holds the two together.
 */
object BuiltInSounds {
    /** The folder of the app's assets the files are in: `sounds/` of the repository is an assets folder. */
    const val ASSETS = "asset:///builtin/"

    val all: List<BuiltInSound> = listOf(
        "aurora", "sunset", "ocean", "rainbow", "campfire", "thunder", "running-dot", "disco",
        "starlight", "fireworks", "lava", "zen", "yoga", "meditation", "rock", "gratitude",
    ).map { BuiltInSound(showId = it, file = "$it.mp3") }

    private val byShow = all.associateBy { it.showId }

    /** The sound the show [showId] came with, or null: a show of the person's own, or Live Sound. */
    fun of(showId: String): BuiltInSound? = byShow[showId]
}
