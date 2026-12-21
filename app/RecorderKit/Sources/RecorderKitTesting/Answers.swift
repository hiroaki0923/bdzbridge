import RecorderKit

/// The recorder's USB slot as `X_GetMediaInfo` describes it, written out once for the tests of both packages.
public enum USBSlot {
    /// The slot's `Result` with a disk in it: the root, the elements and their order as a BDZ-FBT4100 gives them,
    /// with the name, the time and the sizes made up (123.5 GB free of 2000.4). An element given as nil is left
    /// out.
    public static func answer(name: String = "録画用ディスク", mount: String? = "1", remain: String = "123456",
                              total: String = "2000398", registered: String? = "2026-01-02T03:04:05+0900") -> String {
        var xml = "<?xml version=\"1.0\"?><xsrs xmlns=\"urn:schemas-xsrs-org:metadata-1-0/x_srs/\"><name>\(name)</name>"
        if let mount { xml += "<mount>\(mount)</mount>" }
        xml += "<remain>\(remain)</remain><total>\(total)</total>"
        if let registered { xml += "<registeredTime>\(registered)</registeredTime>" }
        return xml + "<recordableRemain>654321</recordableRemain></xsrs>"
    }

    /// The slot's `Result` right after a waking, with a disk registered and connected: a disk with no name and no
    /// registration, not mounted and of no size, which is to say none.
    public static let answerAfterAWaking = "<?xml version=\"1.0\"?>"
        + "<xsrs xmlns=\"urn:schemas-xsrs-org:metadata-1-0/x_srs/\"><name></name><mount>0</mount><remain>0</remain>"
        + "<total>0</total><registeredTime></registeredTime><recordableRemain>0</recordableRemain></xsrs>"

    /// The disk `answer()` describes, as the app reads it, with what a test gives in place of its own.
    public static func disk(name: String = "録画用ディスク", mounted: Bool = true, total: Int? = 2_000_398,
                            registered: String = "2026-01-02T03:04:05+0900") -> RecorderDisk {
        RecorderDisk(destination: RecorderDisk.usbID, name: name, mounted: mounted, freeMB: 123_456, totalMB: total,
                     registered: registered)
    }
}
