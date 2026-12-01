package com.ygkim.book_scan

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/**
 * 백업·복원용 메서드 채널 'bookscan/backup'.
 *  - freeSpace(path): 그 경로가 있는 저장소의 남은 바이트
 *  - saveFile(path, name): 저장 창(ACTION_CREATE_DOCUMENT)으로 위치를 고르게 하고 임시 파일을 조금씩 복사
 *  - openFile(destDir): 파일 고르기 창(ACTION_OPEN_DOCUMENT)으로 고른 파일을 destDir/import.zip 으로 조금씩 복사
 * 비밀폴더용 채널 'bookscan/secure':
 *  - setSecure(on): 창에 FLAG_SECURE 를 켜고 끈다(켜져 있는 동안 스크린샷·최근 앱 미리보기가 검게 나온다)
 * 명함 → 연락처 채널 'bookscan/contacts' 는 ContactsBridge.kt (13단계).
 * 공유로 받기 채널 'bookscan/share' (14단계): ACTION_SEND·SEND_MULTIPLE 로 들어온 content:// 사진을
 *  앱 캐시(cache/shared_in)로 복사해 파일 경로 목록으로 넘긴다.
 *  - getInitial(): Flutter 가 준비되면 한 번 부른다. 모인 경로 목록을 돌려주고 비운다(복사가 끝날 때까지 기다린다).
 *  - 앱이 켜져 있는 동안 새 공유가 오면(onNewIntent) 네이티브가 invokeMethod('shared', 경로 목록)으로 밀어준다.
 * 결과는 {status: saved|ok|cancel|error, message?, path?, size?}. 파일 전체를 메모리에 올리지 않는다.
 */
// local_auth(지문·화면 잠금)가 FragmentActivity 를 요구해서 FlutterFragmentActivity 를 쓴다.
class MainActivity : FlutterFragmentActivity() {
    private var pending: MethodChannel.Result? = null
    private var pendingArg: String? = null
    private val main = Handler(Looper.getMainLooper())
    private var contacts: ContactsBridge? = null

