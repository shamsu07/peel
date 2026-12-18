package app.peel.peel

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
    private var pendingAdd: MethodChannel.Result? = null
    private var pendingIdentifier: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(status(call.argument<String>("identifier")))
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
        val consumer = WhatsAppApps.isInstalled(this, WhatsAppApps.CONSUMER)
        val business = WhatsAppApps.isInstalled(this, WhatsAppApps.BUSINESS)
        if (!consumer && !business) {
            result.success(mapOf("outcome" to "notInstalled"))
            return
        }
        val consumerHas = consumer && WhatsAppApps.hasPack(this, WhatsAppApps.CONSUMER, identifier) == true
        val businessHas = business && WhatsAppApps.hasPack(this, WhatsAppApps.BUSINESS, identifier) == true

        val intent = Intent(ACTION_ENABLE_STICKER_PACK)
            .putExtra(EXTRA_PACK_ID, identifier)
            .putExtra(EXTRA_PACK_AUTHORITY, StickerContentProvider.authorityFor(packageName))
            .putExtra(EXTRA_PACK_NAME, name)

        val launch = when {
            consumer && business && !consumerHas && !businessHas ->
                Intent.createChooser(intent, "Add to WhatsApp")
            consumer && !consumerHas -> intent.setPackage(WhatsAppApps.CONSUMER)
            business && !businessHas -> intent.setPackage(WhatsAppApps.BUSINESS)
            consumer -> intent.setPackage(WhatsAppApps.CONSUMER)
            else -> intent.setPackage(WhatsAppApps.BUSINESS)
        }

        try {
            pendingAdd = result
            pendingIdentifier = identifier
            @Suppress("DEPRECATION")
            startActivityForResult(launch, ADD_PACK_REQUEST)
        } catch (e: ActivityNotFoundException) {
            pendingAdd = null
            result.success(mapOf("outcome" to "notInstalled"))
        }
    }

    @Deprecated("Activity result API; FlutterActivity still routes results here")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != ADD_PACK_REQUEST) return
        val result = pendingAdd ?: return
        val identifier = pendingIdentifier
        pendingAdd = null
        pendingIdentifier = null
        // WhatsApp doesn't always answer RESULT_OK after adding a pack, so
        // also read its own flags and, last, ask it whether the pack is there.
        val error = data?.getStringExtra(EXTRA_VALIDATION_ERROR)
        val added = resultCode == RESULT_OK ||
            data?.getBooleanExtra("add_successful", false) == true ||
            data?.getBooleanExtra("already_added", false) == true ||
            (error == null && identifier != null && listOf(WhatsAppApps.CONSUMER, WhatsAppApps.BUSINESS)
                .any { WhatsAppApps.hasPack(this, it, identifier) == true })
        when {
            added -> result.success(mapOf("outcome" to "added"))
            error != null -> result.success(mapOf("outcome" to "rejected", "message" to error))
            else -> result.success(mapOf("outcome" to "cancelled"))
        }
    }
}
