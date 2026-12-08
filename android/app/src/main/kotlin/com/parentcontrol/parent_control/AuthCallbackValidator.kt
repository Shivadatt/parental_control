package com.parentcontrol.parent_control

/**
 * Validates `parentcontrol://auth-callback` deep links before Android forwards
 * them to Flutter/Supabase.
 *
 * Accepts PKCE (`code`), implicit-flow (`access_token`), and OAuth/Supabase
 * error callbacks (`error` or `error_code`) in either query or fragment so
 * expired/invalid reset links reach Flutter's auth listener instead of being
 * silently dropped.
 */
object AuthCallbackValidator {
    const val AUTH_SCHEME = "parentcontrol"
    const val AUTH_HOST = "auth-callback"

    fun isAuthCallbackUri(
        scheme: String?,
        host: String?,
        query: String?,
        fragment: String?,
    ): Boolean {
        if (scheme != AUTH_SCHEME || host != AUTH_HOST) return false
        return hasNonEmptyParam(query, fragment, "code") ||
            hasNonEmptyParam(query, fragment, "access_token") ||
            hasNonEmptyParam(query, fragment, "error") ||
            hasNonEmptyParam(query, fragment, "error_code")
    }

    private fun hasNonEmptyParam(
        query: String?,
        fragment: String?,
        name: String,
    ): Boolean {
        return !paramValue(query, name).isNullOrEmpty() ||
            !paramValue(fragment, name).isNullOrEmpty()
    }

    private fun paramValue(encodedParams: String?, name: String): String? {
        if (encodedParams.isNullOrEmpty()) return null
        for (pair in encodedParams.split('&')) {
            if (pair.isEmpty()) continue
            val eqIndex = pair.indexOf('=')
            val rawKey = if (eqIndex >= 0) pair.substring(0, eqIndex) else pair
            if (rawKey == name) {
                return if (eqIndex >= 0) pair.substring(eqIndex + 1) else ""
            }
        }
        return null
    }
}
