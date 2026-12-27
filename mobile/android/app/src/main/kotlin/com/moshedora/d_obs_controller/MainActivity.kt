package com.moshedora.d_obs_controller

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

class MainActivity : FlutterActivity() {
    private val networkChannel = "d_obs_controller/network"
    private val cameraChannel = "d_obs_controller/camera"
    private val cameraPermReqCode = 4455

    private var connectivityManager: ConnectivityManager? = null
    private var wifiCallback: ConnectivityManager.NetworkCallback? = null
    private var cameraServer: MobileCameraServer? = null
    private var pendingCamResult: MethodChannel.Result? = null
    private var pendingCamArgs: Map<String, Any?>? = null

    @Volatile private var boundWifiNetwork: Network? = null
    @Volatile private var wifiBound: Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        cameraServer = MobileCameraServer(this)
        registerWifiBinding()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, networkChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "bindToWifi" -> result.success(bindCurrentWifi())
                    "unbind" -> {
                        connectivityManager?.bindProcessToNetwork(null)
                        wifiBound = false
                        result.success(true)
                    }
                    "getWifiStatus" -> result.success(readWifiStatus())
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, cameraChannel)
            .setMethodCallHandler { call, result ->
                val srv = cameraServer ?: return@setMethodCallHandler result.error("UNAVAILABLE", "Camera server missing", null)
                when (call.method) {
                    "start" -> {
                        val args = mapOf(
                            "front" to (call.argument<Boolean>("front") ?: false),
                            "width" to (call.argument<Int>("width") ?: 1280),
                            "height" to (call.argument<Int>("height") ?: 720),
                            "fps" to (call.argument<Int>("fps") ?: 24),
                            "quality" to (call.argument<Int>("quality") ?: 68),
                            "rotation" to (call.argument<Int>("rotation") ?: 0),
                        )
                        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
                            != PackageManager.PERMISSION_GRANTED
                        ) {
                            pendingCamResult = result
                            pendingCamArgs = args
                            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), cameraPermReqCode)
                            return@setMethodCallHandler
                        }
                        launchCameraServer(args, result)
                    }
                    "stop" -> {
                        srv.stop()
                        result.success(true)
                    }
                    "switchCamera" -> {
                        val front = call.argument<Boolean>("front") ?: !srv.facingFront
                        srv.switchCamera(front) { ok, err ->
                            runOnUiThread {
                                if (ok) result.success(srv.statusMap(readWifiStatus()["ip"] as? String))
                                else result.error("SWITCH_FAILED", err ?: "Failed to switch camera", null)
                            }
                        }
                    }
                    "setTorch" -> {
                        srv.setTorch(call.argument<Boolean>("enabled") ?: false)
                        result.success(srv.statusMap(readWifiStatus()["ip"] as? String))
                    }
                    "setRotation" -> {
                        srv.setRotation(call.argument<Int>("degrees") ?: 0)
                        result.success(srv.statusMap(readWifiStatus()["ip"] as? String))
                    }
                    "setConfig" -> {
                        srv.setConfig(call.argument<Int>("fps"), call.argument<Int>("quality"))
                        result.success(srv.statusMap(readWifiStatus()["ip"] as? String))
                    }
                    "getStatus" -> result.success(srv.statusMap(readWifiStatus()["ip"] as? String))
                    "getSnapshot" -> result.success(srv.getLatestSnapshot())
                    else -> result.notImplemented()
                }
            }
    }

    private fun launchCameraServer(args: Map<String, Any?>, result: MethodChannel.Result) {
        val srv = cameraServer ?: return result.error("UNAVAILABLE", "Camera server missing", null)
        bindCurrentWifi()
        srv.start(
            front = args["front"] as? Boolean ?: false,
            width = args["width"] as? Int ?: 1280,
            height = args["height"] as? Int ?: 720,
            fps = args["fps"] as? Int ?: 24,
            quality = args["quality"] as? Int ?: 68,
            rotation = args["rotation"] as? Int ?: 0,
        ) { ok, err ->
            runOnUiThread {
                if (ok) result.success(srv.statusMap(readWifiStatus()["ip"] as? String))
                else result.error("CAMERA_ERROR", err ?: "Failed to open camera", null)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == cameraPermReqCode) {
            val res = pendingCamResult
            val args = pendingCamArgs
            pendingCamResult = null
            pendingCamArgs = null
            if (res != null && args != null) {
                if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                    launchCameraServer(args, res)
                } else {
                    res.error("PERMISSION_DENIED", "Camera permission is required to stream Mobile Camera to OBS.", null)
                }
            }
        }
    }

    private fun registerWifiBinding() {
        val cm = connectivityManager ?: return
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                boundWifiNetwork = network
                try {
                    wifiBound = cm.bindProcessToNetwork(network)
                } catch (_: Throwable) {
                    wifiBound = false
                }
            }

            override fun onLost(network: Network) {
                if (boundWifiNetwork == network) {
                    boundWifiNetwork = null
                    wifiBound = false
                    try {
                        cm.bindProcessToNetwork(null)
                    } catch (_: Throwable) {}
                }
            }
        }
        wifiCallback = callback
        try {
            cm.requestNetwork(request, callback)
        } catch (_: Throwable) {}
        bindCurrentWifi()
    }

    private fun bindCurrentWifi(): Boolean {
        val cm = connectivityManager ?: return false
        val target = boundWifiNetwork ?: findWifiNetwork(cm) ?: return false
        boundWifiNetwork = target
        return try {
            wifiBound = cm.bindProcessToNetwork(target)
            wifiBound
        } catch (_: Throwable) {
            false
        }
    }

    private fun findWifiNetwork(cm: ConnectivityManager): Network? {
        @Suppress("DEPRECATION")
        val networks = cm.allNetworks
        for (net in networks) {
            val caps = cm.getNetworkCapabilities(net) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return net
        }
        return null
    }

    private fun readWifiStatus(): Map<String, Any?> {
        val cm = connectivityManager
        val net = boundWifiNetwork ?: cm?.let { findWifiNetwork(it) }
        if (cm == null || net == null) {
            return mapOf(
                "connected" to false,
                "boundToWifi" to false,
                "ip" to null,
                "signalDbm" to null,
                "hasInternet" to false,
            )
        }

        val caps = cm.getNetworkCapabilities(net)
        val linkProps = cm.getLinkProperties(net)
        val ipv4 = linkProps?.linkAddresses
            ?.mapNotNull { it.address as? Inet4Address }
            ?.firstOrNull { !it.isLoopbackAddress }
            ?.hostAddress

        val signalDbm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            caps?.signalStrength?.takeIf { it != Int.MIN_VALUE && it < 0 }
        } else {
            null
        }

        val hasInternet = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
        return mapOf(
            "connected" to true,
            "boundToWifi" to wifiBound,
            "ip" to ipv4,
            "signalDbm" to signalDbm,
            "hasInternet" to hasInternet,
        )
    }

    override fun onDestroy() {
        cameraServer?.stop()
        cameraServer = null
        val cm = connectivityManager
        wifiCallback?.let {
            try { cm?.unregisterNetworkCallback(it) } catch (_: Throwable) {}
        }
        wifiCallback = null
        try { cm?.bindProcessToNetwork(null) } catch (_: Throwable) {}
        super.onDestroy()
    }
}
