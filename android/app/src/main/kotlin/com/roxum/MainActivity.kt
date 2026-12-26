package com.roxum

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.util.Log
import android.view.MotionEvent
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import androidx.annotation.NonNull
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream
import java.io.FileOutputStream
import java.io.OutputStream
import java.util.Collections
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONObject
import com.roxum.downloader.DownloadPlugin

class MainActivity : FlutterActivity() {
    private val TAG = "MainActivity"
    private val CORE_CHANNEL = "com.roxum"
    private val SAF_CHANNEL = "roxum/saf"
    private val PFD_CHANNEL = "roxum/pfd"
    private val PFD_EVENTS_CHANNEL = "roxum/pfd_events"
    private val SYSTEM_UI_CHANNEL = "roxum/system_ui"
    private val PICK_DIR_REQUEST = 9001
    private val PICK_FILE_REQUEST = 9002
    private val CREATE_FILE_REQUEST = 9003
    private val applyNavigation = Runnable { applyImmersiveNavigation() }
    private val pendingOpenFiles = Collections.synchronizedList(mutableListOf<String>())
    private val modelFds = mutableMapOf<String, ParcelFileDescriptor>()
    private var pendingCreateResult: MethodChannel.Result? = null
    private var pendingCreateBytes: ByteArray? = null
    private var pendingSafFileResult: MethodChannel.Result? = null
    private var immersiveNavigationEnabled = false
    private var imeVisible = false
    private var systemNavigationBarVisible = Build.VERSION.SDK_INT < Build.VERSION_CODES.R
    private var consumingBarTouch = false
    private var pendingSafResult: MethodChannel.Result? = null
    private var pfdEventSink: EventChannel.EventSink? = null

    private data class ProgressDialogHandle(
        val dialog: AlertDialog,
        val titleView: TextView,
        val progressBar: ProgressBar,
        val percentView: TextView,
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            window.decorView.setOnSystemUiVisibilityChangeListener { visibility ->
                val hidden =
                    visibility and View.SYSTEM_UI_FLAG_HIDE_NAVIGATION != 0
                systemNavigationBarVisible = !hidden
            }
        }
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    override fun onPostResume() {
        super.onPostResume()
        applyImmersiveNavigation()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyImmersiveNavigation()
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyImmersiveNavigation()
    }

    private fun restoreNavigationBar() {
        immersiveNavigationEnabled = false

        window.decorView.removeCallbacks(applyNavigation)

        window.decorView.post {
            val controller = WindowCompat.getInsetsController(
                window,
                window.decorView
            )

            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_DEFAULT

            controller.show(
                WindowInsetsCompat.Type.navigationBars()
            )

            window.decorView.post {
                val insets = ViewCompat.getRootWindowInsets(
                    window.decorView
                )
            }
        }
    }

