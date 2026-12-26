package com.bangmujer.teledrive

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.drinkless.tdlib.Client
import org.drinkless.tdlib.TdApi
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

enum class DriveCategory(val label: String) {
    ALL("Semua"), IMAGE("Image"), DOCUMENT("Document"), AUDIO("Audio"),
    ARCHIVE("Archive"), VIDEO("Video"), OTHER("Other")
}

data class DriveTopic(val id: Int, val name: String, val isGeneral: Boolean)

data class DriveFile(
    val id: Long,
    val fileId: Int,
    val name: String,
    val size: Long,
    val mimeType: String,
    val date: Long,
    val topicId: Int,
    val category: DriveCategory,
    val localPath: String? = null,
    val downloadProgress: Double? = null
) {
    val isDownloaded: Boolean
        get() = !localPath.isNullOrEmpty() && File(localPath).exists()
}

data class TransferItem(
    val id: String = UUID.randomUUID().toString(),
    val isUpload: Boolean,
    val name: String,
    val size: Long,
    val state: String,
    val progress: Double? = null,
    val detail: String = ""
)

sealed interface AuthStage {
    data object NeedsApiCredentials : AuthStage
    data object Starting : AuthStage
    data object WaitPhone : AuthStage
    data class WaitCode(val hint: String) : AuthStage
    data class WaitPassword(val hint: String) : AuthStage
    data object Ready : AuthStage
    data object Closed : AuthStage
    data class Unsupported(val text: String) : AuthStage
}

class TdException(message: String) : Exception(message)

/**
 * Klien TDLib langsung (tanpa backend), cerminan versi iOS.
 * Satu grup privat "TeleDrive Storage" = satu drive, topic = kategori.
 */
class TdClient(private val context: Context) {
    private val secure = SecureStore(context)
    private val scope = CoroutineScope(Dispatchers.Main)
    private var client: Client? = null
    private var started = false

    var stage by mutableStateOf<AuthStage>(AuthStage.NeedsApiCredentials)
        private set
    val topics = mutableStateListOf<DriveTopic>()
    val files = mutableStateListOf<DriveFile>()
    val transfers = mutableStateListOf<TransferItem>()
    var isLoadingFiles by mutableStateOf(false)
        private set
    var statusText by mutableStateOf("")
        private set
    var errorText by mutableStateOf<String?>(null)
    var connectionText by mutableStateOf("Menghubungkan…")
        private set
    var isConnected by mutableStateOf(false)
        private set

    private var storageChatId: Long = 0

    private val apiId: Int get() = secure.get(SecureStore.KEY_API_ID)?.toIntOrNull() ?: 0
    private val apiHash: String get() = secure.get(SecureStore.KEY_API_HASH) ?: ""
    val hasApiCredentials: Boolean get() = apiId > 0 && apiHash.isNotEmpty()

    init {
        if (hasApiCredentials) {
            stage = AuthStage.Starting
            start()
        }
    }

    fun saveApiCredentials(id: String, hash: String) {
        val value = id.trim().toIntOrNull()
        if (value == null || value <= 0 || hash.trim().isEmpty()) {
            errorText = "API ID harus angka dan API Hash tidak boleh kosong."
            return
        }
        secure.set(SecureStore.KEY_API_ID, value.toString())
        secure.set(SecureStore.KEY_API_HASH, hash.trim())
        errorText = null
        stage = AuthStage.Starting
        start()
    }

    fun resetApiCredentials() {
        secure.remove(SecureStore.KEY_API_ID)
        secure.remove(SecureStore.KEY_API_HASH)
        stage = AuthStage.NeedsApiCredentials
    }

    fun restart() {
        if (stage != AuthStage.Closed) return
        if (hasApiCredentials) {
            stage = AuthStage.Starting
            start()
        } else {
            stage = AuthStage.NeedsApiCredentials
        }
    }

