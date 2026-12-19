package jp.hiroaki.bdbridge.helper

/**
 * What the helper knows of the Sony tuner's rows, apart from the store they are read from (TvGuide): the tuner's
 * package, the broadcasting types it serves, and how a channel's type is told. Plain Kotlin, so that it is tested on
 * the computer (TunerTest).
 */
object Tuner {
    /** The package whose channels the helper takes. Seen on the X95K; a television of another year may differ (#213). */
    const val PACKAGE = "com.sony.dtv.tvinput.tuner"

    /**
     * The tuner of a Google TV BRAVIA of 2026 (K-55XR70M2, Android 14). It has one input,
     * `com.sony.dtv.tvinput.jptuner/.tis.JpTvInputService/HW0`, which writes the channels of every type, so its
     * channels are typed by their network IDs (typeOfNetwork). Measured: 159 channels, terrestrial 24, BS 60, CS 57,
     * BS4K 10 and CS4K 8, each with an ARIB network ID.
     */
    const val JP_TUNER_PACKAGE = "com.sony.dtv.tvinput.jptuner"

    /** The packages whose channels the helper takes, in the order they are looked for. */
    val PACKAGES = listOf(PACKAGE, JP_TUNER_PACKAGE)

    /**
     * The broadcasting type of a channel in the store, or null where the helper does not take it: the X95K's tuner
     * by the input's name alone, as before; the 2026 tuner by the input's name where it says one, else by the
     * channel's network ID.
     */
    fun typeOfChannel(packageName: String?, inputId: String?, onid: Int?): String? = when (packageName) {
        PACKAGE -> typeOf(inputId)
        JP_TUNER_PACKAGE -> typeOf(inputId) ?: onid?.let { typeOfNetwork(it) }
        else -> null
    }

    /** The broadcasting types, in the order they are served and shown. */
    val TYPES = listOf("td", "bs", "cs", "bs4k", "cs4k")

    /**
     * The broadcasting type a tuner input writes, from the input's service name, which is what the helper goes by.
     * The advanced types are looked for first: their names hold the others' (JpShvBsTuner holds BsTuner).
     */
    fun typeOf(inputId: String?): String? = when {
        inputId == null -> null
        inputId.contains("JpTerrTuner") -> "td"
        inputId.contains("JpShvBsTuner") -> "bs4k"
        inputId.contains("JpShvCsTuner") -> "cs4k"
        inputId.contains("JpBsTuner") -> "bs"
        inputId.contains("JpCsTuner") -> "cs"
        else -> null
    }

    /**
     * The broadcasting type a channel's network ID says, by ARIB's allocation (STD-B10, table N-1): BS 0x0004,
     * wide-band CS 0x0006 and 0x0007, advanced BS 0x000B, advanced CS 0x000C, terrestrial 0x7880 to 0x7FE8. The
     * X95K's tuner wrote these for every one of its channels, each under the input typeOf names the same type. The
     * helper still goes by typeOf; this is shown beside it, in the screen's list of inputs.
     */
    fun typeOfNetwork(onid: Int): String? = when (onid) {
        in 0x7880..0x7FE8 -> "td"
        0x0004 -> "bs"
        0x0006, 0x0007 -> "cs"
        0x000B -> "bs4k"
        0x000C -> "cs4k"
        else -> null
    }
}
