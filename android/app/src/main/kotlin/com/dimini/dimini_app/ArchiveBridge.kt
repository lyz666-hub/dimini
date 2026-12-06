package com.dimini.dimini_app

import android.os.Handler
import android.os.Looper
import com.github.junrar.Archive
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.apache.commons.compress.MemoryLimitException
import org.apache.commons.compress.archivers.sevenz.SevenZArchiveEntry
import org.apache.commons.compress.archivers.sevenz.SevenZFile
import org.apache.commons.compress.archivers.sevenz.SevenZFileOptions
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

private const val CHANNEL_NAME = "dimini/archive"

/** 单个文件、单次解压的大小上限：4 GB，防止压缩炸弹。 */
private const val MAX_ENTRY_BYTES = 4L * 1024 * 1024 * 1024
private const val MAX_TOTAL_BYTES = 4L * 1024 * 1024 * 1024

/** 7z 解码头/解码器允许占用的内存上限（256 MB），防止恶意压缩包把手机撑爆。 */
private const val MAX_MEMORY_KB = 256 * 1024

private const val RAR4_MAGIC = "Rar!\u001a\u0007"

private val WINDOWS_DRIVE = Regex("^[A-Za-z]:")

/**
 * 7z / rar 原生解压桥。
 *
 * 通道 dimini/archive：
 * - list       { path }                 -> { entries, count, totalBytes }
 * - extractAll { path, outDir, type }   -> { entries, count, totalBytes }，解压过程中通过
 *                                           通道回发 progress { progress, log } 事件。
 *
 * 解压一律在单线程后台线程排队执行，避免阻塞主线程；进度回调切回主线程。
 */
