package com.plestrange.deadbug

import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** Two engines starting together make Firebase's default app once, not twice. */
class FirebaseSetupTest {
    @Test
    fun makesItOnceWhenManyAskAtOnce() {
        val made = AtomicBoolean(false)
        val creates = AtomicInteger(0)
        val go = CountDownLatch(1)
        val threads = (1..8).map {
            thread {
                go.await()
                FirebaseSetup.once(
                    exists = { made.get() },
                    create = {
                        creates.incrementAndGet()
                        Thread.sleep(20) // widen the window a race would need
                        made.set(true)
                    },
                )
            }
        }
        go.countDown()
        threads.forEach { it.join() }
        assertEquals(1, creates.get())
    }

    @Test
    fun leavesOneThatAlreadyExists() {
        assertFalse(FirebaseSetup.once(exists = { true }, create = { error("made again") }))
    }
}
