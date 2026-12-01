package com.ygkim.book_scan

import android.app.Activity
import com.google.android.gms.common.api.OptionalModuleApi
import com.google.android.gms.common.moduleinstall.InstallStatusListener
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import com.google.mlkit.vision.text.devanagari.DevanagariTextRecognizerOptions
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 추가 OCR 언어 모델(중국어 zh, 일본어 ja, 데바나가리 hi)을 Google Play 서비스에서 받는 메서드 채널 'bookscan/ocr_modules'.
 *  - status(lang): bool 설치 여부 (Play 서비스가 없거나 실패하면 false)
 *  - install(lang): 받기. 진행 중에는 앱 쪽으로 'progress' {lang, state, done, total} 를 보내고, 끝나면 {status: ok|error|unavailable}
 *  - release(lang): 앱이 더는 쓰지 않는다고 알림 (공간이 모자랄 때 Play 서비스가 정리할 수 있다. 바로 지워진다는 보장은 없음)
 * 한국어(기본)는 앱에 묶여 있어 여기에 없다. 모델은 우리 서버가 아니라 Google Play 서비스가 내려준다.
 */
class OcrModules(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "bookscan/ocr_modules")

    private fun recognizer(lang: String): TextRecognizer? = when (lang) {
        "zh" -> TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
        "ja" -> TextRecognition.getClient(JapaneseTextRecognizerOptions.Builder().build())
        "hi" -> TextRecognition.getClient(DevanagariTextRecognizerOptions.Builder().build())
        else -> null
    }

    fun attach() {
        channel.setMethodCallHandler { call, result ->
            val lang = call.argument<String>("lang") ?: ""
            when (call.method) {
                "status" -> status(lang, result)
                "install" -> install(lang, result)
                "release" -> release(lang, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun status(lang: String, result: MethodChannel.Result) {
        val rec = recognizer(lang) ?: return result.success(false)
        try {
            ModuleInstall.getClient(activity).areModulesAvailable(rec as OptionalModuleApi)
                .addOnSuccessListener { rec.close(); result.success(it.areModulesAvailable()) }
                .addOnFailureListener { rec.close(); result.success(false) }
        } catch (e: Exception) {
            rec.close()
            result.success(false)
        }
    }

    private fun install(lang: String, result: MethodChannel.Result) {
        val rec = recognizer(lang) ?: return result.success(mapOf("status" to "error"))
        val client = ModuleInstall.getClient(activity)
        var done = false
        fun finish(status: String, listener: InstallStatusListener?) {
            if (done) return
            done = true
            if (listener != null) client.unregisterListener(listener)
            rec.close()
            result.success(mapOf("status" to status))
        }
        val listener = object : InstallStatusListener {
            override fun onInstallStatusUpdated(u: ModuleInstallStatusUpdate) {
                val p = u.progressInfo
                channel.invokeMethod(
                    "progress",
                    mapOf(
                        "lang" to lang,
                        "state" to u.installState,
                        "done" to (p?.bytesDownloaded ?: 0L),
                        "total" to (p?.totalBytesToDownload ?: 0L),
                    )
                )
                when (u.installState) {
                    ModuleInstallStatusUpdate.InstallState.STATE_COMPLETED -> finish("ok", this)
                    ModuleInstallStatusUpdate.InstallState.STATE_FAILED,
                    ModuleInstallStatusUpdate.InstallState.STATE_CANCELED -> finish("error", this)
                }
            }
        }
        try {
            val req = ModuleInstallRequest.newBuilder().addApi(rec as OptionalModuleApi).setListener(listener).build()
            client.installModules(req)
                .addOnSuccessListener { if (it.areModulesAlreadyInstalled()) finish("ok", listener) }
                .addOnFailureListener { finish("unavailable", listener) }
        } catch (e: Exception) {
            finish("unavailable", listener)
        }
    }

    private fun release(lang: String, result: MethodChannel.Result) {
        val rec = recognizer(lang) ?: return result.success(false)
        try {
            ModuleInstall.getClient(activity).releaseModules(rec as OptionalModuleApi)
                .addOnSuccessListener { rec.close(); result.success(true) }
                .addOnFailureListener { rec.close(); result.success(false) }
        } catch (e: Exception) {
            rec.close()
            result.success(false)
        }
    }
}
