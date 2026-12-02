package com.parentcontrol.parent_control

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM unit tests for [InstalledAppsProvider.isValidPackageName], which is the
 * exact filter called by [InstalledAppsProvider.load].
 */
class InstalledAppsTest {
    @Test
    fun excludesDotlessSystemAndOemPackages() {
        assertFalse(InstalledAppsProvider.isValidPackageName("android"))
        assertFalse(InstalledAppsProvider.isValidPackageName("oplus"))
    }

    @Test
    fun retainsValidDottedApplicationPackages() {
        assertTrue(InstalledAppsProvider.isValidPackageName("com.whatsapp"))
        assertTrue(InstalledAppsProvider.isValidPackageName("com.google.android.youtube"))
    }

    @Test
    fun excludesMalformedAndOverlongAndUntrimmedNamesWithoutNormalizing() {
        val candidates = listOf(
            null,
            "",
            "   ",
            "android",
            "oplus",
            " com.whatsapp ",
            "1com.example",
            "com..example",
            "a".repeat(147) + ".app", // 151 chars (> 150 max)
            "com.whatsapp",
            "com.google.android.youtube"
        )

        val retained = candidates.filter { InstalledAppsProvider.isValidPackageName(it) }
        assertEquals(
            listOf("com.whatsapp", "com.google.android.youtube"),
            retained
        )
    }

    @Test
    fun acceptsExact150CharDottedPackageName() {
        val exact150 = "a." + "b".repeat(148)
        assertEquals(150, exact150.length)
        assertTrue(InstalledAppsProvider.isValidPackageName(exact150))
    }
}
