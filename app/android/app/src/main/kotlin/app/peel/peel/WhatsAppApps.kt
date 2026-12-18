package app.peel.peel

import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.util.Log

/** Which WhatsApp apps are installed, and whether they already have a pack. */
object WhatsAppApps {
    const val CONSUMER = "com.whatsapp"
    const val BUSINESS = "com.whatsapp.w4b"

    fun isInstalled(context: Context, packageName: String): Boolean = try {
        val info = if (Build.VERSION.SDK_INT >= 33) {
            context.packageManager.getApplicationInfo(
                packageName,
                PackageManager.ApplicationInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getApplicationInfo(packageName, 0)
        }
        info.enabled
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    /** The installed app's version, e.g. "2.26.48.10"; null if missing. */
    fun versionName(context: Context, packageName: String): String? = try {
        if (Build.VERSION.SDK_INT >= 33) {
            context.packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(0),
            ).versionName
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(packageName, 0).versionName
        }
    } catch (e: PackageManager.NameNotFoundException) {
        null
    }

    /**
     * Asks WhatsApp's own provider whether our pack is in its tray.
     * Only an explicit 0 means absent. A missing app/provider, an empty
     * response or a failed query tells us nothing about a previous send.
     */
    fun hasPack(context: Context, packageName: String, identifier: String): Boolean? {
        return try {
            if (!isInstalled(context, packageName)) return null
            val authority = "$packageName.provider.sticker_whitelist_check"
            if (context.packageManager.resolveContentProvider(authority, 0) == null) return null
            val uri = Uri.Builder()
                .scheme("content")
                .authority(authority)
                .appendPath("is_whitelisted")
                .appendQueryParameter(
                    "authority",
                    StickerContentProvider.authorityFor(context.packageName),
                )
                .appendQueryParameter("identifier", identifier)
                .build()
            context.contentResolver.query(uri, null, null, null, null)?.use { c ->
                if (!c.moveToFirst()) return null
                when (c.getString(c.getColumnIndexOrThrow("result"))) {
                    "1" -> true
                    "0" -> false
                    else -> null
                }
            }
        } catch (e: Exception) {
            Log.w("PeelStickers", "Whitelist check failed for $packageName", e)
            null
        }
    }
}
