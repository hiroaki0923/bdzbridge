package jp.hiroaki.bdbridge.helper

/**
 * What the helper knows of the Sony tuners' rows, apart from the store they are read from (TvGuide): the tuners'
 * packages, the broadcasting types it serves, how a channel's type is told, and whose data holds the sibling
 * services. Plain Kotlin, so that it is tested on the computer (TunerTest).
 */
object Tuner {
    /** The tuner of the X95K, with an input for each type. A television of another year may have another. */
    const val PACKAGE = "com.sony.dtv.tvinput.tuner"

    /**
     * The tuner of a 2026 Google TV BRAVIA (K-55XR70M2, Android 14). It has one input,
     * `com.sony.dtv.tvinput.jptuner/.tis.JpTvInputService/HW0`, which writes the channels of every type.
     */
    const val JP_TUNER_PACKAGE = "com.sony.dtv.tvinput.jptuner"

    /** The packages whose channels the helper takes. The manifest names the same ones in its queries (ManifestTest). */
    val PACKAGES = listOf(PACKAGE, JP_TUNER_PACKAGE)

    /** The broadcasting types, in the order they are served and shown. */
    val TYPES = listOf("td", "bs", "cs", "bs4k", "cs4k")

    /**
     * The broadcasting type the helper takes a channel of the store as, or null where it does not take it. The X95K's
     * tuner goes by its input's name alone, whatever the network ID says. The 2026 tuner goes by the input's name
     * where that says a type, and by the channel's network ID where it does not. No other package's channel is taken.
     */
    fun typeOfChannel(packageName: String?, inputId: String?, onid: Int?): String? = when (packageName) {
        PACKAGE -> typeOf(inputId)
        JP_TUNER_PACKAGE -> typeOf(inputId) ?: onid?.let { typeOfNetwork(it) }
        else -> null
    }

    /**
     * Whether the `internal_provider_data` of a package's programmes holds the sibling services as MessagePack. The
     * X95K's tuner writes them so. The 2026 tuner writes protobuf there, in which MessagePack could read a list that
     * is not one.
     */
    fun siblingsInData(packageName: String): Boolean = packageName == PACKAGE

    /**
     * The broadcasting type a tuner input writes, from the input's service name (typeOfChannel says where it counts).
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
     * X95K's tuner wrote these for every one of its channels, each under the input typeOf names the same type. A
     * channel of the 2026 tuner is typed by it (typeOfChannel), and the screen's list of inputs shows it for every
     * input.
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
