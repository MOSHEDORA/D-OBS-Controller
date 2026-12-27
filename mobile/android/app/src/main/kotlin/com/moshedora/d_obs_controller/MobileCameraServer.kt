package com.moshedora.d_obs_controller

import android.content.Context
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.camera2.*
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Size
import java.io.ByteArrayOutputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import kotlin.math.abs

/**
 * Zero-dependency native Android Camera2 -> MJPEG HTTP Server over local Wi-Fi.
 * Streams directly to OBS Studio (Media Source / Browser Source) with zero internet,
 * zero extra plugins, and ultra-low LAN latency.
 */
class MobileCameraServer(private val context: Context) {
    private val running = AtomicBoolean(false)
    private var serverSocket: ServerSocket? = null
    private var acceptThread: Thread? = null
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null

    private val clients = CopyOnWriteArrayList<ClientSession>()
    private val latestFrame = AtomicReference<ByteArray?>(null)
    private val frameSeq = AtomicLong(0)
    private val fpsCounter = AtomicInteger(0)
    @Volatile private var measuredFps = 0
    @Volatile private var lastFpsReset = System.currentTimeMillis()
    @Volatile private var lastFrameEmit = 0L

    @Volatile var port: Int = 0
        private set
    @Volatile var facingFront: Boolean = false
        private set
    @Volatile var torchEnabled: Boolean = false
        private set
    @Volatile var targetWidth: Int = 1280
        private set
    @Volatile var targetHeight: Int = 720
        private set
    @Volatile var targetFps: Int = 24
        private set
    @Volatile var jpegQuality: Int = 68
        private set
    @Volatile var rotateDegrees: Int = 0
        private set

    private data class ClientSession(val socket: Socket, val out: OutputStream)

    fun start(
        front: Boolean = false,
        width: Int = 1280,
        height: Int = 720,
        fps: Int = 24,
        quality: Int = 68,
        rotation: Int = 0,
        onResult: (Boolean, String?) -> Unit
    ) {
        stop()
        facingFront = front
        targetWidth = width.coerceIn(320, 1920)
        targetHeight = height.coerceIn(240, 1080)
        targetFps = fps.coerceIn(5, 30)
        jpegQuality = quality.coerceIn(35, 90)
        rotateDegrees = rotation
        torchEnabled = false

        try {
            val ss = ServerSocket(0, 16, InetAddress.getByName("0.0.0.0"))
            serverSocket = ss
            port = ss.localPort
            running.set(true)

            acceptThread = thread(start = true, name = "DObsCamAccept") {
                acceptLoop(ss)
            }

            cameraThread = HandlerThread("DObsCamThread").apply { start() }
            cameraHandler = Handler(cameraThread!!.looper)
            openCamera(onResult)
        } catch (e: Throwable) {
            stop()
            onResult(false, e.message ?: "Failed to start mobile camera server")
        }
    }

    fun switchCamera(front: Boolean, onResult: (Boolean, String?) -> Unit) {
        if (!running.get()) {
            onResult(false, "Camera server is not running")
            return
        }
        facingFront = front
        torchEnabled = false
        closeCameraOnly()
        openCamera(onResult)
    }