    private fun start() {
        if (started) return
        started = true
        try {
            System.loadLibrary("tdjni")
        } catch (e: UnsatisfiedLinkError) {
            // Library mungkin sudah dimuat AAR.
        }
        client = Client.create(
            { update -> scope.launch { handle(update) } },
            null,
            null
        )
        scope.launch {
            try {
                send(TdApi.SetLogVerbosityLevel(1))
            } catch (e: Exception) {
                // abaikan
            }
        }
    }

    private suspend fun send(function: TdApi.Function<*>): TdApi.Object =
        suspendCancellableCoroutine { continuation ->
            val activeClient = client
            if (activeClient == null) {
                continuation.resumeWithException(TdException("TDLib belum siap."))
                return@suspendCancellableCoroutine
            }
            activeClient.send(function) { result ->
                if (result is TdApi.Error) {
                    continuation.resumeWithException(TdException(friendly(result.message)))
                } else {
                    continuation.resume(result)
                }
            }
        }

    private fun handle(update: TdApi.Object) {
        when (update) {
            is TdApi.UpdateAuthorizationState -> handleAuthState(update.authorizationState)
            is TdApi.UpdateConnectionState -> {
                when (update.state) {
                    is TdApi.ConnectionStateReady -> {
                        isConnected = true; connectionText = "Terhubung"
                    }
                    is TdApi.ConnectionStateWaitingForNetwork -> {
                        isConnected = false; connectionText = "Menunggu jaringan"
                    }
                    is TdApi.ConnectionStateUpdating -> {
                        isConnected = false; connectionText = "Memperbarui…"
                    }
                    else -> {
                        isConnected = false; connectionText = "Menghubungkan…"
                    }
                }
            }
            is TdApi.UpdateFile -> applyFileUpdate(update.file)
            is TdApi.UpdateNewMessage -> {
                val message = update.message
                if (message.chatId == storageChatId) {
                    parseFile(message)?.let { parsed ->
                        if (files.none { it.id == parsed.id }) files.add(0, parsed)
                    }
                }
            }
            is TdApi.UpdateDeleteMessages -> {
                if (update.chatId == storageChatId) {
                    val ids = update.messageIds.toSet()
                    files.removeAll { it.id in ids }
                }
            }
        }
    }

    private fun handleAuthState(state: TdApi.AuthorizationState) {
        when (state) {
            is TdApi.AuthorizationStateWaitTdlibParameters -> scope.launch { sendParameters() }
            is TdApi.AuthorizationStateWaitPhoneNumber -> stage = AuthStage.WaitPhone
            is TdApi.AuthorizationStateWaitCode ->
                stage = AuthStage.WaitCode(state.codeInfo?.phoneNumber ?: "")
            is TdApi.AuthorizationStateWaitPassword ->
                stage = AuthStage.WaitPassword(state.passwordHint ?: "")
            is TdApi.AuthorizationStateReady -> {
                stage = AuthStage.Ready
                scope.launch { loadStorage() }
            }
            is TdApi.AuthorizationStateClosed -> {
                stage = AuthStage.Closed
                started = false
                client = null
            }
            is TdApi.AuthorizationStateWaitOtherDeviceConfirmation ->
                stage = AuthStage.Unsupported(
                    "Konfirmasi login dari perangkat Telegram lain: ${state.link}"
                )
            else -> stage = AuthStage.Unsupported(
                "Status login belum didukung: ${state.javaClass.simpleName}"
            )
        }
    }

    private suspend fun sendParameters() {
        val base = File(context.filesDir, "tdlib")
        base.mkdirs()
        try {
            send(TdApi.SetTdlibParameters().apply {
                useTestDc = false
                databaseDirectory = File(base, "db").absolutePath
                filesDirectory = File(base, "files").absolutePath
                databaseEncryptionKey = secure.databaseEncryptionKey()
                useFileDatabase = true
                useChatInfoDatabase = true
                useMessageDatabase = true
                useSecretChats = false
                apiId = this@TdClient.apiId
                apiHash = this@TdClient.apiHash
                systemLanguageCode = "id"
                deviceModel = android.os.Build.MODEL ?: "Android"
                systemVersion = android.os.Build.VERSION.RELEASE ?: ""
                applicationVersion = "0.2.0"
            })
        } catch (e: Exception) {
            errorText = e.message
        }
    }

