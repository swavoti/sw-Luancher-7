package co.za.launcher3.swavoti

import android.app.WallpaperManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import java.io.File
import java.io.FileOutputStream

object SystemWallpaperHelper {
    private val imageExtensions = setOf("jpg", "jpeg", "png", "webp")

    private val systemWallpaperDirs = listOf(
        "/system/wallpaper",
        "/system/media/wallpaper",
        "/system/media/wallpapers",
        "/system/etc/wallpaper",
        "/system/etc/wallpapers",
        "/vendor/wallpaper",
        "/vendor/etc/wallpaper",
        "/product/wallpaper",
        "/product/media/wallpaper",
        "/product/etc/wallpaper",
        "/oem/wallpaper",
        "/odm/wallpaper",
        "/system_ext/wallpaper"
    )

    fun collectSystemWallpapers(context: Context): List<String> {
        val results = LinkedHashSet<String>()

        // 1. Scan readable wallpaper directories across system/vendor/product/oem partitions
        for (dirPath in systemWallpaperDirs) {
            try {
                val dir = File(dirPath)
                if (dir.exists() && dir.isDirectory && dir.canRead()) {
                    collectImagesRecursively(dir, results, maxDepth = 3)
                }
            } catch (_: Throwable) {}
        }

        // 2. Cache built-in device default wallpaper drawable into app cache if available
        val cacheDir = File(context.cacheDir, "system_wallpapers").apply { mkdirs() }
        val builtInFile = File(cacheDir, "device_builtin_wallpaper.jpg")
        if (builtInFile.exists() && builtInFile.length() > 0L) {
            results.add(builtInFile.absolutePath)
        } else {
            try {
                val wm = WallpaperManager.getInstance(context)
                val builtIn = wm.getBuiltInDrawable(1080, 1920, false, 0.5f, 0.5f)
                if (builtIn != null && saveDrawableAsJpg(builtIn, builtInFile)) {
                    results.add(builtInFile.absolutePath)
                }
            } catch (_: Throwable) {}
        }

        // 3. Scan installed system wallpaper packages (e.g. OEM wallpaper / dressroom packs)
        try {
            val pm = context.packageManager
            val packages = pm.getInstalledApplications(0)
            for (appInfo in packages) {
                val pkg = appInfo.packageName ?: continue
                val isSystemApp = (appInfo.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0
                if (!isSystemApp) continue
                val lower = pkg.lowercase()
                if (!lower.contains("wallpaper") && !lower.contains("dressroom")) continue

                try {
                    val res = pm.getResourcesForApplication(appInfo)
                    // Probe common wallpaper resource names used by AOSP & OEMs
                    for (prefix in listOf("wallpaper_", "default_wallpaper", "keyguard_wallpaper_", "home_wallpaper_")) {
                        if (prefix == "default_wallpaper") {
                            val id = res.getIdentifier(prefix, "drawable", pkg)
                            if (id != 0) {
                                extractDrawableToCache(res, id, pkg, prefix, cacheDir, results)
                            }
                            continue
                        }
                        for (i in 1..12) {
                            val name = "$prefix${i.toString().padStart(2, '0')}"
                            val nameNoPad = "$prefix$i"
                            for (candidate in listOf(name, nameNoPad)) {
                                val id = res.getIdentifier(candidate, "drawable", pkg)
                                if (id != 0) {
                                    extractDrawableToCache(res, id, pkg, candidate, cacheDir, results)
                                }
                            }
                        }
                    }
                } catch (_: Throwable) {}
                if (results.size >= 36) break
            }
        } catch (_: Throwable) {}

        return results.toList()
    }

    private fun collectImagesRecursively(
        dir: File,
        results: MutableSet<String>,
        maxDepth: Int,
        depth: Int = 0
    ) {
        if (depth > maxDepth || results.size >= 36) return
        val children = dir.listFiles() ?: return
        for (file in children) {
            if (results.size >= 36) break
            if (file.isDirectory && file.canRead()) {
                collectImagesRecursively(file, results, maxDepth, depth + 1)
            } else if (file.isFile && file.canRead() && file.length() > 1024L) {
                val ext = file.extension.lowercase()
                if (ext in imageExtensions && !file.name.lowercase().contains("thumb")) {
                    results.add(file.absolutePath)
                }
            }
        }
    }

    private fun extractDrawableToCache(
        res: android.content.res.Resources,
        resId: Int,
        pkg: String,
        name: String,
        cacheDir: File,
        results: MutableSet<String>
    ) {
        val outFile = File(cacheDir, "${pkg}_$name.jpg")
        if (outFile.exists() && outFile.length() > 0L) {
            results.add(outFile.absolutePath)
            return
        }
        try {
            val drawable = res.getDrawable(resId, null) ?: return
            if (saveDrawableAsJpg(drawable, outFile)) {
                results.add(outFile.absolutePath)
            }
        } catch (_: Throwable) {}
    }

    private fun saveDrawableAsJpg(drawable: Drawable, outFile: File): Boolean {
        val bitmap: Bitmap
        var created = false
        if (drawable is BitmapDrawable && drawable.bitmap != null) {
            bitmap = drawable.bitmap
        } else {
            val w = drawable.intrinsicWidth.coerceIn(256, 1440)
            val h = drawable.intrinsicHeight.coerceIn(256, 2560)
            bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            created = true
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, w, h)
            drawable.draw(canvas)
        }
        return try {
            FileOutputStream(outFile).use { fos ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 90, fos)
            }
            true
        } catch (_: Throwable) {
            false
        } finally {
            if (created) bitmap.recycle()
        }
    }
}
