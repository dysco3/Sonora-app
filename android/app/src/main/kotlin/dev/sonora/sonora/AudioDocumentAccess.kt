package dev.sonora.sonora

import android.content.Context
import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import org.json.JSONObject

/** URI identity migration and verified document replacement, independent of any app APK. */
internal object AudioDocumentAccess {
    /** Prefer a readable local path for playback, retaining the URI as library identity. */
    fun playbackPaths(context: Context, sources: List<String>): Map<String, String> {
        val permission = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
                         else Manifest.permission.READ_EXTERNAL_STORAGE
        if (context.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) return emptyMap()
        val roots = HashMap<String, File>()
        val parents = HashMap<String, File>()
        val paths = linkedMapOf<String, String>()
        for (source in sources.distinct()) {
            try {
                val uri = Uri.parse(source)
                if (uri.scheme != "content" ||
                    uri.authority != "com.android.externalstorage.documents") continue
                val id = DocumentsContract.getDocumentId(uri)
                val volume = id.substringBefore(':')
                val relative = id.substringAfter(':', "")
                require(volume.matches(Regex("[A-Za-z0-9-]+")))
                val segments = relative.split('/')
                require(segments.all { it.isNotEmpty() && it != "." && it != ".." && '\u0000' !in it })
                val root = roots.getOrPut(volume) {
                    (if (volume == "primary") Environment.getExternalStorageDirectory()
                     else File("/storage", volume)).canonicalFile
                }
                val parentKey = "$volume:${relative.substringBeforeLast('/', "")}"
                val parent = parents.getOrPut(parentKey) {
                    File(root, relative.substringBeforeLast('/', "")).canonicalFile.also {
                        require(it == root || it.path.startsWith(root.path + "/"))
                    }
                }
                val candidate = File(parent, segments.last())
                paths[source] = candidate.path
            } catch (_: Exception) { /* Keep URI playback for inaccessible/provider-only sources. */ }
        }
        // The queue is ordered with the selected song first. Verify that source
        // under the already granted device-wide audio permission, rather than
        // reopening hundreds of unrelated songs before it can start. mpv opens
        // each subsequent file when needed, as in the 147 direct-path flow.
        sources.firstOrNull()?.let { source ->
            paths[source]?.let { selected ->
                try {
                    val fd = Os.open(selected,
                        OsConstants.O_RDONLY or OsConstants.O_CLOEXEC or OsConstants.O_NOFOLLOW, 0)
                    try {
                        require((Os.fstat(fd).st_mode and OsConstants.S_IFMT) == OsConstants.S_IFREG)
                    } finally { Os.close(fd) }
                } catch (_: Exception) { return emptyMap() }
            }
        }
        return paths
    }

