package com.parentcontrol.parent_control

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager

data class InstalledPackage(
    val packageName: String,
    val label: String,
    val isSystem: Boolean,
    val versionName: String?
)

object InstalledAppsProvider {
    private val PACKAGE_NAME_REGEX =
        Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$")
    private const val MAX_PACKAGE_NAME_LENGTH = 150

    /**
     * Matches the backend `PACKAGE_RE` and 150-char limit without trimming or
     * normalizing, so invalid/whitespace-padded names are excluded rather than
     * rewritten.
     */
    internal fun isValidPackageName(packageName: String?): Boolean {
        if (packageName.isNullOrEmpty()) return false
        return packageName.length <= MAX_PACKAGE_NAME_LENGTH &&
            PACKAGE_NAME_REGEX.matches(packageName)
    }

    fun load(context: Context): List<InstalledPackage> {
        val packageManager = context.packageManager
        val packages = try {
            packageManager.getInstalledPackages(0)
        } catch (_: Exception) {
            return emptyList()
        }
        val result = ArrayList<InstalledPackage>(packages.size)
        for (info in packages) {
            val name = info.packageName
            if (!isValidPackageName(name)) continue
            val applicationInfo = info.applicationInfo ?: continue
            val label = try {
                packageManager.getApplicationLabel(applicationInfo).toString()
            } catch (_: Exception) {
                name
            }
            val isSystem = (applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            result.add(
                InstalledPackage(
                    packageName = name,
                    label = label.ifBlank { name },
                    isSystem = isSystem,
                    versionName = info.versionName
                )
            )
        }
        return result.sortedBy { it.label.lowercase() }
    }
}