    fun setTorch(enabled: Boolean) {
        torchEnabled = enabled && !facingFront
        val session = captureSession ?: return
        val dev = cameraDevice ?: return
        val reader = imageReader ?: return
        try {
            val req = dev.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(reader.surface)
                set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
                set(CaptureRequest.FLASH_MODE, if (torchEnabled) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF)
            }
            session.setRepeatingRequest(req.build(), null, cameraHandler)
        } catch (_: Throwable) {}
    }

    fun setRotation(degrees: Int) {
        rotateDegrees = degrees
    }

    fun setConfig(fps: Int?, quality: Int?) {
        if (fps != null) targetFps = fps.coerceIn(5, 30)
        if (quality != null) jpegQuality = quality.coerceIn(35, 90)
    }

    fun statusMap(wifiIp: String?): Map<String, Any?> {
        val ip = wifiIp ?: "127.0.0.1"
        val active = running.get()
        return mapOf(
            "running" to active,
            "port" to port,
            "streamUrl" to if (active) "http://$ip:$port/camera.mjpg" else "",
            "snapshotUrl" to if (active) "http://$ip:$port/snapshot.jpg" else "",
            "facingFront" to facingFront,
            "torch" to torchEnabled,
            "width" to targetWidth,
            "height" to targetHeight,
            "targetFps" to targetFps,
            "fps" to measuredFps,
            "quality" to jpegQuality,
            "rotation" to rotateDegrees,
            "clients" to clients.size,
        )
    }

    fun getLatestSnapshot(): ByteArray? = latestFrame.get()

    fun stop() {
        running.set(false)
        closeCameraOnly()
        try { cameraThread?.quitSafely() } catch (_: Throwable) {}
        cameraThread = null
        cameraHandler = null

        for (c in clients) {
            try { c.socket.close() } catch (_: Throwable) {}
        }
        clients.clear()
        try { serverSocket?.close() } catch (_: Throwable) {}
        serverSocket = null
        port = 0
        measuredFps = 0
        latestFrame.set(null)
    }

    private fun closeCameraOnly() {
        try { captureSession?.close() } catch (_: Throwable) {}
        captureSession = null
        try { cameraDevice?.close() } catch (_: Throwable) {}
        cameraDevice = null
        try { imageReader?.close() } catch (_: Throwable) {}
        imageReader = null
    }

    @android.annotation.SuppressLint("MissingPermission")
    private fun openCamera(onResult: (Boolean, String?) -> Unit) {
        val handler = cameraHandler ?: return onResult(false, "Camera handler unavailable")
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val desiredFacing = if (facingFront) {
            CameraCharacteristics.LENS_FACING_FRONT
        } else {
            CameraCharacteristics.LENS_FACING_BACK
        }

        val cameraId = manager.cameraIdList.firstOrNull { id ->
            manager.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING) == desiredFacing
        } ?: manager.cameraIdList.firstOrNull()

        if (cameraId == null) {
            onResult(false, "No camera found on this device")
            return
        }

        val chars = manager.getCameraCharacteristics(cameraId)
        val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val sizes = map?.getOutputSizes(ImageFormat.YUV_420_888) ?: emptyArray()
        val chosen = chooseBestSize(sizes, targetWidth, targetHeight)
        targetWidth = chosen.width
        targetHeight = chosen.height

        val reader = ImageReader.newInstance(chosen.width, chosen.height, ImageFormat.YUV_420_888, 2)
        imageReader = reader
        reader.setOnImageAvailableListener({ r ->
            val img = try { r.acquireLatestImage() } catch (_: Throwable) { null } ?: return@setOnImageAvailableListener
            try {
                processFrame(img)
            } catch (_: Throwable) {
            } finally {
                img.close()
            }
        }, handler)

        var reported = false
        manager.openCamera(cameraId, object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                if (!running.get()) {
                    camera.close()
                    return
                }
                cameraDevice = camera
                try {
                    @Suppress("DEPRECATION")
                    camera.createCaptureSession(
                        listOf(reader.surface),
                        object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(session: CameraCaptureSession) {
                                if (!running.get()) return
                                captureSession = session
                                try {
                                    val req = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                                        addTarget(reader.surface)
                                        set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
                                        set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                                    }
                                    session.setRepeatingRequest(req.build(), null, handler)
                                    if (!reported) {
                                        reported = true
                                        onResult(true, null)
                                    }
                                } catch (e: Throwable) {
                                    if (!reported) {
                                        reported = true
                                        onResult(false, e.message)
                                    }
                                }
                            }

                            override fun onConfigureFailed(session: CameraCaptureSession) {
                                if (!reported) {
                                    reported = true
                                    onResult(false, "Camera capture configuration failed")
                                }
                            }
                        },
                        handler
                    )
                } catch (e: Throwable) {
                    if (!reported) {
                        reported = true
                        onResult(false, e.message)
                    }
                }
            }

            override fun onDisconnected(camera: CameraDevice) {
                camera.close()
                if (!reported) {
                    reported = true
                    onResult(false, "Camera disconnected")
                }
            }

            override fun onError(camera: CameraDevice, error: Int) {
                camera.close()
                if (!reported) {
                    reported = true
                    onResult(false, "Camera error ($error)")
                }
            }
        }, handler)
    }

    private fun chooseBestSize(sizes: Array<Size>, wantW: Int, wantH: Int): Size {
        if (sizes.isEmpty()) return Size(640, 480)
        return sizes.minByOrNull { abs(it.width - wantW) + abs(it.height - wantH) } ?: Size(640, 480)
    }

    private fun processFrame(image: Image) {
        val now = System.currentTimeMillis()
        val minInterval = 1000L / targetFps.coerceAtLeast(5)
        if (now - lastFrameEmit < minInterval) return
        lastFrameEmit = now

        val nv21 = yuv420ToNv21(image)
        val baos = ByteArrayOutputStream(64 * 1024)
        val yuvImage = YuvImage(nv21, ImageFormat.NV21, image.width, image.height, null)
        yuvImage.compressToJpeg(Rect(0, 0, image.width, image.height), jpegQuality, baos)
        var jpeg = baos.toByteArray()

        val rot = rotateDegrees % 360
        if (rot != 0) {
            val bmp = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
            if (bmp != null) {
                val matrix = Matrix().apply { postRotate(rot.toFloat()) }
                val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, false)
                val rOut = ByteArrayOutputStream(jpeg.size)
                rotated.compress(Bitmap.CompressFormat.JPEG, jpegQuality, rOut)
                jpeg = rOut.toByteArray()
                rotated.recycle()
                bmp.recycle()
            }
        }

        latestFrame.set(jpeg)
        frameSeq.incrementAndGet()

        val count = fpsCounter.incrementAndGet()
        if (now - lastFpsReset >= 1000L) {
            measuredFps = count
            fpsCounter.set(0)
            lastFpsReset = now
        }

        if (clients.isNotEmpty()) {
            val header = "--dobsframe\r\nContent-Type: image/jpeg\r\nContent-Length: ${jpeg.size}\r\n\r\n".toByteArray()
            val tail = "\r\n".toByteArray()
            for (c in clients) {
                try {
                    c.out.write(header)
                    c.out.write(jpeg)
                    c.out.write(tail)
                    c.out.flush()
                } catch (_: Throwable) {
                    clients.remove(c)
                    try { c.socket.close() } catch (_: Throwable) {}
                }
            }
        }
    }

    private fun yuv420ToNv21(image: Image): ByteArray {
        val width = image.width
        val height = image.height
        val ySize = width * height
        val nv21 = ByteArray(ySize + ySize / 2)

        val yPlane = image.planes[0]
        val uPlane = image.planes[1]
        val vPlane = image.planes[2]

        val yBuf = yPlane.buffer
        val yRowStride = yPlane.rowStride
        val yPixelStride = yPlane.pixelStride

        var pos = 0
        if (yPixelStride == 1 && yRowStride == width) {
            yBuf.position(0)
            yBuf.get(nv21, 0, ySize)
            pos = ySize
        } else {
            for (row in 0 until height) {
                val rowStart = row * yRowStride
                for (col in 0 until width) {
                    nv21[pos++] = yBuf.get(rowStart + col * yPixelStride)
                }
            }
        }

        val chromaH = height / 2
        val chromaW = width / 2
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer
        val uRowStride = uPlane.rowStride
        val vRowStride = vPlane.rowStride
        val uPixStride = uPlane.pixelStride
        val vPixStride = vPlane.pixelStride

        for (row in 0 until chromaH) {
            for (col in 0 until chromaW) {
                nv21[pos++] = vBuf.get(row * vRowStride + col * vPixStride)
                nv21[pos++] = uBuf.get(row * uRowStride + col * uPixStride)
            }
        }
        return nv21
    }

    private fun acceptLoop(ss: ServerSocket) {
        while (running.get()) {
            val socket = try { ss.accept() } catch (_: Throwable) { break }
            thread(start = true, name = "DObsCamClient") {
                handleClient(socket)
            }
        }
    }

    private fun handleClient(socket: Socket) {
        try {
            socket.tcpNoDelay = true
            socket.soTimeout = 4000
            val input = socket.getInputStream().bufferedReader()
            val reqLine = input.readLine() ?: return
            while (true) {
                val line = input.readLine() ?: break
                if (line.isEmpty()) break
            }

            val path = reqLine.split(" ").getOrNull(1) ?: "/"
            val out = socket.getOutputStream()

            if (path.startsWith("/snapshot.jpg")) {
                val snap = latestFrame.get()
                if (snap == null) {
                    out.write("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n".toByteArray())
                } else {
                    out.write(
                        ("HTTP/1.1 200 OK\r\n" +
                                "Content-Type: image/jpeg\r\n" +
                                "Cache-Control: no-store\r\n" +
                                "Access-Control-Allow-Origin: *\r\n" +
                                "Content-Length: ${snap.size}\r\n\r\n").toByteArray()
                    )
                    out.write(snap)
                }
                out.flush()
                socket.close()
                return
            }

            if (path.startsWith("/camera.mjpg")) {
                out.write(
                    ("HTTP/1.1 200 OK\r\n" +
                            "Content-Type: multipart/x-mixed-replace; boundary=dobsframe\r\n" +
                            "Cache-Control: no-store, no-cache, must-revalidate\r\n" +
                            "Pragma: no-cache\r\n" +
                            "Connection: keep-alive\r\n" +
                            "Access-Control-Allow-Origin: *\r\n\r\n").toByteArray()
                )
                out.flush()
                socket.soTimeout = 0
                val session = ClientSession(socket, out)
                clients.add(session)
                // Send first frame immediately if ready
                latestFrame.get()?.let { first ->
                    try {
                        val header = "--dobsframe\r\nContent-Type: image/jpeg\r\nContent-Length: ${first.size}\r\n\r\n".toByteArray()
                        out.write(header)
                        out.write(first)
                        out.write("\r\n".toByteArray())
                        out.flush()
                    } catch (_: Throwable) {
                        clients.remove(session)
                        socket.close()
                    }
                }
                return
            }

            // Simple browser preview page
            val html = """
                <!DOCTYPE html><html><body style="margin:0;background:#000;display:flex;align-items:center;justify-content:center;height:100vh;overflow:hidden">
                <img src="/camera.mjpg" style="width:100%;height:100%;object-fit:contain"/>
                </body></html>
            """.trimIndent().toByteArray()
            out.write(
                ("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ${html.size}\r\n\r\n").toByteArray()
            )
            out.write(html)
            out.flush()
            socket.close()
        } catch (_: Throwable) {
            try { socket.close() } catch (_: Throwable) {}
        }
    }
}
