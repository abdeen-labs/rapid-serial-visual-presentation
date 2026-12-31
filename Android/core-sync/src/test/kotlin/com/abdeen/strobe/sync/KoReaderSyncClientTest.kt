package com.abdeen.strobe.sync

import org.junit.Assert.assertEquals
import org.junit.Test

class KoReaderSyncClientTest {
    @Test
    fun resolvesExactStrobeWordAndPercentageFallback() {
        val exact = KoReaderProgressPayload(
            document = "abc",
            progress = "strobe:word:42",
            percentage = 0.2,
        )
        assertEquals(42, KoReaderSyncClient.resolveWordIndex(exact, totalWords = 200))

        val koReaderEink = KoReaderProgressPayload(
            document = "abc",
            progress = "/body/DocFragment[3]/body/p[12]/text().0",
            percentage = 0.5,
        )
        assertEquals(100, KoReaderSyncClient.resolveWordIndex(koReaderEink, totalWords = 201))
    }

    @Test
    fun md5MatchesRfc1321Vector() {
        assertEquals("5d41402abc4b2a76b9719d911017c592", KoReaderSyncClient.md5Hex("hello"))
    }
}