    // 공유로 받기 상태 (모두 메인 스레드에서만 만진다)
    private var shareChannel: MethodChannel? = null
    private var shareReady = false
    private var shareCopying = 0
    private var shareWaiter: MethodChannel.Result? = null
    private val sharePaths = ArrayList<String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        OcrModules(this, flutterEngine.dartExecutor.binaryMessenger).attach()
        contacts = ContactsBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bookscan/share").also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (call.method == "getInitial") {
                    shareReady = true
                    if (shareCopying > 0) shareWaiter = result else result.success(drainShare())
                } else {
                    result.notImplemented()
                }
            }
        }
        handleShareIntent(intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bookscan/secure")
            .setMethodCallHandler { call, result ->
                if (call.method == "setSecure") {
                    val on = call.argument<Boolean>("on") ?: false
                    runOnUiThread {
                        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(on)
                    }
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bookscan/backup")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "freeSpace" -> {
                        try {
                            val p = call.argument<String>("path") ?: filesDir.path
                            result.success(StatFs(p).availableBytes)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    "saveFile" -> {
                        val path = call.argument<String>("path")
                        val name = call.argument<String>("name") ?: "backup.zip"
                        if (path == null || !File(path).exists()) {
                            result.success(fail("저장할 백업 파일을 찾지 못했습니다."))
                        } else if (pending != null) {
                            result.success(fail("다른 저장 작업이 진행 중입니다. 잠시 뒤에 다시 해 주세요."))
                        } else {
                            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "application/zip"
                                putExtra(Intent.EXTRA_TITLE, name)
                            }
                            launch(intent, REQ_SAVE, path, result)
                        }
                    }
                    "openFile" -> {
                        val dir = call.argument<String>("destDir")
                        if (dir == null) {
                            result.success(fail("가져올 위치를 정하지 못했습니다."))
                        } else if (pending != null) {
                            result.success(fail("다른 작업이 진행 중입니다. 잠시 뒤에 다시 해 주세요."))
                        } else {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                                putExtra(
                                    Intent.EXTRA_MIME_TYPES,
                                    arrayOf("application/zip", "application/x-zip-compressed", "application/octet-stream")
                                )
                            }
                            launch(intent, REQ_OPEN, dir, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleShareIntent(intent)
    }

    private fun drainShare(): List<String> {
        val out = ArrayList(sharePaths)
        sharePaths.clear()
        return out
    }

    /** 공유 intent 면 사진을 캐시로 복사하고 intent 를 비운다(회전·프로세스 재시작 때 같은 사진을 또 받지 않게). */
    private fun handleShareIntent(i: Intent?) {
        if (i == null) return
        val action = i.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        // 최근 앱 목록에서 다시 열린 경우는 이미 처리한 공유다
        if ((i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            setIntent(Intent(Intent.ACTION_MAIN))
            return
        }
        val uris = LinkedHashSet<Uri>()
        i.clipData?.let { cd -> for (k in 0 until cd.itemCount) cd.getItemAt(k).uri?.let { uris.add(it) } }
        try {
            if (action == Intent.ACTION_SEND) {
                val u = if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else @Suppress("DEPRECATION") i.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                if (u != null) uris.add(u)
            } else {
                val l = if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else @Suppress("DEPRECATION") i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                l?.forEach { uris.add(it) }
            }
        } catch (_: Exception) {}
        // 처리한 intent 는 비운다
        i.removeExtra(Intent.EXTRA_STREAM)
        i.clipData = null
        setIntent(Intent(Intent.ACTION_MAIN))
        if (uris.isEmpty()) return
        shareCopying++
        val list = ArrayList(uris)
        Thread {
            val paths = ArrayList<String>()
            try {
                val dir = File(cacheDir, "shared_in")
                dir.mkdirs()
                // 하루 지난 옛 복사본은 지운다 (읽는 쪽은 바이트를 이미 메모리로 가져간 뒤라 안전)
                val old = System.currentTimeMillis() - 24L * 3600 * 1000
                dir.listFiles()?.forEach { if (it.lastModified() < old) it.delete() }
                val stamp = System.currentTimeMillis()
                list.forEachIndexed { n, u ->
                    try {
                        val mime = contentResolver.getType(u)
                        if (mime != null && !mime.startsWith("image/")) return@forEachIndexed
                        val f = File(dir, "${stamp}_${n}_${safeName(u, mime)}")
                        val ins = contentResolver.openInputStream(u) ?: return@forEachIndexed
                        try {
                            ins.use { src -> FileOutputStream(f).use { o -> src.copyTo(o, 1 shl 20); o.flush() } }
                            paths.add(f.path)
                        } catch (e: Exception) {
                            f.delete()
                        }
                    } catch (_: Exception) {}
                }
            } catch (_: Exception) {}
            main.post { finishShareCopy(paths) }
        }.start()
    }

    private fun safeName(u: Uri, mime: String?): String {
        var name: String? = null
        try {
            contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) name = c.getString(0)
            }
        } catch (_: Exception) {}
        var n = (name ?: u.lastPathSegment ?: "image").replace(Regex("[^A-Za-z0-9._-]"), "_")
        if (n.length > 60) n = n.takeLast(60)
        if (!n.contains('.')) {
            val ext = when (mime) {
                "image/png" -> "png"
                "image/webp" -> "webp"
                "image/heic" -> "heic"
                "image/heif" -> "heif"
                else -> "jpg"
            }
            n = "$n.$ext"
        }
        return n
    }

    private fun finishShareCopy(paths: List<String>) {
        sharePaths.addAll(paths)
        shareCopying--
        if (!shareReady || shareCopying > 0) return
        val w = shareWaiter
        if (w != null) {
            shareWaiter = null
            w.success(drainShare())
        } else if (sharePaths.isNotEmpty()) {
            shareChannel?.invokeMethod("shared", drainShare())
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (contacts?.onPermissionResult(requestCode) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun fail(msg: String): Map<String, Any?> = mapOf("status" to "error", "message" to msg)

    private fun launch(intent: Intent, code: Int, arg: String, result: MethodChannel.Result) {
        pending = result
        pendingArg = arg
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, code)
        } catch (e: Exception) {
            complete(fail("파일 선택 창을 열지 못했습니다."))
        }
    }

    private fun complete(map: Map<String, Any?>) {
        val r = pending
        pending = null
        pendingArg = null
        r?.success(map)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQ_SAVE && requestCode != REQ_OPEN) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val uri: Uri? = data?.data
        val arg = pendingArg
        if (resultCode != Activity.RESULT_OK || uri == null || arg == null) {
            complete(mapOf("status" to "cancel"))
            return
        }
        // 큰 파일일 수 있으니 화면을 막지 않도록 다른 스레드에서 복사한다.
        Thread {
            val out: Map<String, Any?> = try {
                if (requestCode == REQ_SAVE) saveTo(uri, arg) else openFrom(uri, arg)
            } catch (e: Exception) {
                if (requestCode == REQ_SAVE) {
                    try { DocumentsContract.deleteDocument(contentResolver, uri) } catch (_: Exception) {}
                    fail("저장하지 못했습니다. 저장 공간이 부족하거나 그 위치에 쓸 수 없습니다.")
                } else {
                    fail("파일을 읽지 못했습니다. 저장 공간이 부족하거나 파일이 없어졌을 수 있습니다.")
                }
            }
            main.post { complete(out) }
        }.start()
    }

    private fun saveTo(uri: Uri, path: String): Map<String, Any?> {
        val src = File(path)
        val os = contentResolver.openOutputStream(uri, "wt")
            ?: return fail("그 위치에 쓸 수 없습니다. 다른 위치를 골라 주세요.")
        var total = 0L
        os.use { o ->
            FileInputStream(src).use { i ->
                val buf = ByteArray(1 shl 20)
                while (true) {
                    val n = i.read(buf)
                    if (n < 0) break
                    o.write(buf, 0, n)
                    total += n
                }
                o.flush()
            }
        }
        if (total != src.length()) throw RuntimeException("size mismatch")
        return mapOf("status" to "saved", "size" to total)
    }

    private fun openFrom(uri: Uri, destDir: String): Map<String, Any?> {
        val dir = File(destDir)
        dir.mkdirs()
        val dest = File(dir, "import.zip")
        if (dest.exists()) dest.delete()
        val ins = contentResolver.openInputStream(uri) ?: return fail("그 파일을 열 수 없습니다.")
        var total = 0L
        try {
            ins.use { i ->
                FileOutputStream(dest).use { o ->
                    val buf = ByteArray(1 shl 20)
                    while (true) {
                        val n = i.read(buf)
                        if (n < 0) break
                        o.write(buf, 0, n)
                        total += n
                    }
                    o.flush()
                }
            }
        } catch (e: Exception) {
            dest.delete()
            throw e
        }
        return mapOf("status" to "ok", "path" to dest.path, "size" to total)
    }

    companion object {
        private const val REQ_SAVE = 7101
        private const val REQ_OPEN = 7102
    }
}