    private fun navigationBarInsets(insets: WindowInsetsCompat): Insets {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return insets.getInsetsIgnoringVisibility(
                WindowInsetsCompat.Type.navigationBars(),
            )
        }
        val stable = insets.stableInsets
        if (stable.left + stable.right + stable.bottom > 0) {
            return Insets.of(stable.left, 0, stable.right, stable.bottom)
        }
        val bars = insets.getInsets(WindowInsetsCompat.Type.navigationBars())
        if (bars.left + bars.right + bars.bottom > 0) return bars
        return legacyNavigationBarInsets()
    }

    private fun legacyNavigationBarInsets(): Insets {
        val rotation = windowManager.defaultDisplay.rotation
        if (resources.configuration.orientation ==
            Configuration.ORIENTATION_LANDSCAPE
        ) {
            val width = systemDimension("navigation_bar_width")
            if (width > 0) {
                return if (rotation == Surface.ROTATION_270) {
                    Insets.of(width, 0, 0, 0)
                } else {
                    Insets.of(0, 0, width, 0)
                }
            }
        }
        val height = systemDimension("navigation_bar_height")
        return Insets.of(0, 0, 0, height)
    }

    private fun systemDimension(name: String): Int {
        val id = resources.getIdentifier(name, "dimen", "android")
        return if (id > 0) resources.getDimensionPixelSize(id) else 0
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (!immersiveNavigationEnabled || imeVisible) {
            consumingBarTouch = false
            return super.dispatchTouchEvent(event)
        }
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            val insets = ViewCompat.getRootWindowInsets(window.decorView)
            val barInsets = insets?.let(::navigationBarInsets)
            val width = window.decorView.width
            val height = window.decorView.height
            val inBar = barInsets != null && (
                (barInsets.bottom > 0 && event.y >= height - barInsets.bottom) ||
                    (barInsets.right > 0 && event.x >= width - barInsets.right) ||
                    (barInsets.left > 0 && event.x <= barInsets.left)
                )
            val barVisible = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                insets?.isVisible(WindowInsetsCompat.Type.navigationBars())
                    ?: false
            } else {
                systemNavigationBarVisible
            }
            consumingBarTouch = barVisible && inBar
        }
        if (consumingBarTouch) {
            if (event.actionMasked == MotionEvent.ACTION_UP ||
                event.actionMasked == MotionEvent.ACTION_CANCEL
            ) {
                consumingBarTouch = false
            }
            return true
        }
        return super.dispatchTouchEvent(event)
    }

    private fun applyImmersiveNavigation() {
        if (!immersiveNavigationEnabled) return

        val controller = WindowCompat.getInsetsController(window, window.decorView)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        controller.show(WindowInsetsCompat.Type.statusBars())
        controller.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        if (imeVisible) {
            controller.show(WindowInsetsCompat.Type.navigationBars())
        } else {
            controller.hide(WindowInsetsCompat.Type.navigationBars())
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            val hidden = window.decorView.systemUiVisibility and View.SYSTEM_UI_FLAG_HIDE_NAVIGATION != 0
            systemNavigationBarVisible = !hidden
        }
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DownloadPlugin.register(flutterEngine, applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CORE_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getLibraryPath" -> result.success(applicationInfo.nativeLibraryDir)
                "consumePendingOpenFiles" -> {
                    val files = pendingOpenFiles.toList()
                    pendingOpenFiles.clear()
                    result.success(files)
                }
                "getExtMediaPath" -> {
                    val mediaDir = context.getExternalMediaDirs().firstOrNull()
                    result.success(mediaDir?.absolutePath ?: "")
                }
                "getExtFilePath" -> {
                    val fileDir = getExternalFilesDir(null)
                    result.success(fileDir?.absolutePath ?: "")
                }
                else ->
                    result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SYSTEM_UI_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "enableImmersiveNavigation" -> {
                    immersiveNavigationEnabled = true

                    window.decorView.post {
                        applyImmersiveNavigation()
                    }

                    result.success(null)
                }
                "disableImmersiveNavigation" -> {
                    restoreNavigationBar()
                    result.success(null)
                }

                "getNavigationBarInsets" -> {
                    val insets = ViewCompat.getRootWindowInsets(window.decorView)
                        ?.let(::navigationBarInsets)
                    val density = resources.displayMetrics.density.toDouble()
                    result.success(
                        mapOf(
                            "left" to (insets?.left ?: 0).toDouble() / density,
                            "right" to (insets?.right ?: 0).toDouble() / density,
                            "bottom" to (insets?.bottom ?: 0).toDouble() / density,
                        ),
                    )
                }
                "setImeVisible" -> {
                    val visible = call.argument<Boolean>("visible") ?: false
                    if (visible != imeVisible) {
                        imeVisible = visible
                        window.decorView.removeCallbacks(applyNavigation)
                        window.decorView.post(applyNavigation)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SAF_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "createSafFile" -> {
                    if (pendingCreateResult != null) {
                        result.error("BUSY", "Picker already active", null)
                        return@setMethodCallHandler
                    }
                    val name = call.argument<String>("fileName") ?: "file"
                    pendingCreateBytes = call.argument<ByteArray>("bytes")
                    pendingCreateResult = result
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, name)
                        addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivityForResult(intent, CREATE_FILE_REQUEST)
                }

                "pickSafFile" -> {
                    if (pendingSafFileResult != null) {
                        result.error("BUSY", "Picker already active", null)
                        return@setMethodCallHandler
                    }
                    pendingSafFileResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    startActivityForResult(intent, PICK_FILE_REQUEST)
                }

                "pickSafDir" -> {
                    if (pendingSafResult != null) {
                        result.error("BUSY", "Picker already active", null)
                        return@setMethodCallHandler
                    }
                    pendingSafResult = result
                    launchSafPicker()
                }

               "readSafFileToLocal" -> {
                    val uriStr = call.argument<String>("uri")
                    val localPath = call.argument<String>("localPath")
                    if (uriStr == null || localPath == null) {
                        result.error("BAD_ARGS", "uri and localPath are required", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val input = contentResolver.openInputStream(Uri.parse(uriStr))
                                ?: throw IllegalStateException("Unable to open SAF input stream for $uriStr")
                            val target = File(localPath)
                            target.parentFile?.mkdirs()
                            input.use { src -> target.outputStream().use { out -> src.copyTo(out) } }
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            Log.e(TAG, "readSafFileToLocal failed", e)
                            runOnUiThread { result.error("READ_FAILED", e.message ?: e.javaClass.simpleName, null) }
                        }
                    }.start()
                }
                
                "cloneSafDir" -> {
                    val uriStr = call.argument<String>("uri")
                    if (uriStr == null) {
                        result.error("NO_URI", "Missing SAF uri", null)
                        return@setMethodCallHandler
                    }
                    val progress = showProgressDialog("Importing folder...")
                    Thread {
                        try {
                            val path = cloneSafDir(Uri.parse(uriStr), progress)
                            runOnUiThread {
                                dismissProgressDialog(progress)
                                result.success(path)
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                dismissProgressDialog(progress)
                                result.error("CLONE_FAILED", e.message, null)
                            }
                        }
                    }.start()
                }

                "openModelFd" -> {
                    val uriStr = call.argument<String>("uri")
                    if (uriStr == null) {
                        result.error("BAD_ARGS", "uri required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val pfd = contentResolver.openFileDescriptor(Uri.parse(uriStr), "r")
                            ?: throw IllegalStateException("Unable to open model")
                        modelFds[uriStr]?.close()
                        modelFds[uriStr] = pfd
                        result.success("/proc/self/fd/${pfd.fd}")
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", e.message, null)
                    }
                }

                "closeModelFd" -> {
                    val uriStr = call.argument<String>("uri")
                    modelFds.remove(uriStr)?.close()
                    result.success(null)
                }

                "syncImportedItem" -> {
                    val uriStr = call.argument<String>("sourceUri")
                    val localPath = call.argument<String>("localPath")
                    val isDirectory = call.argument<Boolean>("isDirectory") ?: false
                    if (uriStr == null || localPath == null) {
                        result.error("BAD_ARGS", "sourceUri and localPath are required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val sourceUri = Uri.parse(uriStr)
                        if (isDirectory) {
                            val tree = DocumentFile.fromTreeUri(this, sourceUri)
                                ?: throw IllegalArgumentException("Invalid SAF tree URI")
                            syncDirectoryToTree(File(localPath), tree)
                        } else {
                            syncFileToUri(File(localPath), sourceUri)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SYNC_FAILED", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PFD_EVENTS_CHANNEL,
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                pfdEventSink = events
            }

            override fun onCancel(arguments: Any?) {
                pfdEventSink = null
            }
        })
    }

    override fun onDestroy() {
        window.decorView.removeCallbacks(applyNavigation)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            window.decorView.setOnSystemUiVisibilityChangeListener(null)
        }
        super.onDestroy()
    }

    private fun uriHash(s: String): String = java.security.MessageDigest.getInstance("SHA-1")
        .digest(s.toByteArray())
        .joinToString("") { "%02x".format(it) }
        .take(16)

    private fun launchSafPicker() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        startActivityForResult(intent, PICK_DIR_REQUEST)
    }

    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?
    ) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == CREATE_FILE_REQUEST) {
            val result = pendingCreateResult
            val bytes = pendingCreateBytes
            pendingCreateResult = null
            pendingCreateBytes = null
            val uri = data?.data
            if (result == null) return
            if (resultCode != Activity.RESULT_OK || uri == null || bytes == null) {
                result.success(null)
                return
            }
            try {
                contentResolver.openOutputStream(uri, "wt")?.use { it.write(bytes) }
                    ?: throw IllegalStateException("Unable to open output")
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
                result.success(uri.toString())
            } catch (e: Exception) {
                result.error("WRITE_FAILED", e.message, null)
            }
            return
        }

        if (requestCode == PICK_FILE_REQUEST) {
            val result = pendingSafFileResult
            pendingSafFileResult = null
            val uri = data?.data
            if (result == null) return
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
            result.success(mapOf(
                "uri" to uri.toString(),
                "name" to (queryDisplayName(uri) ?: "file"),
            ))
            return
        }

        if (requestCode != PICK_DIR_REQUEST) return

        val result = pendingSafResult
        pendingSafResult = null

        if (result == null || resultCode != Activity.RESULT_OK || data == null) {
            result?.success(null)
            return
        }

        val uri = data.data ?: run {
            result.success(null)
            return
        }

        contentResolver.takePersistableUriPermission(
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        )

        result.success(uri.toString())
    }


    private fun cloneSafDir(treeUri: Uri, progress: ProgressDialogHandle): String {
        val src = DocumentFile.fromTreeUri(this, treeUri) ?: throw IllegalArgumentException("Invalid SAF tree URI")

        val projectsRoot = File("/storage/emulated/0/Android/media/$packageName/Projects")
        if (!projectsRoot.exists()) projectsRoot.mkdirs()

        val name = src.name ?: "ImportedProject"
        val target = uniqueProjectDir(projectsRoot, name, treeUri.toString())
        val totalBytes = calculateDocumentBytes(src)
        val copiedBytes = AtomicLong(0L)
        val manifest = mutableMapOf<String, String>()

        updateProgressDialog(progress, "Importing folder...", 0L, totalBytes)
        copySafRecursive(src, target, progress, totalBytes, copiedBytes, manifest)
        writeSourceMetadata(
            File(target, ".roxum_source.json"),
            treeUri.toString(),
            src.name ?: target.name,
            "directory",
            target.absolutePath,
        )
        writeManifest(File(target, ".roxum_manifest.json"), manifest)
        return target.absolutePath
    }

    private fun writeManifest(file: File, manifest: Map<String, String>) {
        val json = JSONObject()
        manifest.forEach { (localPath, uri) ->
            if (!localPath.contains("/.git/") && !localPath.endsWith("/.git")) {
                json.put(localPath, uri)
            }
        }
        file.writeText(json.toString())
    }

    private fun calculateDocumentBytes(src: DocumentFile): Long {
        return if (src.isDirectory) {
            src.listFiles().sumOf { calculateDocumentBytes(it) }
        } else {
            src.length().coerceAtLeast(0L)
        }
    }

    private fun copySafRecursive(
        src: DocumentFile,
        dest: File,
        progress: ProgressDialogHandle,
        totalBytes: Long?,
        copiedBytes: AtomicLong,
        manifest: MutableMap<String, String>,
    ) {
        if (src.isDirectory) {
            if (!dest.exists()) dest.mkdirs()
            src.listFiles().forEach { child ->
                val childDest = File(dest, child.name ?: "unknown")
                copySafRecursive(child, childDest, progress, totalBytes, copiedBytes, manifest)
            }
        } else {
            dest.parentFile?.let { if (!it.exists()) it.mkdirs() }
            manifest[dest.absolutePath] = src.uri.toString()
            dest.parentFile?.let {
                if (!it.exists()) it.mkdirs()
            }
            contentResolver.openInputStream(src.uri)?.use { input ->
                dest.outputStream().use { output ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        val copied = copiedBytes.addAndGet(read.toLong())
                        updateProgressDialog(progress, "Importing folder...", copied, totalBytes)
                    }
                    output.flush()
                }
            }
        }
    }

    private fun syncFileToUri(localFile: File, sourceUri: Uri) {
        val bytes = localFile.readBytes()
        contentResolver.openOutputStream(sourceUri, "wt")?.use { output ->
            output.write(bytes)
        } ?: throw IllegalStateException("Unable to open SAF output stream")
    }

    private fun syncDirectoryToTree(localDir: File, targetRoot: DocumentFile) {
        targetRoot.listFiles().forEach { child ->
            child.delete()
        }

        localDir.listFiles()?.forEach { child ->
            if (child.name == ".roxum_source.json" || child.name?.endsWith(".roxum_source.json") == true) {
                return@forEach
            }

            if (child.isDirectory) {
                val childTarget = ensureChildDirectory(targetRoot, child.name ?: "unknown")
                syncDirectoryToTree(child, childTarget)
            } else {
                syncFileToDocument(child, targetRoot)
            }
        }
    }

    private fun ensureChildDirectory(parent: DocumentFile, name: String): DocumentFile {
        val existing = parent.findFile(name)
        if (existing != null) {
            if (existing.isDirectory) {
                return existing
            }
            existing.delete()
        }

        return parent.createDirectory(name)
            ?: throw IllegalStateException("Unable to create SAF directory: $name")
    }

    private fun syncFileToDocument(localFile: File, targetRoot: DocumentFile) {
        val name = localFile.name
        val existing = targetRoot.findFile(name)
        if (existing != null) {
            existing.delete()
        }

        val targetFile = targetRoot.createFile("application/octet-stream", name)
            ?: throw IllegalStateException("Unable to create SAF file: $name")

        contentResolver.openOutputStream(targetFile.uri, "wt")?.use { output ->
            localFile.inputStream().use { input ->
                input.copyTo(output)
            }
        } ?: throw IllegalStateException("Unable to open SAF output stream for $name")
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null) return

        val action = intent.action ?: return
        val uris = mutableListOf<Uri>()

        when (action) {
            Intent.ACTION_VIEW -> {
                intent.data?.let { uris.add(it) }
            }

            Intent.ACTION_SEND -> {
                val streamUri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                if (streamUri != null) {
                    uris.add(streamUri)
                } else {
                    intent.data?.let { uris.add(it) }
                }
            }

            Intent.ACTION_SEND_MULTIPLE -> {
                val list = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                if (list != null) {
                    uris.addAll(list)
                }
            }
        }

        if (uris.isEmpty()) return

        uris.forEach { uri ->
            grantReadPermissionIfNeeded(intent, uri)
        }

        val progress = showProgressDialog("Importing shared file...")
        Thread {
            try {
                uris.forEachIndexed { index, uri ->
                    val title = if (uris.size == 1) {
                        "Importing shared file..."
                    } else {
                        "Importing shared file ${index + 1} of ${uris.size}..."
                    }
                    val importedPath = importUriToAppFile(uri, progress, title)
                    if (importedPath != null) {
                        pendingOpenFiles.add(importedPath)
                    }
                }
            } finally {
                runOnUiThread {
                    dismissProgressDialog(progress)
                }
            }
        }.start()
    }

    private fun grantReadPermissionIfNeeded(intent: Intent, uri: Uri) {
        val flags = intent.flags
        val hasReadPermission =
            (flags and Intent.FLAG_GRANT_READ_URI_PERMISSION) == Intent.FLAG_GRANT_READ_URI_PERMISSION
        if (!hasReadPermission) return

        try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {
        }
    }

    private fun importUriToAppFile(uri: Uri, progress: ProgressDialogHandle, title: String): String? {
        val targetRoot = File("/storage/emulated/0/Android/media/$packageName/Files")
        if (!targetRoot.exists()) targetRoot.mkdirs()

        val preferredName = queryDisplayName(uri)
            ?: uri.lastPathSegment
            ?: "shared_file"
        val sanitizedName = preferredName.replace('/', '_')
        val targetFile = buildUniqueFile(targetRoot, sanitizedName)
        val totalBytes = queryUriSize(uri)

        return try {
            copyUriToFile(uri, targetFile, progress, title, totalBytes) ?: return null
            writeSourceMetadata(
                File("${targetFile.absolutePath}.roxum_source.json"),
                uri.toString(),
                sanitizedName,
                "file",
                targetFile.absolutePath,
            )
            targetFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun queryUriSize(uri: Uri): Long? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (index != -1 && cursor.moveToFirst() && !cursor.isNull(index)) {
                    cursor.getLong(index)
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun showProgressDialog(title: String): ProgressDialogHandle {
        val isDarkTheme = isDarkAppTheme()
        val backgroundStart = if (isDarkTheme) 0xff2b2b2b.toInt() else 0xfffafafa.toInt()
        val backgroundEnd = if (isDarkTheme) 0xff1a1a1a.toInt() else 0xfff0f0f0.toInt()
        val textColor = if (isDarkTheme) Color.WHITE else Color.parseColor("#1f1f1f")
        val secondaryTextColor = if (isDarkTheme) Color.parseColor("#d9d9d9") else Color.parseColor("#5a5a5a")
        val progressColor = Color.parseColor("#0e639c")

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 40, 48, 28)
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(backgroundStart, backgroundEnd),
            ).apply {
                cornerRadius = resources.displayMetrics.density * 20
            }
        }

        val titleView = TextView(this).apply {
            text = title
            textSize = 18f
            setTextColor(textColor)
        }

        val progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            isIndeterminate = true
            max = 1000
            progressTintList = ColorStateList.valueOf(progressColor)
            indeterminateTintList = ColorStateList.valueOf(progressColor)
        }

        val percentView = TextView(this).apply {
            text = "Working..."
            textSize = 13f
            setTextColor(secondaryTextColor)
        }

        container.addView(titleView)
        container.addView(
            progressBar,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = 24
                bottomMargin = 16
            },
        )
        container.addView(percentView)

        val dialog = AlertDialog.Builder(this)
            .setCancelable(false)
            .setView(container)
            .create()
        dialog.window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        dialog.show()

        return ProgressDialogHandle(dialog, titleView, progressBar, percentView)
    }

    private fun isDarkAppTheme(): Boolean {
        return try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            prefs.getString("flutter.savedAppTheme", null) != "light"
        } catch (_: Exception) {
            true
        }
    }

    private fun dismissProgressDialog(progress: ProgressDialogHandle) {
        if (progress.dialog.isShowing) {
            progress.dialog.dismiss()
        }
    }

    private fun updateProgressDialog(
        progress: ProgressDialogHandle,
        title: String,
        copiedBytes: Long,
        totalBytes: Long?,
    ) {
        runOnUiThread {
            progress.titleView.text = title
            if (totalBytes == null || totalBytes <= 0L) {
                progress.progressBar.isIndeterminate = true
                progress.percentView.text = "Working..."
                return@runOnUiThread
            }

            val clampedCopied = copiedBytes.coerceAtMost(totalBytes)
            val percent = ((clampedCopied * 1000L) / totalBytes).toInt()
            progress.progressBar.isIndeterminate = false
            progress.progressBar.progress = percent
            progress.percentView.text = "${clampedCopied * 100 / totalBytes}%"
        }
    }

    private fun copyUriToFile(
        uri: Uri,
        targetFile: File,
        progress: ProgressDialogHandle,
        title: String,
        totalBytes: Long?,
    ): String? {
        contentResolver.openInputStream(uri)?.use { input ->
            targetFile.outputStream().use { output ->
                copyStreamWithProgress(input, output, progress, title, totalBytes)
            }
        } ?: return null

        return targetFile.absolutePath
    }

    private fun copyStreamWithProgress(
        input: InputStream,
        output: OutputStream,
        progress: ProgressDialogHandle,
        title: String,
        totalBytes: Long?,
    ) {
        val buffer = ByteArray(256 * 1024)
        var copiedBytes = 0L
        updateProgressDialog(progress, title, copiedBytes, totalBytes)

        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            output.write(buffer, 0, read)
            copiedBytes += read.toLong()
            updateProgressDialog(progress, title, copiedBytes, totalBytes)
        }

        output.flush()
    }

    private fun writeSourceMetadata(
        metadataFile: File,
        sourceUri: String,
        name: String,
        type: String,
        localRootPath: String,
    ) {
        try {
            metadataFile.parentFile?.mkdirs()
            val payload = JSONObject()
                .put("sourceUri", sourceUri)
                .put("name", name)
                .put("type", type)
                .put("localRootPath", localRootPath)
                .put("syncedAt", System.currentTimeMillis())
            metadataFile.writeText(payload.toString())
        } catch (_: Exception) {
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index != -1 && cursor.moveToFirst()) {
                    cursor.getString(index)
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun uniqueProjectDir(root: File, baseName: String, treeUri: String): File {
        val existing = root.listFiles()?.firstOrNull { dir ->
            val meta = File(dir, ".roxum_source.json")
            meta.exists() && JSONObject(meta.readText()).optString("sourceUri") == treeUri
        }
        if (existing != null) return existing

        var candidate = File(root, baseName)
        var i = 2
        while (candidate.exists()) {
            candidate = File(root, "$baseName-$i")
            i++
        }
        return candidate
    }

    private fun buildUniqueFile(directory: File, baseName: String): File {
        val dotIndex = baseName.lastIndexOf('.')
        val name = if (dotIndex > 0) baseName.substring(0, dotIndex) else baseName
        val ext = if (dotIndex > 0) baseName.substring(dotIndex) else ""

        var candidate = File(directory, "$name$ext")
        var i = 1
        while (candidate.exists()) {
            candidate = File(directory, "$name-$i$ext")
            i++
        }
        return candidate
    }
}
