package com.personal.my_tv

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.net.ConnectException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URI
import java.net.URL
import java.net.UnknownHostException
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLException

class TvPlayerPlatformViewFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context?, viewId: Int, args: Any?): PlatformView =
        TvPlayerPlatformView(requireNotNull(context), messenger, viewId)
}

class TvPlayerPlatformView(
    private val context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
) : PlatformView {
    companion object {
        const val VIEW_TYPE = "my_tv/player"
        private const val DEFAULT_USER_AGENT = "okhttp/4.12.0"
    }

    private val channel = MethodChannel(messenger, "${VIEW_TYPE}_$viewId")
    private val mainHandler = Handler(Looper.getMainLooper())
    private val resolveExecutor = Executors.newCachedThreadPool()
    private val generation = AtomicInteger(0)

    @Volatile private var disposed = false
    @Volatile private var inFlightConnection: HttpURLConnection? = null

    private val trackSelector = DefaultTrackSelector(context)
    private val player: ExoPlayer
    private val playerView: PlayerView

    private var quality = "auto"
    private var fill = false
    private var captionsEnabled = false
    private var desiredAudioIndex: Int? = null
    private var pendingAudioSelection = false
    private var bufferingRequested = false
    private var errorMessage: String? = null
    private var behindLiveAttempts = 0
    private var lastSentState: Map<String, Any?>? = null

    /** Opens the current channel again from its original address. */
    private var reopen: (() -> Unit)? = null

    private data class AudioRef(val group: Tracks.Group, val trackIndex: Int)

    private class AudioEntry(
        val label: String,
        val ref: AudioRef,
        var selected: Boolean,
    )

    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (!disposed && player.playWhenReady) {
                player.pause()
                sendState()
            }
        }
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            if (state == Player.STATE_READY) {
                errorMessage = null
                bufferingRequested = false
                behindLiveAttempts = 0
            }
            sendState()
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            sendState()
        }

        override fun onPlayerError(error: PlaybackException) {
            if (isBehindLiveWindow(error)) {
                behindLiveAttempts++
                errorMessage = null
                bufferingRequested = true
                try {
                    player.seekToDefaultPosition()
                    player.prepare()
                } catch (_: Exception) {
                    // A later state event reports the real outcome.
                }
                sendState()
                return
            }
            bufferingRequested = false
            errorMessage = readableError(error)
            sendState()
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            sendState()
        }

        override fun onTracksChanged(tracks: Tracks) {
            if (pendingAudioSelection) {
                applyAudioSelection()
            }
            sendState()
        }
    }

    init {
        val bandwidthMeter = DefaultBandwidthMeter.Builder(context)
            .setInitialBitrateEstimate(10_000_000L)
            .build()
        player = ExoPlayer.Builder(context, DefaultRenderersFactory(context))
            .setTrackSelector(trackSelector)
            .setBandwidthMeter(bandwidthMeter)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(),
                true,
            )
            .build()
        applyQuality()
        applyCaptions()
        player.addListener(playerListener)

        // PlayerView defaults to a SurfaceView (required for Widevine L1).
        playerView = PlayerView(context).apply {
            player = this@TvPlayerPlatformView.player
            useController = false
            setShutterBackgroundColor(Color.BLACK)
            setBackgroundColor(Color.BLACK)
            keepScreenOn = true
            isFocusable = false
            isFocusableInTouchMode = false
            descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        }

        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(
                    noisyReceiver,
                    filter,
                    Context.RECEIVER_EXPORTED,
                )
            } else {
                @Suppress("DEPRECATION")
                context.registerReceiver(noisyReceiver, filter)
            }
        } catch (_: Exception) {
            // Becoming-noisy handling is best-effort.
        }

        channel.setMethodCallHandler { call, result ->
            if (disposed && call.method != "dispose") {
                result.success(null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "open" -> {
                    open(
                        id = call.argument<String>("id") ?: "",
                        url = call.argument<String>("url") ?: "",
                        headers = parseHeaders(call.argument<Any>("headers")),
                        licenseUrl = call.argument<String>("licenseUrl"),
                        isSamsung = call.argument<Boolean>("isSamsung") == true ||
                            call.argument<String>("source") == "samsung",
                        qualityArg = call.argument<String>("quality"),
                    )
                    result.success(null)
                }
                "play" -> {
                    player.play()
                    sendState()
                    result.success(null)
                }
                "pause" -> {
                    player.pause()
                    sendState()
                    result.success(null)
                }
                "stop" -> {
                    generation.incrementAndGet()
                    reopen = null
                    errorMessage = null
                    player.stop()
                    player.clearMediaItems()
                    result.success(null)
                }
                "retry" -> {
                    retryAtLiveEdge()
                    result.success(null)
                }
                "setQuality" -> {
                    quality = call.argument<String>("quality") ?: quality
                    applyQuality()
                    result.success(null)
                }
                "setFill" -> {
                    fill = call.argument<Boolean>("fill") == true
                    applyFill()
                    result.success(null)
                }
                "selectAudio" -> {
                    desiredAudioIndex = call.argument<Int>("index")
                    pendingAudioSelection = desiredAudioIndex != null
                    applyAudioSelection()
                    sendState()
                    result.success(null)
                }
                "setCaptions" -> {
                    captionsEnabled = call.argument<Boolean>("on") == true
                    applyCaptions()
                    sendState()
                    result.success(null)
                }
                "dispose" -> {
                    disposeInternal()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        sendState()
    }

    override fun getView(): View = playerView

    override fun dispose() {
        disposeInternal()
    }

    private fun disposeInternal() {
        if (disposed) return
        disposed = true
        generation.incrementAndGet()
        try {
            inFlightConnection?.disconnect()
        } catch (_: Exception) {
            // Best-effort cancellation of a redirect lookup.
        }
        inFlightConnection = null
        resolveExecutor.shutdownNow()
        try {
            player.removeListener(playerListener)
        } catch (_: Exception) {
            // Released below regardless.
        }
        try {
            context.unregisterReceiver(noisyReceiver)
        } catch (_: Exception) {
            // May never have registered.
        }
        channel.setMethodCallHandler(null)
        try {
            playerView.player = null
        } catch (_: Exception) {
            // Released below regardless.
        }
        player.release()
    }

    private fun parseHeaders(raw: Any?): Map<String, String> {
        if (raw !is Map<*, *>) return emptyMap()
        val result = LinkedHashMap<String, String>()
        for ((key, value) in raw) {
            if (key != null && value != null) {
                result[key.toString()] = value.toString()
            }
        }
        return result
    }

    private fun open(
        id: String,
        url: String,
        headers: Map<String, String>,
        licenseUrl: String?,
        isSamsung: Boolean,
        qualityArg: String?,
    ) {
        if (qualityArg != null) quality = qualityArg
        reopen = { open(id, url, headers, licenseUrl, isSamsung, null) }
        val token = generation.incrementAndGet()
        try {
            inFlightConnection?.disconnect()
        } catch (_: Exception) {
            // Best-effort cancellation of the previous lookup.
        }
        inFlightConnection = null

        errorMessage = null
        behindLiveAttempts = 0
        desiredAudioIndex = null
        pendingAudioSelection = false
        bufferingRequested = true
        try {
            player.stop()
            player.clearMediaItems()
            // Set now, not after redirect resolution, so a pause requested
            // while resolving is not overridden when prepare() happens.
            player.playWhenReady = true
        } catch (_: Exception) {
            // The new media source below still replaces the old one.
        }
        clearAudioOverrides()
        applyQuality()
        applyCaptions()
        sendState()

        if (url.isBlank()) {
            bufferingRequested = false
            errorMessage = "This channel could not be played. Please try again."
            sendState()
            return
        }

        val samsung = isSamsung || id.startsWith("sam:")
        val userAgent = headers.entries
            .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }
            ?.value
            ?.takeIf { it.isNotBlank() }
            ?: DEFAULT_USER_AGENT
        val headersWithUserAgent = LinkedHashMap<String, String>()
        headersWithUserAgent["User-Agent"] = userAgent
        for ((key, value) in headers) {
            if (!key.equals("User-Agent", ignoreCase = true)) {
                headersWithUserAgent[key] = value
            }
        }
        val otherHeaders = headers.filterKeys {
            !it.equals("User-Agent", ignoreCase = true)
        }

        try {
            resolveExecutor.execute {
                val resolvedUrl = resolveFinalUrl(url, headersWithUserAgent)
                mainHandler.post {
                    if (disposed || token != generation.get()) return@post
                    try {
                        val mimeType = mimeTypeFor(resolvedUrl, url, samsung)
                        val mediaItem = buildMediaItem(
                            resolvedUrl,
                            mimeType,
                            licenseUrl,
                            headersWithUserAgent,
                        )
                        val dataSourceFactory = DefaultHttpDataSource.Factory()
                            .setAllowCrossProtocolRedirects(true)
                            .setUserAgent(userAgent)
                            .setDefaultRequestProperties(otherHeaders)
                        val source: MediaSource = when (mimeType) {
                            MimeTypes.APPLICATION_MPD ->
                                DashMediaSource.Factory(dataSourceFactory)
                                    .createMediaSource(mediaItem)
                            MimeTypes.APPLICATION_M3U8 ->
                                HlsMediaSource.Factory(dataSourceFactory)
                                    .createMediaSource(mediaItem)
                            else ->
                                DefaultMediaSourceFactory(dataSourceFactory)
                                    .createMediaSource(mediaItem)
                        }
                        applyQuality()
                        applyCaptions()
                        player.setMediaSource(source)
                        player.prepare()
                    } catch (error: Exception) {
                        bufferingRequested = false
                        errorMessage = "This stream appears to be malformed and could not be played."
                    }
                    sendState()
                }
            }
        } catch (_: Exception) {
            // Executor shut down during teardown; nothing left to prepare.
        }
    }

    private fun buildMediaItem(
        url: String,
        mimeType: String?,
        licenseUrl: String?,
        headers: Map<String, String>,
    ): MediaItem {
        val builder = MediaItem.Builder().setUri(url)
        if (mimeType != null) builder.setMimeType(mimeType)
        if (!licenseUrl.isNullOrBlank()) {
            builder.setDrmConfiguration(
                MediaItem.DrmConfiguration.Builder(C.WIDEVINE_UUID)
                    .setLicenseUri(licenseUrl)
                    .setLicenseRequestHeaders(headers)
                    .build(),
            )
        }
        return builder.build()
    }

    private fun mimeTypeFor(resolvedUrl: String, originalUrl: String, isSamsung: Boolean): String? {
        val effective = resolvedUrl.ifBlank { originalUrl }
        val path = try {
            URI(effective).path ?: ""
        } catch (_: Exception) {
            effective.substringBefore('?').substringBefore('#')
        }.lowercase(Locale.ROOT)
        val lastSegment = path.substringAfterLast('/')
        return when {
            path.endsWith(".mpd") -> MimeTypes.APPLICATION_MPD
            isSamsung -> MimeTypes.APPLICATION_M3U8
            path.endsWith(".m3u8") || path.endsWith(".m3u") || path.endsWith(".php") ->
                MimeTypes.APPLICATION_M3U8
            !lastSegment.contains('.') -> MimeTypes.APPLICATION_M3U8
            else -> null
        }
    }

    private fun resolveFinalUrl(originalUrl: String, headers: Map<String, String>): String {
        var current = originalUrl
        try {
            for (@Suppress("UNUSED_VARIABLE") step in 0 until 10) {
                if (disposed) return originalUrl
                val url = URL(current)
                if (url.protocol != "http" && url.protocol != "https") return current
                val connection = (url.openConnection() as HttpURLConnection).apply {
                    instanceFollowRedirects = false
                    connectTimeout = 3000
                    readTimeout = 3000
                    requestMethod = "GET"
                    for ((key, value) in headers) {
                        setRequestProperty(key, value)
                    }
                }
                inFlightConnection = connection
                try {
                    val code = connection.responseCode
                    if (code == HttpURLConnection.HTTP_MOVED_PERM ||
                        code == HttpURLConnection.HTTP_MOVED_TEMP ||
                        code == HttpURLConnection.HTTP_SEE_OTHER ||
                        code == 307 ||
                        code == 308
                    ) {
                        val location = connection.getHeaderField("Location")
                        if (location.isNullOrBlank()) break
                        current = URL(url, location).toString()
                        continue
                    }
                    break
                } finally {
                    try {
                        connection.disconnect()
                    } catch (_: Exception) {
                        // Nothing to clean up beyond the disconnect attempt.
                    }
                    if (inFlightConnection === connection) inFlightConnection = null
                }
            }
            return current
        } catch (_: Exception) {
            return originalUrl
        }
    }

    private fun retryAtLiveEdge() {
        if (disposed) return
        // After an error the resolved address may have expired, so start over from the original.
        if (errorMessage != null || player.currentMediaItem == null) {
            reopen?.invoke()
            return
        }
        bufferingRequested = true
        try {
            player.seekToDefaultPosition()
            player.prepare()
            player.playWhenReady = true
        } catch (_: Exception) {
            // The next player event reports the outcome.
        }
        sendState()
    }

    private fun applyFill() {
        playerView.setResizeMode(
            if (fill) AspectRatioFrameLayout.RESIZE_MODE_ZOOM
            else AspectRatioFrameLayout.RESIZE_MODE_FIT,
        )
    }

    private fun applyQuality() {
        if (disposed) return
        try {
            val builder = trackSelector.buildUponParameters()
            when (quality) {
                "high" -> builder
                    .setForceHighestSupportedBitrate(true)
                    .setForceLowestBitrate(false)
                    .clearVideoSizeConstraints()
                    .setMaxVideoBitrate(Int.MAX_VALUE)
                    .setViewportSize(Int.MAX_VALUE, Int.MAX_VALUE, true)
                "medium" -> builder
                    .setForceHighestSupportedBitrate(false)
                    .setForceLowestBitrate(false)
                    .setMaxVideoSize(1280, 720)
                    .setMaxVideoBitrate(Int.MAX_VALUE)
                    .setViewportSize(1280, 720, false)
                "low" -> builder
                    .setForceHighestSupportedBitrate(false)
                    .setForceLowestBitrate(true)
                    .clearVideoSizeConstraints()
                    .setMaxVideoBitrate(Int.MAX_VALUE)
                    .clearViewportSizeConstraints()
                else -> builder
                    .setForceHighestSupportedBitrate(false)
                    .setForceLowestBitrate(false)
                    .clearVideoSizeConstraints()
                    .setMaxVideoBitrate(Int.MAX_VALUE)
                    .setViewportSize(Int.MAX_VALUE, Int.MAX_VALUE, true)
            }
            trackSelector.setParameters(builder.build())
        } catch (_: Exception) {
            // Quality is a preference; playback continues with prior settings.
        }
    }

    private fun applyCaptions() {
        if (disposed) return
        try {
            val builder = trackSelector.buildUponParameters()
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, !captionsEnabled)
            trackSelector.setParameters(builder.build())
        } catch (_: Exception) {
            // Captions are optional; playback continues without the change.
        }
    }

    private fun clearAudioOverrides() {
        try {
            val builder = trackSelector.buildUponParameters()
            builder.clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            trackSelector.setParameters(builder.build())
        } catch (_: Exception) {
            // A stale override for an old media item is ignored by Media3.
        }
    }

    private fun applyAudioSelection() {
        val index = desiredAudioIndex ?: return
        val entries = computeAudioEntries()
        if (index !in entries.indices) return
        val ref = entries[index].ref
        try {
            val builder = trackSelector.buildUponParameters()
            builder.clearOverridesOfType(C.TRACK_TYPE_AUDIO)
            builder.addOverride(
                TrackSelectionOverride(
                    ref.group.mediaTrackGroup,
                    listOf(ref.trackIndex),
                ),
            )
            trackSelector.setParameters(builder.build())
            pendingAudioSelection = false
        } catch (_: Exception) {
            // Keep the desired index so a later tracks change can retry it.
        }
    }

    private fun computeAudioEntries(): List<AudioEntry> {
        val byKey = LinkedHashMap<String, AudioEntry>()
        val groups = try {
            player.currentTracks.groups
        } catch (_: Exception) {
            emptyList()
        }
        for (group in groups) {
            if (group.type != C.TRACK_TYPE_AUDIO) continue
            for (trackIndex in 0 until group.mediaTrackGroup.length) {
                if (!group.isTrackSupported(trackIndex)) continue
                val format = group.getTrackFormat(trackIndex)
                val key = distinctAudioKey(format)
                val selected = try {
                    group.isTrackSelected(trackIndex)
                } catch (_: Exception) {
                    false
                }
                val existing = byKey[key]
                if (existing == null) {
                    byKey[key] = AudioEntry(
                        label = readableAudioLabel(format, byKey.size),
                        ref = AudioRef(group, trackIndex),
                        selected = selected,
                    )
                } else if (selected) {
                    existing.selected = true
                }
            }
        }
        return byKey.values.toList()
    }

    private fun distinctAudioKey(format: Format): String =
        listOf(
            format.language.orEmpty().lowercase(Locale.ROOT),
            format.label.orEmpty().lowercase(Locale.ROOT),
            format.sampleMimeType.orEmpty().lowercase(Locale.ROOT),
            format.codecs.orEmpty().lowercase(Locale.ROOT),
        ).joinToString("|")

    private fun readableAudioLabel(format: Format, position: Int): String {
        val languageCode = format.language?.trim()
        val languageName = languageCode?.let { code ->
            try {
                Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH)
                    .takeIf { it.isNotBlank() && !it.equals(code, ignoreCase = true) }
            } catch (_: Exception) {
                null
            }
        }?.replaceFirstChar { it.titlecase(Locale.ENGLISH) }
        val rawLabel = format.label?.trim()
        val base = when {
            !rawLabel.isNullOrBlank() &&
                !rawLabel.equals(languageName, ignoreCase = true) &&
                (languageCode.isNullOrBlank() || !rawLabel.equals(languageCode, ignoreCase = true)) ->
                rawLabel
            languageName != null -> languageName
            !rawLabel.isNullOrBlank() -> rawLabel
            else -> "Audio ${position + 1}"
        }
        val codec = audioCodecDescription(format)
        return if (codec != null && !base.contains(codec, ignoreCase = true)) {
            "$base · $codec"
        } else {
            base
        }
    }

    private fun audioCodecDescription(format: Format): String? {
        val mime = format.sampleMimeType?.lowercase(Locale.ROOT).orEmpty()
        val codecs = format.codecs?.lowercase(Locale.ROOT).orEmpty()
        return when {
            mime.contains("eac3") || mime.contains("ec-3") || codecs.contains("ec-3") -> "EAC3"
            mime.contains("ac-3") || codecs.contains("ac-3") -> "AC3"
            mime.contains("mp4a") || codecs.contains("mp4a") ||
                mime.contains("aac") || codecs.contains("aac") -> "AAC"
            mime.contains("opus") || codecs.contains("opus") -> "Opus"
            mime.contains("vorbis") || codecs.contains("vorbis") -> "Vorbis"
            mime.contains("mp3") || codecs.contains("mp3") -> "MP3"
            else -> null
        }
    }

    private fun hasCaptions(): Boolean {
        return try {
            player.currentTracks.groups.any { group ->
                group.type == C.TRACK_TYPE_TEXT && group.isSupported()
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun sendState() {
        if (disposed) return
        val entries = computeAudioEntries()
        val status = when {
            errorMessage != null -> "error"
            player.playbackState == Player.STATE_READY ->
                if (player.playWhenReady) "playing" else "paused"
            player.playbackState == Player.STATE_BUFFERING || bufferingRequested ||
                (player.playbackState == Player.STATE_IDLE &&
                    player.currentMediaItem != null) -> "buffering"
            player.playbackState == Player.STATE_ENDED -> "paused"
            else -> "idle"
        }
        val captionsAvailable = hasCaptions()
        val state = linkedMapOf<String, Any?>(
            "status" to status,
            "error" to if (status == "error") errorMessage else null,
            "videoHeight" to try {
                player.videoSize.height
            } catch (_: Exception) {
                0
            },
            "audioTracks" to entries.mapIndexed { index, entry ->
                linkedMapOf<String, Any?>(
                    "index" to index,
                    "label" to entry.label,
                    "selected" to entry.selected,
                )
            },
            "hasCaptions" to captionsAvailable,
            "captionsOn" to (captionsEnabled && captionsAvailable),
        )
        if (state == lastSentState) return
        lastSentState = state
        try {
            channel.invokeMethod("state", state)
        } catch (_: Exception) {
            // Engine may already be detached during teardown.
        }
    }

    private fun isBehindLiveWindow(error: PlaybackException): Boolean {
        if (error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) return true
        var cause: Throwable? = error.cause
        var depth = 0
        while (cause != null && depth < 10) {
            if (cause is PlaybackException &&
                cause.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW
            ) {
                return true
            }
            cause = cause.cause
            depth++
        }
        return false
    }

    private fun readableError(error: PlaybackException): String {
        var cause: Throwable? = error
        var depth = 0
        var chainText = StringBuilder()
        while (cause != null && depth < 12) {
            if (cause is HttpDataSource.InvalidResponseCodeException) {
                return when (cause.responseCode) {
                    404, 410 -> "This channel could not be found. The stream address may have changed."
                    401, 403 -> "The server refused access to this channel. " +
                        "It may need a different subscription or region."
                    else -> "The server returned an error and this channel could not be loaded."
                }
            }
            if (cause is UnknownHostException || cause is SocketTimeoutException ||
                cause is ConnectException || cause is SSLException
            ) {
                return "There was no network connection, or the channel took too long to respond. " +
                    "Check your connection and try again."
            }
            chainText.append(' ')
                .append(cause.javaClass.name)
                .append(':')
                .append(cause.message.orEmpty())
            cause = cause.cause
            depth++
        }
        val text = chainText.toString().lowercase(Locale.ROOT)
        val code = error.errorCode
        return when {
            code == PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND ->
                "This channel could not be found. The stream address may have changed."
            code == PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE ||
                "parser" in text || "parsing" in text || "manifest" in text ||
                code in 3000..3999 ->
                "This stream appears to be malformed and could not be played."
            code in 6000..6999 || "widevine" in text || "drm" in text ||
                "licence" in text || "license" in text ->
                "This channel is protected, but its licence could not be obtained on this device."
            code in 4000..4999 || "mediacodec" in text || "decoder" in text ->
                "This stream uses a video format that this device cannot decode."
            code == PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS -> {
                // Specific HTTP causes were handled above.
                "The server refused access to this channel. " +
                    "It may need a different subscription or region."
            }
            code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ||
                code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT ||
                code == PlaybackException.ERROR_CODE_TIMEOUT || code in 2000..2999 ->
                "There was no network connection, or the channel took too long to respond. " +
                    "Check your connection and try again."
            else -> "This channel could not be played. Please try again."
        }
    }
}