object ArchiveBridge {
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, CHANNEL_NAME)
        channel.setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
            handle(channel, call, result)
        }
    }

    private fun handle(channel: MethodChannel, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrEmpty()) {
                    result.error("bad_args", "缺少文件路径", null)
                    return
                }
                runAsync(channel, result) { _ -> listEntries(path) }
            }

            "extractAll" -> {
                val path = call.argument<String>("path")
                val outDir = call.argument<String>("outDir")
                if (path.isNullOrEmpty() || outDir.isNullOrEmpty()) {
                    result.error("bad_args", "缺少必要参数", null)
                    return
                }
                val type = call.argument<String>("type") ?: sniffType(path)
                runAsync(channel, result) { reporter ->
                    val dir = File(outDir)
                    if (!dir.exists() && !dir.mkdirs()) {
                        throw ArchiveFailure("创建解压目录失败，请检查手机存储空间")
                    }
                    if (type == "rar") extractRar(path, dir, reporter) else extract7z(path, dir, reporter)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun runAsync(
        channel: MethodChannel,
        result: MethodChannel.Result,
        block: (Reporter) -> Map<String, Any?>,
    ) {
        executor.execute {
            var payload: Map<String, Any?>? = null
            var failure: Throwable? = null
            try {
                payload = block(Reporter(mainHandler, channel))
            } catch (t: Throwable) {
                failure = t
            }
            mainHandler.post {
                val error = failure
                if (error != null) {
                    result.error("archive_failed", friendlyMessage(error), null)
                } else {
                    result.success(payload)
                }
            }
        }
    }

    // ---------------------------------------------------------------------
    // 条目列表
    // ---------------------------------------------------------------------

    private fun listEntries(path: String): Map<String, Any?> {
        val file = File(path)
        if (!file.exists()) {
            throw ArchiveFailure("找不到这个文件，可能已经被移动或者删除了")
        }
        return if (sniffType(path) == "rar") listRar(path) else list7z(path)
    }

    private fun list7z(path: String): Map<String, Any?> {
        val entries = ArrayList<Map<String, Any?>>()
        var total = 0L
        open7z(path) { seven ->
            for (entry in seven.entries) {
                val name = normalizeName(entry.name)
                if (entry.isDirectory) {
                    entries.add(mapOf("name" to name, "size" to 0L, "isDir" to true))
                } else {
                    if (entry.size > MAX_ENTRY_BYTES) {
                        throw ArchiveFailure("压缩包里有超大文件（超过 4 GB），没法解压")
                    }
                    entries.add(mapOf("name" to name, "size" to entry.size, "isDir" to false))
                    total += entry.size
                }
            }
        }
        return mapOf("count" to entries.size, "totalBytes" to total, "entries" to entries)
    }

    private fun listRar(path: String): Map<String, Any?> {
        val entries = ArrayList<Map<String, Any?>>()
        var total = 0L
        Archive(File(path)).use { archive ->
            ensureRarReadable(archive)
            for (header in archive.fileHeaders) {
                val name = normalizeName(header.fileName)
                if (header.isDirectory) {
                    entries.add(mapOf("name" to name, "size" to 0L, "isDir" to true))
                } else {
                    if (header.isEncrypted) {
                        throw ArchiveFailure("这个压缩包有密码，暂时无法解压")
                    }
                    if (header.fullUnpackSize > MAX_ENTRY_BYTES) {
                        throw ArchiveFailure("压缩包里有超大文件（超过 4 GB），没法解压")
                    }
                    entries.add(mapOf("name" to name, "size" to header.fullUnpackSize, "isDir" to false))
                    total += header.fullUnpackSize
                }
            }
        }
        return mapOf("count" to entries.size, "totalBytes" to total, "entries" to entries)
    }

    // ---------------------------------------------------------------------
    // 7z 解压
    // ---------------------------------------------------------------------

    private fun extract7z(path: String, outDir: File, reporter: Reporter): Map<String, Any?> {
        val entries = ArrayList<Map<String, Any?>>()
        open7z(path) { seven ->
            val all = seven.entries.toList()
            var estimate = 0L
            for (entry in all) {
                if (!entry.isDirectory) estimate += entry.size
            }
            if (estimate > MAX_TOTAL_BYTES) {
                throw ArchiveFailure("解压后总大小超过 4 GB，已停止解压")
            }
            val buffer = ByteArray(64 * 1024)
            var done = 0L
            var next: SevenZArchiveEntry? = seven.nextEntry
            while (next != null) {
                val entry = next
                val pretty = normalizeName(entry.name)
                val target = safeTarget(outDir, entry.name)
                if (target != null) {
                    if (entry.isDirectory) {
                        target.mkdirs()
                        entries.add(mapOf("name" to pretty, "size" to 0L, "isDir" to true))
                    } else if (entry.size > MAX_ENTRY_BYTES) {
                        throw ArchiveFailure("压缩包里有超大文件（$pretty），超过 4 GB 限制，已停止解压")
                    } else {
                        val parent = target.parentFile
                        if (parent != null && !parent.exists()) parent.mkdirs()
                        var written = 0L
                        val out = FileOutputStream(target)
                        try {
                            while (true) {
                                val read = seven.read(buffer, 0, buffer.size)
                                if (read < 0) break
                                out.write(buffer, 0, read)
                                written += read
                                if (written > MAX_ENTRY_BYTES) {
                                    throw ArchiveFailure("压缩包里有超大文件（$pretty），超过 4 GB 限制，已停止解压")
                                }
                            }
                        } finally {
                            out.close()
                        }
                        entries.add(mapOf("name" to pretty, "size" to written, "isDir" to false))
                    }
                }
                if (!entry.isDirectory) done += entry.size
                reporter.progress(if (estimate <= 0L) 1.0 else done.toDouble() / estimate.toDouble(), pretty)
                next = seven.nextEntry
            }
        }
        return resultOf(entries)
    }

    private fun open7z(path: String, block: (SevenZFile) -> Unit) {
        val file = File(path)
        // 注意：不能用 SevenZFile(File)，它内部走 java.nio.file，minSdk 24 会崩；
        // 这里用 RandomAccessFile 的 FileChannel（API 1 起就有）。
        RandomAccessFile(file, "r").use { raf ->
            val options = SevenZFileOptions.builder()
                .withMaxMemoryLimitInKb(MAX_MEMORY_KB)
                .build()
            SevenZFile(raf.channel, file.name, options).use { seven ->
                block(seven)
            }
        }
    }

    // ---------------------------------------------------------------------
    // rar 解压
    // ---------------------------------------------------------------------

    private fun extractRar(path: String, outDir: File, reporter: Reporter): Map<String, Any?> {
        val entries = ArrayList<Map<String, Any?>>()
        Archive(File(path)).use { archive ->
            ensureRarReadable(archive)
            val headers = archive.fileHeaders
            var estimate = 0L
            for (header in headers) {
                if (!header.isDirectory) estimate += header.fullUnpackSize
            }
            if (estimate > MAX_TOTAL_BYTES) {
                throw ArchiveFailure("解压后总大小超过 4 GB，已停止解压")
            }
            var done = 0L
            for (header in headers) {
                val pretty = normalizeName(header.fileName)
                val target = safeTarget(outDir, header.fileName)
                if (target != null) {
                    if (header.isDirectory) {
                        target.mkdirs()
                        entries.add(mapOf("name" to pretty, "size" to 0L, "isDir" to true))
                    } else {
                        if (header.isEncrypted) {
                            throw ArchiveFailure("这个压缩包有密码，暂时无法解压")
                        }
                        if (header.fullUnpackSize > MAX_ENTRY_BYTES) {
                            throw ArchiveFailure("压缩包里有超大文件（$pretty），超过 4 GB 限制，已停止解压")
                        }
                        val parent = target.parentFile
                        if (parent != null && !parent.exists()) parent.mkdirs()
                        val out = FileOutputStream(target)
                        try {
                            archive.extractFile(header, out)
                        } finally {
                            out.close()
                        }
                        entries.add(mapOf("name" to pretty, "size" to target.length(), "isDir" to false))
                    }
                }
                if (!header.isDirectory) done += header.fullUnpackSize
                reporter.progress(if (estimate <= 0L) 1.0 else done.toDouble() / estimate.toDouble(), pretty)
            }
        }
        return resultOf(entries)
    }

    private fun ensureRarReadable(archive: Archive) {
        if (archive.isEncrypted || archive.isPasswordProtected) {
            throw ArchiveFailure("这个压缩包有密码，暂时无法解压")
        }
    }

    private fun resultOf(entries: List<Map<String, Any?>>): Map<String, Any?> {
        var total = 0L
        for (entry in entries) {
            if (entry["isDir"] != true) {
                total += (entry["size"] as? Long) ?: 0L
            }
        }
        return mapOf("count" to entries.size, "totalBytes" to total, "entries" to entries)
    }

    // ---------------------------------------------------------------------
    // 工具方法
    // ---------------------------------------------------------------------

    /** 压缩包里的路径统一成 '/' 分隔，去掉开头的 '/'。 */
    private fun normalizeName(raw: String?): String {
        if (raw.isNullOrEmpty()) return "未命名文件"
        return raw.replace('\\', '/').trimStart('/')
    }

    /**
     * 把压缩包里的条目名转成安全的目标文件（zip-slip 防护）：
     * 拒绝绝对路径、盘符路径、含 '..' 的路径，不安全返回 null（跳过该条目）。
     */
    private fun safeTarget(outDir: File, rawName: String?): File? {
        if (rawName.isNullOrEmpty()) return null
        val normalized = rawName.replace('\\', '/').trim()
        if (normalized.isEmpty()) return null
        val clean = normalized.trimStart('/')
        if (clean.isEmpty()) return null
        if (WINDOWS_DRIVE.containsMatchIn(clean)) return null
        val parts = ArrayList<String>()
        for (segment in clean.split('/')) {
            val part = segment.trim()
            if (part.isEmpty() || part == ".") continue
            if (part == "..") return null
            if (part.indexOf('\u0000') >= 0) return null
            parts.add(part)
        }
        if (parts.isEmpty()) return null
        var file = outDir
        for (part in parts) {
            file = File(file, part)
        }
        return file
    }

    /** 根据扩展名/文件头判断是 7z 还是 rar。 */
    private fun sniffType(path: String): String {
        val name = File(path).name.lowercase()
        if (name.endsWith(".rar")) return "rar"
        if (name.endsWith(".7z")) return "7z"
        return try {
            RandomAccessFile(File(path), "r").use { raf ->
                val head = ByteArray(7)
                val read = raf.read(head)
                val ascii = if (read > 0) String(head, 0, read, Charsets.US_ASCII) else ""
                if (read >= 6 && ascii.startsWith(RAR4_MAGIC)) "rar" else "7z"
            }
        } catch (_: Throwable) {
            "7z"
        }
    }

    /** 把原生异常翻译成中文提示，绝不把英文堆栈丢给用户。 */
    private fun friendlyMessage(error: Throwable): String {
        if (error is ArchiveFailure) return error.message ?: "解压失败，请稍后重试"
        if (error is OutOfMemoryError) return "压缩包太大，手机内存不够，解压失败了"
        if (error is MemoryLimitException) return "压缩包太大，手机内存不够，解压失败了"
        if (error is SecurityException) return "没有权限读取这个文件"
        val raw = error.message ?: ""
        val lower = raw.lowercase()
        return when {
            lower.contains("password") || lower.contains("encrypted") -> "这个压缩包有密码，暂时无法解压"
            lower.contains("rar") && (lower.contains("version") || lower.contains("unsupported")) ->
                "这个 rar 压缩包的格式比较新，暂时无法解压，可以先用压缩软件转成 zip"
            lower.contains("bad 7z signature") || lower.contains("signature") ->
                "这个文件不是有效的 7z 压缩包，可能已经损坏了"
            lower.contains("unsupported") -> "暂不支持这个压缩包使用的压缩算法，可以先用压缩软件转成 zip"
            lower.contains("checksum") || lower.contains("crc") -> "压缩包数据校验没通过，文件可能已经损坏了"
            lower.contains("memory") -> "压缩包太大，手机内存不够，解压失败了"
            error is com.github.junrar.exception.RarException -> "解压 rar 失败，文件可能已经损坏了"
            error is java.io.IOException -> "读取压缩包失败，文件可能已经损坏了"
            else -> "解压失败，请稍后重试；如果一直失败，可以先用压缩软件把文件转成 zip 再试"
        }
    }
}

/** 带中文提示的异常，message 会原样展示给用户。 */
private class ArchiveFailure(message: String) : Exception(message)

/** 把原生解压进度回传给 Flutter（切到主线程调用）。 */
private class Reporter(
    private val handler: Handler,
    private val channel: MethodChannel,
) {
    private var lastFraction = -1.0
    private var lastTime = 0L

    fun progress(fraction: Double, name: String?) {
        val value = when {
            fraction.isNaN() -> 0.0
            fraction < 0.0 -> 0.0
            fraction > 1.0 -> 1.0
            else -> fraction
        }
        val now = System.currentTimeMillis()
        // 进度变化不足 1% 且距离上次上报不足 250ms 时先攒着，避免频繁跨线程调用。
        if (value < 1.0 && value - lastFraction < 0.01 && now - lastTime < 250L) return
        lastFraction = value
        lastTime = now
        val log = if (name.isNullOrEmpty()) null else "正在解压 $name"
        handler.post {
            try {
                channel.invokeMethod("progress", mapOf("progress" to value, "log" to log))
            } catch (_: Throwable) {
                // 页面已经关闭时忽略即可。
            }
        }
    }
}
