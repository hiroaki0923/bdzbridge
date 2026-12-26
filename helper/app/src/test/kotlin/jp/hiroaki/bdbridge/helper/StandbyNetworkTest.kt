package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Test

/** What Low Power Standby leaves the helper of the network (StandbyNetwork). */
class StandbyNetworkTest {
    @Test
    fun aTelevisionWithoutLowPowerStandbyOrWithItOffIsReachable() {
        for (enabled in listOf(null, false)) {
            for (exempt in listOf(null, false, true)) {
                assertEquals("$enabled $exempt", true, StandbyNetwork(enabled, exempt).reachable)
            }
        }
    }

    @Test
    fun whereItIsOnTheHelperIsReachableOnlyIfExempt() {
        assertEquals(false, StandbyNetwork(enabled = true, exempt = false).reachable)
        assertEquals(true, StandbyNetwork(enabled = true, exempt = true).reachable)
    }

    @Test
    fun whereItIsOnAndTheTelevisionCannotSayWhoIsExemptItIsNotKnown() {
        assertEquals(null, StandbyNetwork(enabled = true, exempt = null).reachable)
    }
}
