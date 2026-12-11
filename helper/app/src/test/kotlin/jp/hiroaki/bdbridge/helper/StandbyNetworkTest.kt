package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Test

class StandbyNetworkTest {
    @Test fun aSetWithoutLowPowerStandbyOrWithItOffIsReachable() {
        assertEquals(true, StandbyNetwork(null, null).reachable)
        assertEquals(true, StandbyNetwork(false, false).reachable)
    }

    @Test fun onItKeepsTheHelperOffTheNetworkUnlessExempt() {
        assertEquals(false, StandbyNetwork(true, false).reachable)
        assertEquals(true, StandbyNetwork(true, true).reachable)
    }

    @Test fun anAndroid13SetThatCannotSayIsUnknown() {
        assertEquals(null, StandbyNetwork(true, null).reachable)
    }
}
