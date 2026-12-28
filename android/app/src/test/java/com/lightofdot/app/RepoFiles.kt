package com.lightofdot.app

import java.io.File

/** Files of the repository that tests read where they are, so there is one copy of each and no second one to drift. */
object RepoFiles {
    /** The repository's top folder: the nearest one above the tests' working directory that holds `spec/`. */
    val root: File by lazy {
        var folder: File? = File("").absoluteFile
        while (folder != null && !File(folder, "spec/show-link-vectors.json").isFile) folder = folder.parentFile
        checkNotNull(folder) { "spec/show-link-vectors.json was not found above ${File("").absolutePath}" }
    }

    /** The vectors every app's tests read (spec/show-link.md). */
    val showLinkVectors: File get() = File(root, "spec/show-link-vectors.json")

    /** The intro's moments, the same for every app (spec/intro.md). */
    val introVectors: File get() = File(root, "spec/intro-vectors.json")

    fun androidMain(path: String): File = File(root, "android/app/src/main/$path")
}
