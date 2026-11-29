package com.merkleymetal.merk_crete_pro

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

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
    }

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
