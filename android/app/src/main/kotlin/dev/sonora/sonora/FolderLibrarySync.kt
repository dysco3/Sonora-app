package dev.sonora.sonora

import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import io.flutter.plugin.common.EventChannel
import java.util.ArrayDeque
import java.util.Locale

/** Watches the music database and enumerates only folders already granted by the user. */
internal class FolderLibrarySync(private val context: Context) : EventChannel.StreamHandler {
    private val resolver = context.contentResolver
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private val observed = HashSet<Uri>()
    private var snapshot: List<Map<String, Any?>> = emptyList()
    private val observer = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean, uri: Uri?) {
            sink?.success("changed")
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        sink = events
        val volumes = if (Build.VERSION.SDK_INT >= 29) {
            MediaStore.getExternalVolumeNames(context).map { MediaStore.Audio.Media.getContentUri(it) }
        } else listOf(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI)
        observe(volumes + grantedTrees())
        events.success("start")
    }

    override fun onCancel(arguments: Any?) = stop()

    fun resumed() { sink?.success("resume") }

    fun stop() {
        resolver.unregisterContentObserver(observer)
        observed.clear()
        sink = null
    }

    private fun observe(uris: Collection<Uri>) {
        for (uri in uris) if (observed.add(uri)) {
            try { resolver.registerContentObserver(uri, true, observer) }
            catch (_: Exception) { observed.remove(uri) }
        }
    }

    private fun grantedTrees(): List<Uri> = resolver.persistedUriPermissions
        .filter { it.isReadPermission && DocumentsContract.isTreeUri(it.uri) }
        .map { it.uri }

    /** Called on the existing file worker. Failure never looks like an empty folder. */
    fun scan(): Map<String, Any> {
        val files = ArrayList<Map<String, Any?>>()
        val roots = ArrayList<Map<String, Any?>>()
        val watch = HashSet<Uri>()
        for (tree in grantedTrees()) {
            var complete = true
            val folders = ArrayDeque<String>()
            val visited = HashSet<String>()
            folders.add(DocumentsContract.getTreeDocumentId(tree))
            while (folders.isNotEmpty()) {
                val id = folders.removeFirst()
                if (!visited.add(id)) continue
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
                watch.add(children)
                try {
                    val cursor = resolver.query(children, PROJECTION, null, null, null)
                        ?: throw IllegalStateException("폴더 목록을 읽지 못했습니다.")
                    cursor.use {
                        while (it.moveToNext()) {
                            val documentId = it.getString(0) ?: continue
                            val name = it.getString(1) ?: continue
                            if (it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                                folders.add(documentId)
                            } else if (name.substringAfterLast('.', "").lowercase(Locale.ROOT) in EXTENSIONS) {
                                files.add(mapOf(
                                    "root" to tree.toString(),
                                    "uri" to DocumentsContract.buildDocumentUriUsingTree(tree, documentId).toString(),
                                    "documentKey" to "${tree.authority}:$documentId",
                                    "name" to name,
                                    "size" to if (it.isNull(3)) null else it.getLong(3),
                                    "modified" to if (it.isNull(4)) null else it.getLong(4),
                                ))
                            }
                        }
                    }
                } catch (_: Exception) { complete = false }
            }
            roots.add(mapOf("uri" to tree.toString(), "complete" to complete))
        }
        snapshot = files
        main.post { if (sink != null) observe(watch) }
        return mapOf("roots" to roots, "count" to files.size)
    }

    fun page(offset: Int, limit: Int): List<Map<String, Any?>> {
        require(offset >= 0 && limit in 1..200)
        if (offset >= snapshot.size) return emptyList()
        return snapshot.subList(offset, minOf(snapshot.size, offset + limit))
    }

    companion object {
        private val EXTENSIONS = setOf("flac", "wav", "wave", "m4a", "mp4", "alac", "aac", "mp3", "eac3", "ec3", "ac3")
        private val PROJECTION = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )
    }
}
