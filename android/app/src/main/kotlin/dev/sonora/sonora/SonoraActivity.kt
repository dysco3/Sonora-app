package dev.sonora.sonora

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import android.provider.DocumentsContract
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import com.ryanheise.audioservice.AudioServicePlugin
import com.ryanheise.audio_session.AudioSessionPlugin
import com.mr.flutter.plugin.filepicker.FilePickerPlugin
import com.github.dart_lang.jni.JniPlugin
import com.github.dart_lang.jni_flutter.JniFlutterPlugin
import com.alexmercerind.media_kit_libs_android_audio.MediaKitLibsAndroidAudioPlugin
import com.tekartik.sqflite.SqflitePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.FileInputStream
import java.util.ArrayDeque
import java.util.Locale
import java.util.concurrent.Executors

class SonoraActivity : AudioServiceActivity() {
    private data class AudioDocument(val path: String, val uri: Uri, val size: Long?)
    private data class Folder(val documentId: String, val path: String)

    private val fileExecutor = Executors.newSingleThreadExecutor()
    private var pendingFolderResult: MethodChannel.Result? = null
    private var documents: List<AudioDocument> = emptyList()
    private val metadataDescriptors = HashMap<Int, ParcelFileDescriptor>()
    private var launchStartedAt = 0L
    private var deferredPluginsStarted = false
    private var playbackBackendReady = false
    private var playbackBackendError: String? = null
    private var pendingPlaybackBackend: MethodChannel.Result? = null
    private var firstFlutterFrameDisplayed = false
    private var deferredPluginEngine: FlutterEngine? = null
    private lateinit var folderSync: FolderLibrarySync

