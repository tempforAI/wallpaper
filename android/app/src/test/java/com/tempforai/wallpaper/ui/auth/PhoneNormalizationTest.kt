package com.tempforai.wallpaper.ui.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PhoneNormalizationTest {

    @Test
    fun normalizesToE164() {
        assertEquals("+8613800000000", AuthViewModel.normalizePhone("138 0000 0000"))
        assertEquals("+8613800000000", AuthViewModel.normalizePhone("8613800000000"))
        assertEquals("+14155550123", AuthViewModel.normalizePhone("+1 (415) 555-0123"))
    }

    @Test
    fun rejectsGarbage() {
        assertNull(AuthViewModel.normalizePhone(""))
        assertNull(AuthViewModel.normalizePhone("12345"))
    }
}
