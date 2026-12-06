package com.dimini.dimini_app

import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 除了启动 Flutter，还提供一个 "dimini/pdfpos" 通道：
 * 用 PDFBox 把 PDF 里的文字块连同坐标取出来，交给 Dart 侧做表格重建。
 *
 * 引擎自带的文本抽取只给纯文本/Markdown，没有坐标，所以"只有一条横线"的
 * 表格永远识别不出来；有坐标之后就能按行列聚类还原成真正的表格。
 */
class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // PDFBox 要读自带的字形/资源表，必须在任何解析之前初始化。
        com.tom_roush.pdfbox.android.PDFBoxResourceLoader.init(applicationContext)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 7z / rar 的解码在 Java 侧做（纯 Dart 没有可靠实现），挂在 "dimini/archive" 通道上。
        ArchiveBridge.register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dimini/pdfpos")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "positions" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("bad_args", "path is null", null)
                            return@setMethodCallHandler
                        }
                        runCatching { PosStripper().collect(File(path)) }
                            .onSuccess { result.success(it) }
                            .onFailure { result.error("extract_failed", it.message, null) }
                    }
                    // 每页的尺寸（单位 pt），预览页要按真实比例占位，
                    // 否则占位高度和图片高度不一致，滚动会跳。
                    "sizes" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("bad_args", "path is null", null)
                            return@setMethodCallHandler
                        }
                        runCatching { pageSizes(File(path)) }
                            .onSuccess { result.success(it) }
                            .onFailure { result.error("sizes_failed", it.message, null) }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** 返回每页的宽高（pt，已按 cropBox 校正），Dart 侧用来给图片占位。 */
    private fun pageSizes(file: File): Map<String, Any> {
        PDDocument.load(file).use { doc ->
            val sizes = mutableListOf<Map<String, Double>>()
            for (page in doc.pages) {
                val box = page.cropBox
                sizes.add(
                    mapOf(
                        "w" to (box.width.toDouble() / page.userUnit),
                        "h" to (box.height.toDouble() / page.userUnit),
                    )
                )
            }
            return mapOf("pages" to doc.numberOfPages, "sizes" to sizes)
        }
    }
}

/** 每个 writeString 回调对应一段连续字符，记下它的外接框与字号。 */
private class PosStripper : PDFTextStripper() {
    private val items = mutableListOf<Map<String, Any>>()
    private var page = 0

    fun collect(file: File): Map<String, Any> {
        PDDocument.load(file).use { doc ->
            sortByPosition = true
            lineSeparator = "\n"
            getText(doc)
            return mapOf("pages" to doc.numberOfPages, "items" to items)
        }
    }

    override fun startPage(page: com.tom_roush.pdfbox.pdmodel.PDPage?) {
        super.startPage(page)
        this.page += 1
    }

    override fun writeString(text: String, textPositions: MutableList<TextPosition>) {
        if (textPositions.isEmpty()) return
        // PDFBox 默认一次给一整行；表格需要"单元格"级的坐标，
        // 所以这里按字符间的空隙把一行再切成若干词块。
        var i = 0
        while (i < textPositions.size) {
            val cur = textPositions[i]
            if (cur.unicode.isBlank()) {
                i++
                continue
            }
            var end = i
            var prevEnd = cur.xDirAdj + cur.widthDirAdj
            var j = i + 1
            while (j < textPositions.size) {
                val tp = textPositions[j]
                if (tp.unicode.isBlank()) break
                val gap = tp.xDirAdj - prevEnd
                val tol = maxOf(2.0f, tp.widthOfSpace * 0.6f)
                if (gap > tol) break
                prevEnd = tp.xDirAdj + tp.widthDirAdj
                end = j
                j++
            }
            val word = (i..end).joinToString("") { textPositions[it].unicode }.trim()
            if (word.isNotEmpty()) {
                val first = textPositions[i]
                val last = textPositions[end]
                items.add(
                    mapOf(
                        "t" to word,
                        "x" to first.xDirAdj.toDouble(),
                        "y" to first.yDirAdj.toDouble(),
                        "w" to (last.xDirAdj + last.widthDirAdj - first.xDirAdj).toDouble(),
                        "h" to first.fontSizeInPt.toDouble(),
                        "p" to page,
                    )
                )
            }
            i = end + 1
        }
    }
}
