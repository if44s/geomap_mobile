package com.example.geomap_mobile

import android.content.Context
import android.location.GnssStatus
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "geomap_mobile/gps"
    private var gnssStatusCallback: GnssStatus.Callback? = null
    private var satelliteCount: Int? = null
    private var callbackHandlerThread: HandlerThread? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "satelliteCount" -> result.success(satelliteCount)
                "startGnssStatus" -> {
                    startGnssStatus()
                    result.success(true)
                }
                "stopGnssStatus" -> {
                    stopGnssStatus()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startGnssStatus() {
        if (gnssStatusCallback != null) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            satelliteCount = null
            return
        }

        val locationManager =
            getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                ?: return
        callbackHandlerThread = HandlerThread("GeoMapGnssStatus").apply { start() }
        val callback = object : GnssStatus.Callback() {
            override fun onSatelliteStatusChanged(status: GnssStatus) {
                var used = 0
                for (i in 0 until status.satelliteCount) {
                    if (status.usedInFix(i)) used++
                }
                satelliteCount = used
            }
        }
        gnssStatusCallback = callback
        try {
            locationManager.registerGnssStatusCallback(
                callback,
                Handler(callbackHandlerThread!!.looper)
            )
        } catch (_: SecurityException) {
            stopGnssStatus()
        }
    }

    private fun stopGnssStatus() {
        val callback = gnssStatusCallback
        if (callback != null) {
            val locationManager =
                getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            locationManager?.unregisterGnssStatusCallback(callback)
        }
        gnssStatusCallback = null
        satelliteCount = null
        callbackHandlerThread?.quitSafely()
        callbackHandlerThread = null
    }

    override fun onDestroy() {
        stopGnssStatus()
        super.onDestroy()
    }
}
