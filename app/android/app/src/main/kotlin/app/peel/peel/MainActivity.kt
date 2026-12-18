package app.peel.peel

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private companion object {
        const val CHANNEL = "peel/whatsapp"
        const val ADD_PACK_REQUEST = 200
        const val ACTION_ENABLE_STICKER_PACK = "com.whatsapp.intent.action.ENABLE_STICKER_PACK"
        const val EXTRA_PACK_ID = "sticker_pack_id"
        const val EXTRA_PACK_AUTHORITY = "sticker_pack_authority"
        const val EXTRA_PACK_NAME = "sticker_pack_name"
        const val EXTRA_VALIDATION_ERROR = "validation_error"
    }

    /** The Dart call waiting for WhatsApp's answer. One at a time. */
    private class PendingAdd(val identifier: String, val result: MethodChannel.Result) {
        val missing = mutableListOf<String>()
    }

    private var pendingAdd: PendingAdd? = null
    private val queries = Executors.newSingleThreadExecutor()

    override fun onDestroy() {
        queries.shutdownNow()
        pendingAdd = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> queryStatus(call.argument<String>("identifier"), result, result::success)
                    "addPack" -> addPack(
                        call.argument<String>("identifier")!!,
                        call.argument<String>("name")!!,
                        result,
                    )
                    "openWhatsApp" -> result.success(openWhatsApp())
                    "openStore" -> result.success(openStore(call.argument<Boolean>("business")))
                    else -> result.notImplemented()
                }
            }
        // System actions. Only HTTPS links or Peel's own settings.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "peel/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> result.success(openUrl(call.argument<String>("url")))
                    "openAppSettings" -> result.success(openAppSettings())
                    else -> result.notImplemented()
                }
            }
    }

    private fun openAppSettings(): Boolean {
        return try {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
            true
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: SecurityException) {
            false
        }
    }

    private fun openUrl(url: String?): Boolean {
        val uri = url?.let(Uri::parse)?.takeIf { it.scheme == "https" } ?: return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    private fun openWhatsApp(): Boolean {
        val pkg = listOf(WhatsAppApps.CONSUMER, WhatsAppApps.BUSINESS)
            .firstOrNull { WhatsAppApps.isInstalled(this, it) } ?: return false
        val launch = packageManager.getLaunchIntentForPackage(pkg) ?: return false
        startActivity(launch)
        return true
    }

    /** WhatsApp's page in the Play Store (or the web), to update it. */
    private fun openStore(business: Boolean?): Boolean {
        val pkg = when (business) {
            true -> WhatsAppApps.BUSINESS
            false -> WhatsAppApps.CONSUMER
            null -> listOf(WhatsAppApps.CONSUMER, WhatsAppApps.BUSINESS)
                .firstOrNull { WhatsAppApps.isInstalled(this, it) } ?: WhatsAppApps.CONSUMER
        }
        for (uri in listOf("market://details?id=$pkg", "https://play.google.com/store/apps/details?id=$pkg")) {
            try {
                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(uri)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (e: ActivityNotFoundException) {
                // Try the next one.
            }
        }
        return false
    }

    /** A tray check calls another app's content provider and may block. */
    private fun queryStatus(
        identifier: String?,
        result: MethodChannel.Result,
        ready: (Map<String, Any?>) -> Unit,
    ) {
        queries.execute {
            val response = runCatching { status(identifier) }
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                response.fold(ready) { failure ->
                    if (pendingAdd?.result === result) pendingAdd = null
                    result.error("status", failure.message, null)
                }
            }
        }
    }

    private fun status(identifier: String?): Map<String, Any?> = mapOf(
        "consumerInstalled" to WhatsAppApps.isInstalled(this, WhatsAppApps.CONSUMER),
        "businessInstalled" to WhatsAppApps.isInstalled(this, WhatsAppApps.BUSINESS),
        "consumerVersion" to WhatsAppApps.versionName(this, WhatsAppApps.CONSUMER),
        "businessVersion" to WhatsAppApps.versionName(this, WhatsAppApps.BUSINESS),
        "consumerHasPack" to identifier?.let {
            WhatsAppApps.hasPack(this, WhatsAppApps.CONSUMER, it)
        },
        "businessHasPack" to identifier?.let {
            WhatsAppApps.hasPack(this, WhatsAppApps.BUSINESS, it)
        },
    )

    /**
     * Sends the ENABLE_STICKER_PACK intent. Same target rules as WhatsApp's
     * sample: if both apps are installed and neither has the pack, let the
     * user choose; otherwise go to the app that is missing it. If every app
     * already has it, we still send to WhatsApp so the pack can refresh
     * (Phase 0 question Q-E5).
     */
    private fun addPack(identifier: String, name: String, result: MethodChannel.Result) {
        if (pendingAdd != null) {
            result.error("busy", "Already waiting for WhatsApp", null)
            return
        }
        val request = PendingAdd(identifier, result)
        pendingAdd = request
        queryStatus(identifier, result) { status ->
            launchAdd(request, name, status)
        }
    }

    private fun launchAdd(request: PendingAdd, name: String, status: Map<String, Any?>) {
        val consumer = status["consumerInstalled"] == true
        val business = status["businessInstalled"] == true
        if (!consumer && !business) {
            pendingAdd = null
            request.result.success(mapOf("outcome" to "notInstalled"))
            return
        }
        val consumerHas = status["consumerHasPack"]
        val businessHas = status["businessHasPack"]
        if (consumerHas == false) request.missing.add(WhatsAppApps.CONSUMER)
        if (businessHas == false) request.missing.add(WhatsAppApps.BUSINESS)

        val intent = Intent(ACTION_ENABLE_STICKER_PACK)
            .putExtra(EXTRA_PACK_ID, request.identifier)
            .putExtra(EXTRA_PACK_AUTHORITY, StickerContentProvider.authorityFor(packageName))
            .putExtra(EXTRA_PACK_NAME, name)

        val launch = when {
            consumer && business && consumerHas != true && businessHas != true ->
                Intent.createChooser(intent, "Add to WhatsApp")
            consumer && consumerHas != true -> intent.setPackage(WhatsAppApps.CONSUMER)
            business && businessHas != true -> intent.setPackage(WhatsAppApps.BUSINESS)
            consumer -> intent.setPackage(WhatsAppApps.CONSUMER)
            else -> intent.setPackage(WhatsAppApps.BUSINESS)
        }

        try {
            @Suppress("DEPRECATION")
            startActivityForResult(launch, ADD_PACK_REQUEST)
        } catch (e: ActivityNotFoundException) {
            pendingAdd = null
            request.result.success(mapOf("outcome" to "notInstalled"))
        } catch (e: SecurityException) {
            pendingAdd = null
            request.result.error("addPack", e.message, null)
        }
    }

    @Deprecated("Activity result API; FlutterActivity still routes results here")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != ADD_PACK_REQUEST) return
        val request = pendingAdd ?: return
        val result = request.result
        pendingAdd = null
        // Without an explicit answer only a confirmed false -> true change
        // proves success. A pack already in WhatsApp says nothing about
        // whether the user cancelled the dialog in WhatsApp Business.
        val error = data?.getStringExtra(EXTRA_VALIDATION_ERROR)
        val added = resultCode == RESULT_OK ||
            data?.getBooleanExtra("add_successful", false) == true ||
            data?.getBooleanExtra("already_added", false) == true
        when {
            added -> result.success(mapOf("outcome" to "added"))
            error != null -> result.success(mapOf("outcome" to "rejected", "message" to error))
            request.missing.isNotEmpty() -> queries.execute {
                val confirmed = request.missing.any {
                    WhatsAppApps.hasPack(this, it, request.identifier) == true
                }
                runOnUiThread {
                    if (!isDestroyed) {
                        result.success(mapOf("outcome" to if (confirmed) "added" else "cancelled"))
                    }
                }
            }
            else -> result.success(mapOf("outcome" to "cancelled"))
        }
    }
}