    /**
     * audio_service normally constructs an engine that registers every plugin
     * before Dart can paint. Only path lookup and notification handling are
     * needed for launch; import, decoder and cache plugins attach after the
     * first Flutter frame.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        cache.get(AudioServicePlugin.getFlutterEngineId())?.let { return it }
        val engine = FlutterEngine(context.applicationContext, null, false)
        cache.put(AudioServicePlugin.getFlutterEngineId(), engine)
        // AudioService must own the activity/engine from launch. Release gets
        // filesDir as a Dart entrypoint argument, so JNI can wait until after
        // the library frame. Profile/debug integration tests still call the
        // path_provider API directly and therefore attach JNI up front.
        engine.plugins.add(AudioServicePlugin())
        if ((context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            engine.plugins.add(JniPlugin())
            engine.plugins.add(JniFlutterPlugin())
        }
        registerOptionalIntegrationPlugin(engine)
        engine.renderer.addIsDisplayingFlutterUiListener(object : FlutterUiDisplayListener {
            override fun onFlutterUiDisplayed() {
                firstFlutterFrameDisplayed = true
                // Return from Flutter's display callback first. FlutterActivity
                // has its own listener that tells Android to remove the splash
                // and mark the activity displayed; synchronous plugin work here
                // would delay that listener despite the frame being ready.
                deferredPluginEngine?.let { engine ->
                    Handler(Looper.getMainLooper()).postDelayed({
                        registerDeferredPlugins(engine)
                    }, 100L)
                }
            }

            override fun onFlutterUiNoLongerDisplayed() = Unit
        })
        engine.navigationChannel.setInitialRoute("/")
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
            listOf(context.filesDir.absolutePath),
        )
        return engine
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        launchStartedAt = SystemClock.elapsedRealtime()
        super.onCreate(savedInstanceState)
        // Keep task cleanup off the launch frame. singleTask already prevents a
        // new duplicate; this delayed pass only removes cards left by old APKs.
        Handler(Looper.getMainLooper()).postDelayed({ removeLegacyDuplicateTasks() }, 1500L)
    }

    private fun removeLegacyDuplicateTasks() {
        // singleTask prevents new copies. Older APKs could leave several task
        // cards behind across an update, so keep this task and remove only other
        // tasks rooted in our launcher. Never remove a document picker task.
        val manager = getSystemService(ActivityManager::class.java) ?: return
        val launcher = ComponentName(this, MainActivity::class.java)
        for (task in manager.appTasks) {
            try {
                val info = task.taskInfo
                if (info.taskId != taskId &&
                    (info.baseActivity == launcher || info.baseIntent.component == launcher)) {
                    task.finishAndRemoveTask()
                }
            } catch (_: IllegalArgumentException) {
                // Android may have removed a stale task since appTasks was read.
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.sonora/screen_awake")
            .setMethodCallHandler { call, result ->
                if (call.method != "setEnabled") {
                    result.notImplemented()
                } else {
                    val enabled = call.arguments as? Boolean
                    if (enabled == null) {
                        result.error("invalid_argument", "Expected a screen flag", null)
                    } else {
                        if (enabled) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        result.success(null)
                    }
                }
            }
        folderSync = folderSyncHosts.getOrPut(flutterEngine) {
            FolderLibrarySync(applicationContext).also {
                EventChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.sonora.folder_changes")
                    .setStreamHandler(it)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STARTUP_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "report" -> {
                    val stage = call.arguments as? String ?: "unknown"
                    val elapsed = SystemClock.elapsedRealtime() - launchStartedAt
                    android.util.Log.i("SONORA_STARTUP", "$stage=${elapsed}ms")
                    // Let Flutter return from the frame marker immediately.
                    // Decoder loading continues independently and therefore
                    // cannot postpone Android's first displayed frame.
                    result.success(elapsed)
                    if (stage == "library_ready") {
                        deferredPluginEngine = flutterEngine
                        if (firstFlutterFrameDisplayed) registerDeferredPlugins(flutterEngine)
                    }
                }
                "awaitPlaybackBackend" -> awaitPlaybackBackend(result)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickFolder" -> pickFolder(result)
                "pickDocuments" -> pickDocuments(result)
                "scanGrantedFolders" -> runFileOperation(result) { folderSync.scan() }
                "listSyncPage" -> runFileOperation(result) {
                    folderSync.page(call.argument<Int>("offset") ?: 0, call.argument<Int>("limit") ?: 100)
                }
                "listFolderPage" -> runFileOperation(result) {
                    val offset = call.argument<Int>("offset")
                        ?: throw IllegalArgumentException("Missing page offset")
                    val limit = call.argument<Int>("limit")
                        ?: throw IllegalArgumentException("Missing page limit")
                    if (offset < 0 || limit !in 1..MAX_PAGE_SIZE) {
                        throw IllegalArgumentException("Invalid folder page request")
                    }
                    if (offset >= documents.size) {
                        emptyList<Map<String, Any?>>()
                    } else {
                        val end = minOf(documents.size.toLong(), offset.toLong() + limit).toInt()
                        documents.subList(offset, end).map { document ->
                            mapOf<String, Any?>(
                                "uri" to document.uri.toString(),
                                "documentKey" to documentKey(document.uri),
                                "name" to document.path,
                                "size" to document.size,
                            )
                        }
                    }
                }
                "openDocument" -> runFileOperation(result) {
                    val uri = Uri.parse(call.argument<String>("uri")
                        ?: throw IllegalArgumentException("Missing document URI"))
                    require(uri.scheme == "content") { "Expected a document URI" }
                    val descriptor = contentResolver.openFileDescriptor(uri, "r")
                        ?: throw IllegalStateException("원본 음악 파일을 열지 못했습니다.")
                    try {
                        // Metadata and seeking need random access. A pipe-only cloud
                        // source is rejected explicitly instead of silently copied.
                        Os.lseek(descriptor.fileDescriptor, 0, OsConstants.SEEK_CUR)
                        metadataDescriptors[descriptor.fd] = descriptor
                        mapOf("fd" to descriptor.fd, "path" to "/proc/self/fd/${descriptor.fd}")
                    } catch (error: Exception) {
                        descriptor.close()
                        throw IllegalStateException("탐색 가능한 원본 파일이 필요합니다. 기기 내 음악 폴더를 선택해 주세요.", error)
                    }
                }
                "closeDocument" -> runFileOperation(result) {
                    val fd = call.argument<Int>("fd")
                        ?: throw IllegalArgumentException("Missing descriptor")
                    metadataDescriptors.remove(fd)?.close()
                    null
                }
                "resolveDocumentPaths" -> runFileOperation(result) {
                    val paths = linkedMapOf<String, String>()
                    for (source in call.argument<List<String>>("sources") ?: emptyList()) {
                        try { paths[source] = AudioDocumentAccess.file(this, source).path }
                        catch (_: Exception) { /* Optional migration only. URI access does not require a path. */ }
                    }
                    paths
                }
                "resolvePlaybackPaths" -> runFileOperation(result) {
                    val started = SystemClock.elapsedRealtime()
                    val sources = call.argument<List<String>>("sources") ?: emptyList()
                    val paths = AudioDocumentAccess.playbackPaths(this, sources)
                    android.util.Log.i("SONORA_PLAYBACK",
                        "resolve count=${sources.size} local=${paths.size} elapsed=${SystemClock.elapsedRealtime() - started}ms")
                    paths
                }
                "replaceDocument" -> runFileOperation(result) {
                    AudioDocumentAccess.replace(this,
                        call.argument<String>("uri") ?: error("Missing document URI"),
                        call.argument<String>("path") ?: error("Missing edited file"),
                        call.argument<String>("expectedSha256"))
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun awaitPlaybackBackend(result: MethodChannel.Result) {
        playbackBackendError?.let {
            result.error("playback_backend_failed", it, null)
            return
        }
        if (playbackBackendReady) {
            result.success(null)
            return
        }
        pendingPlaybackBackend = result
    }

    private fun registerDeferredPlugins(engine: FlutterEngine) {
        if (deferredPluginsStarted) return
        deferredPluginsStarted = true
        val plugins = engine.plugins
        if (!plugins.has(JniPlugin::class.java)) plugins.add(JniPlugin())
        if (!plugins.has(JniFlutterPlugin::class.java)) plugins.add(JniFlutterPlugin())
        if (!plugins.has(FilePickerPlugin::class.java)) plugins.add(FilePickerPlugin())
        if (!plugins.has(AudioSessionPlugin::class.java)) plugins.add(AudioSessionPlugin())
        if (!plugins.has(MediaVolumePlugin::class.java)) plugins.add(MediaVolumePlugin())
        if (!plugins.has(SqflitePlugin::class.java)) plugins.add(SqflitePlugin())
        // Loading the 6 MB mpv library on Android's UI thread freezes taps and
        // produces skipped frames. Load it on the existing file worker, then
        // attach the lightweight plugin on the UI thread before Dart creates
        // its player.
        fileExecutor.execute {
            try {
                System.loadLibrary("mpv")
                runOnUiThread {
                    try {
                        if (!plugins.has(MediaKitLibsAndroidAudioPlugin::class.java)) {
                            plugins.add(MediaKitLibsAndroidAudioPlugin())
                        }
                        playbackBackendReady = true
                        pendingPlaybackBackend?.success(null)
                        pendingPlaybackBackend = null
                    } catch (error: Throwable) {
                        failPlaybackBackend(error)
                    }
                }
            } catch (error: Throwable) {
                runOnUiThread { failPlaybackBackend(error) }
            }
        }
    }

    private fun failPlaybackBackend(error: Throwable) {
        playbackBackendError = error.message ?: error.javaClass.simpleName
        pendingPlaybackBackend?.error("playback_backend_failed", playbackBackendError, null)
        pendingPlaybackBackend = null
    }

    private fun registerOptionalIntegrationPlugin(engine: FlutterEngine) {
        try {
            val plugin = Class.forName("dev.flutter.plugins.integration_test.IntegrationTestPlugin")
                .getDeclaredConstructor()
                .newInstance() as FlutterPlugin
            if (!engine.plugins.has(plugin.javaClass)) engine.plugins.add(plugin)
        } catch (_: ClassNotFoundException) {
            // The integration test plugin is deliberately absent from release.
        }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("pick_in_progress", "A folder selection is already in progress", null)
            return
        }
        pendingFolderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, FOLDER_REQUEST_CODE)
        } catch (exception: Exception) {
            pendingFolderResult = null
            result.error("pick_failed", exception.message ?: "Could not open the folder picker", null)
        }
    }

    private fun pickDocuments(result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("pick_in_progress", "A selection is already in progress", null)
            return
        }
        pendingFolderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, DOCUMENT_REQUEST_CODE)
        } catch (error: Exception) {
            pendingFolderResult = null
            result.error("pick_failed", error.message, null)
        }
    }

    private fun persistDocumentPermission(uri: Uri, grantedFlags: Int) {
        val persistable = grantedFlags and
            (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        val flags = persistable or Intent.FLAG_GRANT_READ_URI_PERMISSION
        contentResolver.takePersistableUriPermission(uri, flags)
        check(contentResolver.persistedUriPermissions.any { it.uri == uri && it.isReadPermission }) {
            "원본 파일의 접근 권한을 유지할 수 없습니다. 다른 음악 폴더를 선택해 주세요."
        }
    }

    private fun documentKey(uri: Uri): String = if (DocumentsContract.isDocumentUri(this, uri)) {
        "${uri.authority}:${DocumentsContract.getDocumentId(uri)}"
    } else uri.toString()

    private fun describeDocument(uri: Uri): Map<String, Any?> {
        var name = uri.lastPathSegment ?: "music"
        var size: Long? = null
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameColumn >= 0 && !cursor.isNull(nameColumn)) name = cursor.getString(nameColumn)
                if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) size = cursor.getLong(sizeColumn)
            }
        }
        return mapOf("name" to name, "uri" to uri.toString(), "documentKey" to documentKey(uri), "size" to size)
    }

    @Deprecated("The activity result API is required by AudioServiceActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != FOLDER_REQUEST_CODE && requestCode != DOCUMENT_REQUEST_CODE) return
        val result = pendingFolderResult ?: return
        if (resultCode != Activity.RESULT_OK || data == null) {
            pendingFolderResult = null
            result.success(null)
            return
        }
        fileExecutor.execute {
            try {
                val response: Any = if (requestCode == FOLDER_REQUEST_CODE) {
                    val uri = data.data ?: throw IllegalArgumentException("No folder selected")
                    persistDocumentPermission(uri, data.flags)
                    documents = enumerateAudioDocuments(uri)
                        .sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.path })
                    mapOf("count" to documents.size)
                } else {
                    val uris = ArrayList<Uri>()
                    data.clipData?.let { clip ->
                        for (index in 0 until clip.itemCount) uris.add(clip.getItemAt(index).uri)
                    } ?: data.data?.let { uris.add(it) }
                    uris.distinct().map { uri ->
                        persistDocumentPermission(uri, data.flags)
                        describeDocument(uri)
                    }
                }
                runOnUiThread {
                    pendingFolderResult = null
                    result.success(response)
                }
            } catch (error: Exception) {
                runOnUiThread {
                    pendingFolderResult = null
                    result.error("document_read_failed", error.message ?: "Could not read the selection", null)
                }
            }
        }
    }

    private fun enumerateAudioDocuments(treeUri: Uri): List<AudioDocument> {
        val rootId = DocumentsContract.getTreeDocumentId(treeUri)
        val folders = ArrayDeque<Folder>()
        val visited = HashSet<String>()
        val files = ArrayList<AudioDocument>()
        folders.add(Folder(rootId, ""))

        while (folders.isNotEmpty()) {
            val folder = folders.removeFirst()
            if (!visited.add(folder.documentId)) continue
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, folder.documentId)
            try {
                contentResolver.query(childrenUri, PROJECTION, null, null, null)?.use { cursor ->
                    val idColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                    val nameColumn = cursor.getColumnIndexOrThrow(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    val mimeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                    val sizeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                    while (cursor.moveToNext()) {
                        val id = cursor.getString(idColumn) ?: continue
                        val name = cursor.getString(nameColumn) ?: continue
                        val path = if (folder.path.isEmpty()) name else "${folder.path}/$name"
                        val mimeType = if (mimeColumn < 0) null else cursor.getString(mimeColumn)
                        if (mimeType == DocumentsContract.Document.MIME_TYPE_DIR) {
                            folders.add(Folder(id, path))
                        } else if (name.substringAfterLast('.', "").lowercase(Locale.ROOT) in AUDIO_EXTENSIONS) {
                            val size = if (sizeColumn < 0 || cursor.isNull(sizeColumn)) null else cursor.getLong(sizeColumn)
                            val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, id)
                            files.add(AudioDocument(path, uri, size))
                        }
                    }
                } ?: throw IllegalStateException("The folder could not be queried")
            } catch (exception: Exception) {
                if (folder.documentId == rootId) {
                    throw IllegalStateException("The selected folder could not be read", exception)
                }
                // A provider can deny a nested folder; register the accessible files.
            }
        }
        return files
    }

    private fun runFileOperation(result: MethodChannel.Result, action: () -> Any?) {
        fileExecutor.execute {
            try {
                result.success(action())
            } catch (exception: Exception) {
                result.error("file_read_failed", exception.message ?: "Could not read the file", null)
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (::folderSync.isInitialized) folderSync.resumed()
    }

    override fun onDestroy() {
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        pendingFolderResult?.error("activity_destroyed", "Folder selection was interrupted", null)
        pendingFolderResult = null
        fileExecutor.execute {
            try {
                metadataDescriptors.values.forEach { it.close() }
                metadataDescriptors.clear()
            } catch (_: Exception) {
                // The activity is closing; the stream has no further callers.
            }
        }
        fileExecutor.shutdown()
        super.onDestroy()
    }

    companion object {
        private val folderSyncHosts = java.util.WeakHashMap<FlutterEngine, FolderLibrarySync>()
        private const val CHANNEL = "dev.sonora.folder_import"
        private const val STARTUP_CHANNEL = "dev.sonora.startup"
        private const val FOLDER_REQUEST_CODE = 62191
        private const val DOCUMENT_REQUEST_CODE = 62192
        private const val MAX_PAGE_SIZE = 200
        private val AUDIO_EXTENSIONS = setOf(
            "flac", "wav", "wave", "m4a", "mp4", "alac", "aac", "mp3", "eac3", "ec3", "ac3",
        )
        private val PROJECTION = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
        )
    }
}