    fun file(context: Context, source: String): File {
        val uri = Uri.parse(source)
        if (uri.scheme == "file") return File(requireNotNull(uri.path))
        if (uri.scheme != "content") return File(source)
        require(uri.authority == "com.android.externalstorage.documents") { "No local path for provider" }
        val id = DocumentsContract.getDocumentId(uri)
        val volume = id.substringBefore(':')
        val relative = id.substringAfter(':', "")
        val root = if (volume == "primary") Environment.getExternalStorageDirectory()
                   else File("/storage", volume)
        val candidate = File(root, relative).canonicalFile
        require(candidate.path.startsWith(root.canonicalPath + "/")) { "Invalid document path" }
        return candidate
    }

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it.toInt() and 255) }

    /** Old 147 lists can contain absolute paths; use only an existing write grant. */
    private fun writeUri(context: Context, source: String): Uri {
        val supplied = Uri.parse(source)
        if (supplied.scheme == "content") return supplied
        val target = file(context, source).canonicalPath
        for (grant in context.contentResolver.persistedUriPermissions) {
            if (!grant.isReadPermission || !grant.isWritePermission ||
                grant.uri.authority != "com.android.externalstorage.documents") continue
            try {
                val tree = DocumentsContract.isTreeUri(grant.uri)
                val id = if (tree) DocumentsContract.getTreeDocumentId(grant.uri)
                         else DocumentsContract.getDocumentId(grant.uri)
                val volume = id.substringBefore(':')
                val root = if (volume == "primary") Environment.getExternalStorageDirectory()
                           else File("/storage", volume)
                val base = File(root, id.substringAfter(':', "")).canonicalPath
                if (target == base) return if (tree)
                    DocumentsContract.buildDocumentUriUsingTree(grant.uri, id) else grant.uri
                if (tree && target.startsWith("$base/")) {
                    val relative = target.removePrefix(root.canonicalPath + "/")
                    return DocumentsContract.buildDocumentUriUsingTree(grant.uri, "$volume:$relative")
                }
            } catch (_: Exception) { /* Try another already granted folder. */ }
        }
        error("원본 쓰기 권한이 필요합니다. 보관함에서 해당 음악 폴더를 다시 선택해 주세요.")
    }
    private fun hash(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return hex(digest.digest())
    }

    /** Read only from the granted descriptor. Reading does not alter file bytes or its offset owner. */
    private fun snapshot(fd: java.io.FileDescriptor, output: File? = null): String {
        Os.lseek(fd, 0, OsConstants.SEEK_SET)
        val digest = MessageDigest.getInstance("SHA-256")
        val sink = output?.let { FileOutputStream(it) }
        try {
            val buffer = ByteArray(256 * 1024)
            while (true) {
                val count = Os.read(fd, buffer, 0, buffer.size)
                if (count == 0) break
                digest.update(buffer, 0, count)
                sink?.write(buffer, 0, count)
            }
            sink?.fd?.sync()
        } finally { sink?.close() }
        return hex(digest.digest())
    }

    private fun write(fd: java.io.FileDescriptor, source: File) {
        Os.lseek(fd, 0, OsConstants.SEEK_SET)
        FileInputStream(source).use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                var at = 0
                while (at < count) {
                    val written = Os.write(fd, buffer, at, count - at)
                    check(written > 0) { "Document write made no progress" }
                    at += written
                }
            }
        }
        // Truncate only after the complete edited file has reached the provider.
        Os.ftruncate(fd, source.length())
        Os.fsync(fd)
    }

    fun replace(context: Context, source: String, editedPath: String, expectedSha256: String?) {
        val uri = writeUri(context, source)
        val edited = File(editedPath).canonicalFile
        require(edited.path.startsWith(context.filesDir.canonicalPath + "/tag-edit/")) {
            "Edited audio must be staged in the private tag-edit directory"
        }
        check(edited.isFile && edited.length() > 0) { "Edited audio is empty" }
        val desiredHash = hash(edited)
        val recovery = File(context.filesDir, "tag-recovery").apply { mkdirs() }
        val backup = File.createTempFile("source-", ".audio", recovery)
        val journal = File(backup.path + ".json")
        var started = false
        var retain = false
        try {
            val originalHash = context.contentResolver.openFileDescriptor(uri, "r")!!.use {
                // A pipe/nonseekable provider fails here before any write.
                snapshot(it.fileDescriptor, backup)
            }
            check(expectedSha256 == null || originalHash == expectedSha256) {
                "원본 파일이 편집 중 변경되었습니다. 다시 읽은 뒤 저장해 주세요."
            }
            journal.writeText(JSONObject().put("uri", source).put("backup", backup.path)
                .put("originalSha256", originalHash).put("editedSha256", desiredHash).toString())
            context.contentResolver.openFileDescriptor(uri, "rw")!!.use { target ->
                check(snapshot(target.fileDescriptor) == originalHash) { "원본 파일이 변경되었습니다." }
                started = true
                write(target.fileDescriptor, edited)
                check(snapshot(target.fileDescriptor) == desiredHash) { "저장한 파일이 원본에서 확인되지 않습니다." }
            }
        } catch (failure: Exception) {
            if (started) {
                try {
                    context.contentResolver.openFileDescriptor(uri, "rw")!!.use { target ->
                        write(target.fileDescriptor, backup)
                        check(snapshot(target.fileDescriptor) == hash(backup)) { "Restoration verification failed" }
                    }
                } catch (restore: Exception) {
                    retain = true
                    throw IllegalStateException("저장과 복구가 완료되지 않았습니다. 원본 백업: ${backup.path}", failure)
                }
            }
            throw failure
        } finally {
            // A killed process leaves this durable backup/journal for recovery.
            // Never delete recovery material if restoration could not be verified.
            if (!retain) { backup.delete(); journal.delete() }
        }
    }
}
