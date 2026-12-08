package com.parentcontrol.parent_control

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MainActivityAuthCallbackTest {
    @Test
    fun acceptsPkceCodeAndImplicitAccessToken() {
        assertTrue(
            AuthCallbackValidator.isAuthCallbackUri(
                scheme = "parentcontrol",
                host = "auth-callback",
                query = "code=pkce-code-123",
                fragment = null,
            )
        )
        assertTrue(
            AuthCallbackValidator.isAuthCallbackUri(
                scheme = "parentcontrol",
                host = "auth-callback",
                query = null,
                fragment = "access_token=jwt-token&type=recovery",
            )
        )
    }

    @Test
    fun acceptsExpiredOrInvalidResetLinkErrorCallbacks() {
        assertTrue(
            AuthCallbackValidator.isAuthCallbackUri(
                scheme = "parentcontrol",
                host = "auth-callback",
                query = null,
                fragment = "error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired",
            )
        )
        assertTrue(
            AuthCallbackValidator.isAuthCallbackUri(
                scheme = "parentcontrol",
                host = "auth-callback",
                query = "error=access_denied&error_code=otp_expired",
                fragment = null,
            )
        )
    }

    @Test
    fun rejectsMalformedOrUnrelatedLinks() {
        assertFalse(
            AuthCallbackValidator.isAuthCallbackUri(
                scheme = "parentcontrol",
                host = "pair",
                query = "code=123",
                fragment = null,
            )
        )
        assertFalse(
            AuthCallbackValidator.isAuthCallbackUri(
                scheme = "https",
                host = "auth-callback",
                query = "code=123",
                fragment = null,
            )
        )
        assertFalse(
            AuthCallbackValidator.isAuthCallbackUri(
                scheme = "parentcontrol",
                host = "auth-callback",
                query = "foo=bar",
                fragment = "error=",
            )
        )
    }
}
