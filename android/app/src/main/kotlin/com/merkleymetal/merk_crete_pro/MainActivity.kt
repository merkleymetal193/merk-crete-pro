package com.merkleymetal.merk_crete_pro

import android.content.ClipData
import android.content.ClipDescription
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.ParcelFileDescriptor
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "merk.field/pdf")
            .setMethodCallHandler { call, result ->
                if (call.method != "raster") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.argument<ByteArray>("bytes")
                val maxPages = call.argument<Int>("maxPages") ?: 3
                if (bytes == null) {
                    result.error("bad_args", "missing bytes", null)
                    return@setMethodCallHandler
                }
                try {
                    result.success(raster(bytes, maxPages))
                } catch (e: Exception) {
                    result.error("bad_pdf", e.message, null)
                }
            }
        // Pickup Email on Android: same mail-app compose as flutter_email_sender,
        // with the dispatch address also in the mailto: link. Some mail apps read
        // the To line only from that link and leave it blank with EXTRA_EMAIL alone.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "merk.field/pickup_email")
            .setMethodCallHandler { call, result ->
                if (call.method != "compose") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    composePickupEmail(call, result)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
    }

    /// Answered when the mail form closes (like flutter_email_sender), so the
    /// Email button's in-flight guard covers the whole time the form is open.
    private var pickupEmailResult: MethodChannel.Result? = null
    private val pickupEmailRequestCode = 4110

    private fun composePickupEmail(call: MethodCall, callback: MethodChannel.Result) {
        val recipient = call.argument<String>("recipient") ?: ""
        val subject = call.argument<String>("subject")
        val body = call.argument<String>("body")
        val attachments = call.argument<List<Map<String, Any?>>>("attachments") ?: emptyList()

        val emailApps = packageManager.queryIntentActivities(Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:")), 0)
        if (emailApps.isEmpty()) {
            callback.success(false)
            return
        }

        val uris = ArrayList<Uri>()
        if (attachments.isNotEmpty()) {
            val sendDir = File(File(filesDir, "flutter_email_sender"), UUID.randomUUID().toString())
            attachments.forEachIndexed { index, attachment ->
                val fileName = File(attachment["file_name"] as String).name
                    .takeUnless { it.isEmpty() || it == "." || it == ".." } ?: "attachment"
                val file = File(sendDir, "$index/$fileName").apply {
                    parentFile!!.mkdirs()
                    writeBytes(attachment["data"] as ByteArray)
                }
                uris.add(FileProvider.getUriForFile(this, "$packageName.file_provider", file))
            }
        }

        val intent: Intent
        if (uris.isEmpty()) {
            intent = Intent(Intent.ACTION_SENDTO, mailtoUri(recipient))
        } else {
            intent = Intent(if (uris.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE)
            intent.setDataAndType(mailtoUri(recipient), "*/*")
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (uris.size == 1) {
                intent.putExtra(Intent.EXTRA_STREAM, uris.first())
            } else {
                intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
            }
            val clipDescription = ClipDescription("", arrayOf("application/octet-stream"))
            val clipData = ClipData(clipDescription, ClipData.Item(uris.first()))
            for (uri in uris.drop(1)) {
                clipData.addItem(ClipData.Item(uri))
            }
            intent.clipData = clipData
        }
        if (recipient.isNotEmpty()) {
            intent.putExtra(Intent.EXTRA_EMAIL, arrayOf(recipient))
        }
        if (subject != null) intent.putExtra(Intent.EXTRA_SUBJECT, subject)
        if (body != null) intent.putExtra(Intent.EXTRA_TEXT, body)

        val launchIntent: Intent
        if (uris.isEmpty()) {
            launchIntent = intent
        } else {
            val composers = emailApps.mapNotNull { emailApp ->
                val handlers = packageManager.queryIntentActivities(
                    Intent(intent.action).setType("*/*").setPackage(emailApp.activityInfo.packageName),
                    0,
                )
                val handler = handlers.firstOrNull { it.activityInfo.name == emailApp.activityInfo.name } ?: handlers.firstOrNull()
                handler?.let { ComponentName(it.activityInfo.packageName, it.activityInfo.name) }
            }.distinct()
            if (composers.isEmpty()) {
                callback.success(false)
                return
            }
            // Give each mail app read access to the pictures.
            for (composer in composers) {
                for (uri in uris) {
                    grantUriPermission(composer.packageName, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
            // One explicit copy per mail app. With an explicit component the
            // mailto: address in the data is passed on as it is, and Android
            // doesn't match it against intent filters.
            val targets = composers.map { Intent(intent).setComponent(it) }
            launchIntent = if (targets.size == 1) {
                targets.first()
            } else {
                Intent.createChooser(targets.first(), null)
                    .putExtra(Intent.EXTRA_INITIAL_INTENTS, targets.drop(1).toTypedArray())
            }
        }
        // A form still open from before (shouldn't happen): answer it.
        pickupEmailResult?.success(true)
        pickupEmailResult = callback
        try {
            startActivityForResult(launchIntent, pickupEmailRequestCode)
        } catch (e: Exception) {
            pickupEmailResult = null
            callback.success(false)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == pickupEmailRequestCode) {
            pickupEmailResult?.success(true)
            pickupEmailResult = null
        }
    }

    private fun mailtoUri(recipient: String): Uri =
        if (recipient.isEmpty()) Uri.parse("mailto:") else Uri.fromParts("mailto", recipient, null)

    private fun raster(bytes: ByteArray, maxPages: Int): List<ByteArray> {
        val file = File.createTempFile("merk-pdf", ".pdf", cacheDir)
        file.writeBytes(bytes)
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        val renderer = PdfRenderer(pfd)
        val out = ArrayList<ByteArray>()
        try {
            val n = minOf(renderer.pageCount, maxPages)
            for (i in 0 until n) {
                val page = renderer.openPage(i)
                val width = (page.width * 2).coerceAtLeast(1)
                val height = (page.height * 2).coerceAtLeast(1)
                val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                bmp.eraseColor(Color.WHITE)
                page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                page.close()
                val stream = ByteArrayOutputStream()
                bmp.compress(Bitmap.CompressFormat.JPEG, 75, stream)
                bmp.recycle()
                out.add(stream.toByteArray())
            }
        } finally {
            renderer.close()
            pfd.close()
            file.delete()
        }
        return out
    }
}