    private suspend fun run(block: suspend () -> Unit) {
        errorText = null
        try {
            block()
        } catch (e: Exception) {
            errorText = e.message
        }
    }

    fun sendPhone(phone: String) {
        scope.launch {
            run {
                send(TdApi.SetAuthenticationPhoneNumber().apply {
                    phoneNumber = phone.trim()
                    settings = TdApi.PhoneNumberAuthenticationSettings().apply {
                        allowFlashCall = false
                        allowMissedCall = false
                        isCurrentPhoneNumber = true
                        hasUnknownPhoneNumber = false
                        allowSmsRetrieverApi = false
                    }
                })
            }
        }
    }

    fun sendCode(code: String) {
        scope.launch { run { send(TdApi.CheckAuthenticationCode().apply { this.code = code.trim() }) } }
    }

    fun sendPassword(password: String) {
        scope.launch { run { send(TdApi.CheckAuthenticationPassword().apply { this.password = password }) } }
    }

    fun logout(removeCredentials: Boolean = false) {
        scope.launch {
            run { send(TdApi.LogOut()) }
            files.clear()
            topics.clear()
            transfers.clear()
            storageChatId = 0
            statusText = ""
            clearStagingUploads()
            if (removeCredentials) {
                secure.remove(SecureStore.KEY_API_ID)
                secure.remove(SecureStore.KEY_API_HASH)
                secure.remove(SecureStore.KEY_DB)
            }
        }
    }

    fun clearCache() {
        scope.launch {
            clearStagingUploads()
            run {
                send(TdApi.OptimizeStorage().apply {
                    size = 0
                    ttl = 0
                    count = 0
                    immunityDelay = 0
                    fileTypes = emptyArray()
                    chatIds = longArrayOf()
                    excludeChatIds = longArrayOf()
                    returnDeletedFileStatistics = false
                    chatLimit = 0
                })
                for (i in files.indices) {
                    files[i] = files[i].copy(localPath = null, downloadProgress = null)
                }
                statusText = "Cache dibersihkan."
            }
        }
    }

    private fun clearStagingUploads() {
        File(context.filesDir, "uploads").deleteRecursively()
    }

    // MARK: Storage

    suspend fun loadStorage() {
        isLoadingFiles = true
        statusText = "Mencari grup TeleDrive Storage…"
        try {
            storageChatId = findStorageChat()
            if (storageChatId == 0L) {
                errorText = "Grup \"TeleDrive Storage\" tidak ketemu di akun ini. " +
                    "Buat grup privat dengan topics dulu, atau periksa nama grupnya persis."
                statusText = ""
                return
            }
            loadTopics()
            loadFiles()
            statusText = ""
        } catch (e: Exception) {
            errorText = e.message
            statusText = ""
        } finally {
            isLoadingFiles = false
        }
    }

    fun refresh() {
        scope.launch { loadStorage() }
    }

    private suspend fun findStorageChat(): Long {
        try {
            send(TdApi.LoadChats().apply { chatList = TdApi.ChatListMain(); limit = 100 })
        } catch (e: Exception) {
            // daftar mungkin sudah termuat
        }
        var ids: LongArray = longArrayOf()
        val searched = send(TdApi.SearchChats().apply { query = "TeleDrive Storage"; limit = 20 })
        if (searched is TdApi.Chats) ids = searched.chatIds
        if (ids.isEmpty()) {
            val main = send(TdApi.GetChats().apply { chatList = TdApi.ChatListMain(); limit = 100 })
            if (main is TdApi.Chats) ids = main.chatIds
        }
        for (id in ids) {
            try {
                val chat = send(TdApi.GetChat().apply { chatId = id })
                if (chat is TdApi.Chat && chat.title == "TeleDrive Storage") return id
            } catch (e: Exception) {
                // lanjut ke kandidat berikutnya
            }
        }
        return 0
    }

