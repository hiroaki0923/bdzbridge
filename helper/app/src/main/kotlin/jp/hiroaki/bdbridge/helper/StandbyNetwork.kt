package jp.hiroaki.bdbridge.helper

/**
 * What Android's Low Power Standby leaves the helper of the network while the television is in standby: where it is on,
 * only the apps exempt from it use the network then. `enabled` is null before Android 13, which has no such mode, and
 * `exempt` before Android 14, which cannot say. Asked of the platform by Helper.standby.
 *
 * Apart from the platform, so that it is tested on the computer (StandbyNetworkTest).
 */
class StandbyNetwork(val enabled: Boolean?, val exempt: Boolean?) {
    /** False where it is on and the helper is not exempt, null where it is on and the television cannot say, else true. */
    val reachable: Boolean? get() = if (enabled == true) exempt else true
}
