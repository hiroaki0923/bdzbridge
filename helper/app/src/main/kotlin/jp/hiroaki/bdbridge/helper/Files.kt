package jp.hiroaki.bdbridge.helper

import java.io.File

/**
 * Writes a file whole or not at all, the way every file the helper keeps is written: into a file beside it, which is
 * then renamed over it, so that a reader finds the old bytes or the new and never part of them. Throws where the bytes
 * cannot be written; false where they were and could not be renamed into place, the old file left as it was. The
 * copies take either for a failure (Snapshots), and so do the registered devices, which make no registration and no
 * revoke that the file did not take (Devices.save).
 */
fun writeWhole(file: File, bytes: ByteArray): Boolean {
    val tmp = File(file.parentFile, file.name + ".tmp")
    tmp.writeBytes(bytes)
    return tmp.renameTo(file)
}
