package com.ygkim.book_scan

import android.Manifest
import android.accounts.AccountManager
import android.content.ContentProviderOperation
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

/**
 * 명함 → 연락처 저장용 채널 'bookscan/contacts' (13단계).
 *  - hasPermission: {granted}
 *  - requestPermission: 시스템 권한 창 → {granted, permanent}  (permanent = 다시 묻지 않음 상태)
 *  - listAccounts: 연락처를 저장할 수 있는 계정 목록 [{key, name, type, label}] (name·type 이 null 이면 기기에만 저장)
 *  - insert: 체크한 계정마다 연락처 1건을 ContactsContract 로 저장 → {status, saved:[key], failed:[key]}
 *  - insertIntent: 권한 없이 연락처 앱의 '새 연락처' 화면으로 넘기기
 * 계정 종류(type)는 기기마다 다르므로(삼성 등) 고정값을 쓰지 않고 기기가 알려 주는 값을 그대로 쓴다.
 * 오류 코드는 사람에게 보이지 않게 Dart 쪽에서 한국어 안내로 바꾼다.
 */
class ContactsBridge(private val activity: MainActivity, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private var pendingPerm: MethodChannel.Result? = null

    // 저장에 꼭 필요한 권한은 연락처 읽기·쓰기 둘뿐이다.
    // GET_ACCOUNTS 는 계정 이름을 더 잘 보여 주는 데만 쓰므로 함께 묻되, 없어도 저장은 된다
    // (15단계: 셋 다 요구하면 기기에 따라 GET_ACCOUNTS 만 허용되지 않아 저장이 영영 막힐 수 있었다).
    private val perms = arrayOf(
        Manifest.permission.READ_CONTACTS,
        Manifest.permission.WRITE_CONTACTS
    )
    private val askPerms = arrayOf(
        Manifest.permission.READ_CONTACTS,
        Manifest.permission.WRITE_CONTACTS,
        Manifest.permission.GET_ACCOUNTS
    )

    init {
        MethodChannel(messenger, "bookscan/contacts").setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(mapOf("granted" to granted()))
                "requestPermission" -> requestPermission(result)
                "listAccounts" -> {
                    if (!granted()) {
                        result.success(mapOf("status" to "denied"))
                    } else {
                        Thread {
                            // 목록을 못 읽어도 '휴대폰(기기에만 저장)' 하나는 늘 돌려준다
                            val out: Map<String, Any?> = try {
                                mapOf("status" to "ok", "accounts" to listAccounts())
                            } catch (e: Throwable) {
                                mapOf("status" to "ok", "accounts" to listOf(deviceOnly()), "error" to e.toString())
                            }
                            main.post { result.success(out) }
                        }.start()
                    }
                }
                "insert" -> {
                    if (!granted()) {
                        result.success(mapOf("status" to "denied"))
                    } else {
                        @Suppress("UNCHECKED_CAST")
                        val accounts = (call.argument<List<Map<String, Any?>>>("accounts")) ?: emptyList()
                        @Suppress("UNCHECKED_CAST")
                        val card = (call.argument<Map<String, Any?>>("card")) ?: emptyMap()
                        val photo = call.argument<ByteArray>("photo")
                        Thread {
                            val out: Map<String, Any?> = try {
                                insert(accounts, card, photo)
                            } catch (e: Throwable) {
                                mapOf("status" to "error", "saved" to emptyList<String>(), "failed" to emptyList<String>(), "errors" to listOf(e.toString()))
                            }
                            main.post { result.success(out) }
                        }.start()
                    }
                }
                "insertIntent" -> {
                    @Suppress("UNCHECKED_CAST")
                    val card = (call.argument<Map<String, Any?>>("card")) ?: emptyMap()
                    result.success(insertIntent(card))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun granted(): Boolean = perms.all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (granted()) {
            result.success(mapOf("granted" to true, "permanent" to false))
            return
        }
        // 앞 요청의 결과가 끝내 오지 않았으면(창이 닫히거나 화면이 다시 만들어진 경우) 그 요청은 거절로 끝내고
        // 새로 묻는다. 예전에는 여기서 늘 거절을 돌려줘서, 한 번 꼬이면 앱을 끌 때까지 저장이 막혔다.
        pendingPerm?.let {
            pendingPerm = null
            try { it.success(mapOf("granted" to granted(), "permanent" to false)) } catch (_: Exception) {}
        }
        pendingPerm = result
        try {
            activity.requestPermissions(askPerms, REQ_PERM)
        } catch (e: Exception) {
            pendingPerm = null
            result.success(mapOf("granted" to false, "permanent" to false))
        }
    }

    /** MainActivity.onRequestPermissionsResult 에서 부른다. 내 요청이면 true. */
    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQ_PERM) return false
        val r = pendingPerm
        pendingPerm = null
        val ok = granted()
        // 방금 물었는데 거절됐고 다시 묻는 창을 보일 수 없으면 '다시 묻지 않음'
        val permanent = !ok && perms.none { activity.shouldShowRequestPermissionRationale(it) }
        r?.success(mapOf("granted" to ok, "permanent" to permanent))
        return true
    }

    private fun isDeviceLocal(type: String?, name: String?): Boolean {
        if (type.isNullOrEmpty() && name.isNullOrEmpty()) return true
        if (type == name) return true
        val t = (type ?: "").lowercase()
        return t.contains("contact.phone") || t.contains("local")
    }

    private fun deviceOnly(): Map<String, Any?> =
        mapOf("key" to "|", "name" to null, "type" to null, "label" to "휴대폰 (기기에만 저장)", "local" to true)

    private fun listAccounts(): List<Map<String, Any?>> {
        val am = AccountManager.get(activity)
        val pm = activity.packageManager
        // 계정 종류 → 사람이 읽는 이름 (기기가 알려 주는 값)
        val typeLabels = HashMap<String, String>()
        try {
            for (d in am.authenticatorTypes) {
                try {
                    val l = pm.getText(d.packageName, d.labelId, null)?.toString()
                    if (!l.isNullOrBlank()) typeLabels[d.type] = l
                } catch (_: Exception) {
                }
            }
        } catch (_: Exception) {
        }
        // 연락처를 동기화하는 계정 종류만 (AccountManager 에는 연락처와 상관없는 계정도 많다)
        val contactTypes = HashSet<String>()
        try {
            for (s in ContentResolver.getSyncAdapterTypes()) {
                if (s.authority == ContactsContract.AUTHORITY) contactTypes.add(s.accountType)
            }
        } catch (_: Exception) {
        }

        val found = LinkedHashMap<String, Pair<String?, String?>>() // key → (name, type)
        // 기기에만 저장 (계정 없음)
        found["|"] = Pair(null, null)
        try {
            activity.contentResolver.query(
                ContactsContract.RawContacts.CONTENT_URI,
                arrayOf(ContactsContract.RawContacts.ACCOUNT_NAME, ContactsContract.RawContacts.ACCOUNT_TYPE),
                "${ContactsContract.RawContacts.DELETED}=0", null, null
            )?.use { c ->
                while (c.moveToNext()) {
                    val n = c.getString(0)
                    val t = c.getString(1)
                    if (n.isNullOrEmpty() && t.isNullOrEmpty()) continue
                    found.getOrPut("${t ?: ""}|${n ?: ""}") { Pair(n, t) }
                }
            }
        } catch (_: Exception) {
        }
        try {
            for (a in am.accounts) {
                if (a.type in contactTypes) found.getOrPut("${a.type}|${a.name}") { Pair(a.name, a.type) }
            }
        } catch (_: Exception) {
        }

        // 기기 고유 로컬 계정(삼성 vnd.sec.contact.phone 등)이 보이면 '계정 없음' 항목은 같은 곳이라 뺀다
        if (found.any { (k, v) -> k != "|" && isDeviceLocal(v.second, v.first) }) found.remove("|")
        val out = ArrayList<Map<String, Any?>>()
        for ((key, v) in found) {
            val (name, type) = v
            val tl: String? = if (type != null) typeLabels[type] else null
            val label = when {
                isDeviceLocal(type, name) -> "휴대폰 (기기에만 저장)"
                tl != null && !name.isNullOrEmpty() -> "$tl · $name"
                tl != null -> tl
                !name.isNullOrEmpty() -> "연락처 계정 · $name"
                else -> "연락처 계정"
            }
            out.add(mapOf("key" to key, "name" to name, "type" to type, "label" to label, "local" to isDeviceLocal(type, name)))
        }
        return out
    }

    private fun strList(card: Map<String, Any?>, k: String): List<String> {
        val v = card[k]
        return if (v is List<*>) v.mapNotNull { (it as? String)?.trim() }.filter { it.isNotEmpty() } else emptyList()
    }

    private fun str(card: Map<String, Any?>, k: String): String = (card[k] as? String)?.trim() ?: ""

    /** 연락처에 넣을 줄들(ContentValues 목록). RawContact 연결 값은 호출하는 쪽이 붙인다. */
    private fun rows(card: Map<String, Any?>): List<ContentValues> {
        val out = ArrayList<ContentValues>()
        fun add(mime: String, fill: ContentValues.() -> Unit) {
            val cv = ContentValues()
            cv.put(ContactsContract.Data.MIMETYPE, mime)
            cv.fill()
            out.add(cv)
        }
        val name = str(card, "name")
        if (name.isNotEmpty()) add(CommonDataKinds.StructuredName.CONTENT_ITEM_TYPE) {
            put(CommonDataKinds.StructuredName.DISPLAY_NAME, name)
        }
        val company = str(card, "company")
        val dept = str(card, "dept")
        val title = str(card, "title")
        if (company.isNotEmpty() || dept.isNotEmpty() || title.isNotEmpty()) add(CommonDataKinds.Organization.CONTENT_ITEM_TYPE) {
            put(CommonDataKinds.Organization.COMPANY, company)
            put(CommonDataKinds.Organization.DEPARTMENT, dept)
            put(CommonDataKinds.Organization.TITLE, title)
            put(CommonDataKinds.Organization.TYPE, CommonDataKinds.Organization.TYPE_WORK)
        }
        fun phones(k: String, type: Int) {
            for (p in strList(card, k)) add(CommonDataKinds.Phone.CONTENT_ITEM_TYPE) {
                put(CommonDataKinds.Phone.NUMBER, p)
                put(CommonDataKinds.Phone.TYPE, type)
            }
        }
        phones("mobiles", CommonDataKinds.Phone.TYPE_MOBILE)
        phones("phones", CommonDataKinds.Phone.TYPE_WORK)
        phones("faxes", CommonDataKinds.Phone.TYPE_FAX_WORK)
        for (e in strList(card, "emails")) add(CommonDataKinds.Email.CONTENT_ITEM_TYPE) {
            put(CommonDataKinds.Email.ADDRESS, e)
            put(CommonDataKinds.Email.TYPE, CommonDataKinds.Email.TYPE_WORK)
        }
        val addr = str(card, "address")
        if (addr.isNotEmpty()) add(CommonDataKinds.StructuredPostal.CONTENT_ITEM_TYPE) {
            put(CommonDataKinds.StructuredPostal.FORMATTED_ADDRESS, addr)
            put(CommonDataKinds.StructuredPostal.TYPE, CommonDataKinds.StructuredPostal.TYPE_WORK)
        }
        for (w in strList(card, "webs")) add(CommonDataKinds.Website.CONTENT_ITEM_TYPE) {
            put(CommonDataKinds.Website.URL, w)
            put(CommonDataKinds.Website.TYPE, CommonDataKinds.Website.TYPE_WORK)
        }
        return out
    }

    /** 명함 사진을 연락처 사진 크기(긴 변 720px, JPEG)로 줄인다. 실패하면 null. */
    private fun shrinkPhoto(src: ByteArray?): ByteArray? {
        if (src == null || src.isEmpty()) return null
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(src, 0, src.size, bounds)
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 720) sample *= 2
            val bmp = BitmapFactory.decodeByteArray(src, 0, src.size, BitmapFactory.Options().apply { inSampleSize = sample })
                ?: return null
            val scale = 720f / maxOf(bmp.width, bmp.height)
            val scaled = if (scale < 1f) Bitmap.createScaledBitmap(bmp, (bmp.width * scale).toInt(), (bmp.height * scale).toInt(), true) else bmp
            val bos = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 85, bos)
            bos.toByteArray()
        } catch (e: Exception) {
            null
        }
    }

    /** 계정 하나에 연락처 1건. 성공하면 새 RawContact id, 실패하면 예외. */
    private fun insertOne(type: String?, name: String?, rows: List<ContentValues>, photo: ByteArray?): Long {
        val ops = ArrayList<ContentProviderOperation>()
        ops.add(
            ContentProviderOperation.newInsert(ContactsContract.RawContacts.CONTENT_URI)
                .withValue(ContactsContract.RawContacts.ACCOUNT_TYPE, type)
                .withValue(ContactsContract.RawContacts.ACCOUNT_NAME, name)
                .build()
        )
        for (cv in rows) {
            val b = ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
            for ((k, v) in cv.valueSet()) b.withValue(k, v)
            ops.add(b.build())
        }
        if (photo != null) {
            ops.add(
                ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                    .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                    .withValue(ContactsContract.Data.MIMETYPE, CommonDataKinds.Photo.CONTENT_ITEM_TYPE)
                    .withValue(CommonDataKinds.Photo.PHOTO, photo)
                    .build()
            )
        }
        val res = activity.contentResolver.applyBatch(ContactsContract.AUTHORITY, ops)
        val uri = res.firstOrNull()?.uri ?: throw IllegalStateException("no uri")
        val id = android.content.ContentUris.parseId(uri)
        if (id <= 0) throw IllegalStateException("bad id")
        return id
    }

    private fun insert(accounts: List<Map<String, Any?>>, card: Map<String, Any?>, photoSrc: ByteArray?): Map<String, Any?> {
        val photo = shrinkPhoto(photoSrc)
        val rows = rows(card)
        val saved = ArrayList<String>()
        val failed = ArrayList<String>()
        val errors = ArrayList<String>()
        var photoDropped = false
        // 계정을 하나도 못 받았으면 기기에만 저장한다 (계정 0개여도 저장은 늘 된다)
        val targets = if (accounts.isEmpty()) listOf(mapOf<String, Any?>("type" to null, "name" to null)) else accounts
        for (acc in targets) {
            val type = acc["type"] as? String
            val name = acc["name"] as? String
            val key = "${type ?: ""}|${name ?: ""}"
            try {
                try {
                    insertOne(type, name, rows, photo)
                } catch (e: Exception) {
                    // 사진 때문에 실패하는 계정(크기 제한 등)은 사진 없이 한 번 더
                    if (photo == null) throw e
                    insertOne(type, name, rows, null)
                    photoDropped = true
                }
                saved.add(key)
            } catch (e: Exception) {
                failed.add(key)
                errors.add("$key: ${e.javaClass.simpleName} ${e.message ?: ""}".take(200))
            }
        }
        val status = when {
            failed.isEmpty() -> "ok"
            saved.isEmpty() -> "error"
            else -> "partial"
        }
        return mapOf("status" to status, "saved" to saved, "failed" to failed, "errors" to errors, "photoDropped" to photoDropped)
    }

    private fun insertIntent(card: Map<String, Any?>): Map<String, Any?> {
        return try {
            val intent = Intent(Intent.ACTION_INSERT, ContactsContract.Contacts.CONTENT_URI)
            val data = ArrayList<ContentValues>(rows(card))
            intent.putExtra(ContactsContract.Intents.Insert.DATA, data)
            activity.startActivity(intent)
            mapOf("status" to "ok")
        } catch (e: Exception) {
            mapOf("status" to "error")
        }
    }

    companion object {
        const val REQ_PERM = 7103
    }
}
