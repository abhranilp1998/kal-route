package com.abhranil.commute_planner

import android.content.ActivityNotFoundException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var passengerApps: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        passengerApps = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.abhranil.commute_planner/passenger_apps"
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "openNtes" -> result.success(openPassengerApp("cris.icms.ntes"))
                    "openYatriSathi" -> result.success(openPassengerApp("in.juspay.jatrisaathi"))
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        passengerApps?.setMethodCallHandler(null)
        passengerApps = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    // Only use the app's public launcher, with no route, station or rider data.
    private fun openPassengerApp(id: String): Boolean {
        return try {
            val launch = packageManager.getLaunchIntentForPackage(id) ?: return false
            startActivity(launch)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}
