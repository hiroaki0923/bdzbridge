package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The version being built has its section in helper/CHANGELOG.md, with something in it: a release's notes say what
 * changed by that section, which the release's workflow takes out the same way (.github/workflows/helper-release.yml).
 * A version raised with nothing written for it fails here, on the pull request that raises it, not at its tag.
 */
class ChangelogTest {
    /** The lines under the line that is `## <version>` and nothing else, up to the next section or the file's end. */
    private fun section(version: String): List<String> =
        File("../CHANGELOG.md").readLines().dropWhile { it != "## $version" }.drop(1).takeWhile { !it.startsWith("## ") }

    @Test
    fun theVersionBeingBuiltSaysWhatChanged() {
        val version = BuildConfig.VERSION_NAME
        assertTrue("helper/CHANGELOG.md has no section `## $version` that says anything",
            section(version).any { it.isNotBlank() })
    }
}
