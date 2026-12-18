package com.plestrange.deadbug

import java.time.LocalDate
import java.time.LocalTime
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** When a clock or time zone change should post today's morning reminder. */
class PlanRemindersTest {
    private val today = LocalDate.of(2026, 12, 7)
    private val seven = 7 * 60

    private fun missed(
        armedFor: String? = "2026-12-07",
        posted: String? = null,
        now: LocalTime = LocalTime.of(15, 0),
        minute: Int = seven,
    ) = PlanReminders.missed(armedFor, posted, today, now, minute)

    @Test
    fun flyingEastPastTheTimePostsIt() = assertTrue(missed())

    @Test
    fun notTwiceInADay() = assertFalse(missed(posted = "2026-12-07"))

    @Test
    fun notBeforeItsTime() = assertFalse(missed(now = LocalTime.of(6, 59)))

    @Test
    fun notWhenNoAlarmWasDueToday() {
        // Turned on (or moved earlier) after today's time: armed for tomorrow.
        assertFalse(missed(armedFor = "2026-12-08"))
        // The day this build is installed: the old build never noted one.
        assertFalse(missed(armedFor = null))
    }

    @Test
    fun notWithTheReminderOff() = assertFalse(missed(minute = -1))
}