    private suspend fun loadTopics() {
        val result = mutableListOf(DriveTopic(0, "General", true))
        try {
            val response = send(TdApi.GetForumTopics().apply {
                chatId = storageChatId
                query = ""
                iconCustomEmojiId = 0
                excludeOpen = false
                excludeClosed = false
                offsetDate = 0
                offsetMessageId = 0
                offsetForumTopicId = 0
                limit = 100
            })
            if (response is TdApi.ForumTopics) {
                for (topic in response.topics) {
                    val info = topic.info ?: continue
                    if (info.isGeneral) {
                        result[0] = DriveTopic(
                            info.forumTopicId,
                            info.name.ifEmpty { "General" },
                            true
                        )
                    } else if (result.none { it.id == info.forumTopicId }) {
                        result.add(DriveTopic(info.forumTopicId, info.name, false))
                    }
                }
            }
        } catch (e: Exception) {
            // topic gagal dimuat: General saja
        }
        topics.clear()
        topics.addAll(result)
    }

    private suspend fun loadFiles() {
        statusText = "Memuat daftar file…"
        val collected = mutableListOf<DriveFile>()
        var fromMessageId = 0L
        for (pageIndex in 0 until 20) {
            val page = send(TdApi.GetChatHistory().apply {
                chatId = storageChatId
                this.fromMessageId = fromMessageId
                offset = 0
                limit = 100
                onlyLocal = false
            })
            if (page !is TdApi.Messages || page.messages.isEmpty()) break
            for (message in page.messages) {
                parseFile(message)?.let { file ->
                    if (collected.none { it.id == file.id }) collected.add(file)
                }
            }
            val lastId = page.messages.last().id
            if (lastId == 0L || lastId == fromMessageId || page.messages.size < 2) break
            fromMessageId = lastId
        }
        files.clear()
        files.addAll(collected.sortedByDescending { it.date })
    }

    private fun parseFile(message: TdApi.Message): DriveFile? {
        var name = ""
        var mime = ""
        var fileObject: TdApi.File? = null
        val contentType: String
        when (val content = message.content) {
            is TdApi.MessageDocument -> {
                contentType = "document"
                name = content.document.fileName
                mime = content.document.mimeType
                fileObject = content.document.document
            }
            is TdApi.MessagePhoto -> {
                contentType = "photo"
                name = "Foto ${message.date}.jpg"
                mime = "image/jpeg"
                fileObject = content.photo.sizes.lastOrNull()?.photo
            }
            is TdApi.MessageVideo -> {
                contentType = "video"
                name = content.video.fileName.ifEmpty { "Video ${message.date}.mp4" }
                mime = content.video.mimeType
                fileObject = content.video.video
            }
            is TdApi.MessageAudio -> {
                contentType = "audio"
                name = content.audio.fileName.ifEmpty { "${content.audio.title}.mp3" }
                mime = content.audio.mimeType
                fileObject = content.audio.audio
            }
            is TdApi.MessageAnimation -> {
                contentType = "video"
                name = content.animation.fileName.ifEmpty { "Animasi ${message.date}.mp4" }
                mime = content.animation.mimeType
                fileObject = content.animation.animation
            }
            is TdApi.MessageVoiceNote -> {
                contentType = "audio"
                name = "Voice ${message.date}.ogg"
                mime = content.voiceNote.mimeType
                fileObject = content.voiceNote.voice
            }
            else -> return null
        }
        val file = fileObject ?: return null
        val topicId = (message.topicId as? TdApi.MessageTopicForum)?.forumTopicId ?: 0
        return DriveFile(
            id = message.id,
            fileId = file.id,
            name = name.ifEmpty { "File ${message.id}" },
            size = file.size,
            mimeType = mime,
            date = message.date.toLong(),
            topicId = topicId,
            category = categoryFor(name, mime, contentType),
            localPath = if (file.local.isDownloadingCompleted) file.local.path else null
        )
    }

    private fun categoryFor(name: String, mime: String, contentType: String): DriveCategory {
        when (contentType) {
            "photo" -> return DriveCategory.IMAGE
            "video" -> return DriveCategory.VIDEO
            "audio" -> return DriveCategory.AUDIO
        }
        val ext = name.substringAfterLast('.', "").lowercase()
        return when {
            ext in listOf("jpg", "jpeg", "png", "gif", "webp", "heic", "bmp") ||
                mime.startsWith("image/") -> DriveCategory.IMAGE
            ext in listOf("mp4", "mov", "mkv", "avi", "webm", "m4v") ||
                mime.startsWith("video/") -> DriveCategory.VIDEO
            ext in listOf("mp3", "m4a", "aac", "ogg", "flac", "wav", "opus") ||
                mime.startsWith("audio/") -> DriveCategory.AUDIO
            ext in listOf("zip", "rar", "7z", "tar", "gz", "xz", "bz2") -> DriveCategory.ARCHIVE
            ext in listOf("pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "csv") ||
                mime.startsWith("text/") || mime.contains("pdf") -> DriveCategory.DOCUMENT
            else -> DriveCategory.OTHER
        }
    }

    // MARK: Download / upload / delete

    fun download(file: DriveFile) {
        scope.launch {
            val transfer = TransferItem(
                isUpload = false, name = file.name, size = file.size,
                state = "Berjalan", progress = 0.0
            )
            transfers.add(0, transfer)
            try {
                val response = send(TdApi.DownloadFile().apply {
                    fileId = file.fileId
                    priority = 16
                    offset = 0
                    limit = 0
                    synchronous = true
                })
                if (response is TdApi.File) applyFileUpdate(response)
                finishTransfer(transfer.id, "Selesai", "")
            } catch (e: Exception) {
                finishTransfer(transfer.id, "Gagal", e.message ?: "")
                errorText = e.message
            }
        }
    }

    fun cancelDownload(file: DriveFile) {
        scope.launch {
            run {
                send(TdApi.CancelDownloadFile().apply { fileId = file.fileId; onlyIfPending = false })
                val index = files.indexOfFirst { it.id == file.id }
                if (index >= 0) files[index] = files[index].copy(downloadProgress = null)
            }
        }
    }

    private fun applyFileUpdate(file: TdApi.File) {
        val index = files.indexOfFirst { it.fileId == file.id }
        if (index < 0) return
        if (file.local.isDownloadingCompleted) {
            files[index] = files[index].copy(
                localPath = file.local.path, downloadProgress = null
            )
        } else if (file.local.isDownloadingActive && files[index].size > 0) {
            val progress = (file.local.downloadedSize.toDouble() / files[index].size)
                .coerceIn(0.0, 1.0)
            files[index] = files[index].copy(downloadProgress = progress)
            val tIndex = transfers.indexOfFirst {
                !it.isUpload && it.state == "Berjalan" && it.name == files[index].name
            }
            if (tIndex >= 0) transfers[tIndex] = transfers[tIndex].copy(progress = progress)
        }
    }

    private fun finishTransfer(id: String, state: String, detail: String) {
        val index = transfers.indexOfFirst { it.id == id }
        if (index >= 0) {
            transfers[index] = transfers[index].copy(
                state = state, detail = detail,
                progress = if (state == "Selesai") 1.0 else transfers[index].progress
            )
        }
    }

    fun clearFinishedTransfers() {
        transfers.removeAll { it.state != "Berjalan" && it.state != "Mengantre" }
    }

    /** Antrean upload satu per satu supaya tidak kena flood wait. */
    fun enqueueUploads(uris: List<Uri>, topic: DriveTopic?) {
        scope.launch {
            for (uri in uris) upload(uri, topic)
        }
    }

    private suspend fun upload(uri: Uri, topic: DriveTopic?) {
        var displayName = "file"
        var fileSize = 0L
        context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameIndex >= 0) displayName = cursor.getString(nameIndex) ?: displayName
                if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                    fileSize = cursor.getLong(sizeIndex)
                }
            }
        }
        val transfer = TransferItem(
            isUpload = true, name = displayName, size = fileSize, state = "Berjalan"
        )
        transfers.add(0, transfer)
        if (fileSize == 0L) {
            finishTransfer(transfer.id, "Gagal", "File kosong.")
            errorText = "File kosong tidak bisa diupload."
            return
        }
        if (fileSize > 2_000_000_000L) {
            finishTransfer(transfer.id, "Gagal", "Melebihi batas 2 GB Telegram.")
            errorText = "File melebihi batas 2 GB Telegram."
            return
        }
        val staging = File(context.filesDir, "uploads").apply { mkdirs() }
        val destination = File(staging, displayName)
        try {
            withContext(Dispatchers.IO) {
                context.contentResolver.openInputStream(uri)?.use { input ->
                    destination.outputStream().use { output -> input.copyTo(output) }
                } ?: throw TdException("File tidak bisa dibaca.")
            }
        } catch (e: Exception) {
            finishTransfer(transfer.id, "Gagal", "Gagal menyiapkan file.")
            errorText = "Gagal menyiapkan file: ${e.message}"
            return
        }
        try {
            val topicId = if (topic != null && !topic.isGeneral) {
                TdApi.MessageTopicForum().apply { forumTopicId = topic.id }
            } else {
                null
            }
            send(TdApi.SendMessage().apply {
                chatId = storageChatId
                this.topicId = topicId
                inputMessageContent = TdApi.InputMessageDocument().apply {
                    document = TdApi.InputDocument().apply {
                        document = TdApi.InputFileLocal().apply {
                            path = destination.absolutePath
                        }
                        disableContentTypeDetection = false
                    }
                    caption = TdApi.FormattedText().apply {
                        text = ""
                        entities = emptyArray()
                    }
                }
            })
            finishTransfer(transfer.id, "Selesai", "")
            statusText = "Upload terkirim."
        } catch (e: Exception) {
            finishTransfer(transfer.id, "Gagal", e.message ?: "")
            errorText = e.message
        }
    }

    fun delete(file: DriveFile) {
        scope.launch {
            run {
                send(TdApi.DeleteMessages().apply {
                    chatId = storageChatId
                    messageIds = longArrayOf(file.id)
                    revoke = true
                })
                files.removeAll { it.id == file.id }
            }
        }
    }

    private fun friendly(message: String): String = when {
        message == "PHONE_NUMBER_INVALID" ->
            "Nomor HP tidak valid. Pakai format internasional, contoh +62812…"
        message == "PHONE_CODE_INVALID" -> "Kode OTP salah."
        message == "PHONE_CODE_EXPIRED" -> "Kode OTP sudah kedaluwarsa, minta kode baru."
        message == "PASSWORD_HASH_INVALID" -> "Password 2FA salah."
        message == "API_ID_INVALID" ->
            "API ID / API Hash tidak valid. Periksa lagi dari my.telegram.org."
        message.startsWith("FLOOD_WAIT_") -> {
            val seconds = message.removePrefix("FLOOD_WAIT_").toIntOrNull()
            if (seconds != null) {
                "Telegram membatasi sementara (flood wait). Coba lagi dalam $seconds detik."
            } else {
                message
            }
        }
        else -> message
    }
}
