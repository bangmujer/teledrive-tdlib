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
import org.json.JSONArray
import org.json.JSONObject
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
    val downloadProgress: Double? = null,
    val isManaged: Boolean = false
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
    val detail: String = "",
    val sourcePath: String? = null,
    val topicId: Int? = null,
    val topicName: String? = null,
    val topicIsGeneral: Boolean? = null
)

data class StorageCandidate(
    val id: Long,
    val title: String,
    val supergroupId: Long,
    val isForum: Boolean,
    val isOwner: Boolean = true,
    val canDelete: Boolean = true,
    val canManageTopics: Boolean = true
)

data class VirtualFolder(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val fileIds: List<Long> = emptyList()
)

sealed interface AuthStage {
    data object NeedsApiCredentials : AuthStage
    data object Starting : AuthStage
    data object WaitPhone : AuthStage
    data class WaitCode(val hint: String) : AuthStage
    data class WaitPassword(val hint: String) : AuthStage
    data object NeedsStorageSetup : AuthStage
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
    var favorites by mutableStateOf<Set<Long>>(emptySet())
        private set
    var recent by mutableStateOf<Map<Long, Long>>(emptyMap())
        private set
    val folders = mutableStateListOf<VirtualFolder>()
    var keepOffline by mutableStateOf<Set<Long>>(emptySet())
        private set
    val candidateGroups = mutableStateListOf<StorageCandidate>()
    var storageChatTitle by mutableStateOf("TeleDrive Storage")
        private set
    var isSettingUpStorage by mutableStateOf(false)
        private set
    var isSavedMessagesStorage by mutableStateOf(false)
        private set
    var storageWarning by mutableStateOf("")
        private set
    var storageCanDelete by mutableStateOf(true)
        private set
    var storageRole by mutableStateOf("Owner")
        private set
    var managedIds by mutableStateOf<Set<Long>>(emptySet())
        private set
    var profileName by mutableStateOf("")
        private set
    var profileUsername by mutableStateOf("")
        private set
    var profilePhone by mutableStateOf("")
        private set
    var profileUserId by mutableStateOf(0L)
        private set
    var activeSessionCount by mutableStateOf(-1)
        private set
    var profilePhotoPath by mutableStateOf<String?>(null)
        private set

    val maskedPhone: String
        get() {
            val digits = profilePhone.filter { it.isDigit() }
            return when {
                profilePhone.isEmpty() -> "-"
                digits.length <= 6 -> "••••"
                else -> "+${digits.take(2)} •••• •••• ${digits.takeLast(4)}"
            }
        }
    val maskedApiId: String
        get() {
            val id = secure.get("api_id") ?: ""
            return when {
                id.isEmpty() -> "Belum diatur"
                id.length <= 4 -> "••••"
                else -> "•••••${id.takeLast(4)}"
            }
        }
    val profileInitials: String
        get() {
            val initials = profileName.split(" ").filter { it.isNotEmpty() }
                .take(2).joinToString("") { it.first().toString() }
            return initials.ifEmpty { "T" }.uppercase()
        }

    suspend fun loadProfile() {
        try {
            val me = send(TdApi.GetMe())
            if (me is TdApi.User) {
                profileUserId = me.id
                profileName = listOf(me.firstName, me.lastName)
                    .filter { it.isNotEmpty() }.joinToString(" ")
                profileUsername = me.usernames?.activeUsernames?.firstOrNull() ?: ""
                profilePhone = me.phoneNumber
                val small = me.profilePhoto?.small
                if (small != null) {
                    if (small.local.isDownloadingCompleted) {
                        profilePhotoPath = small.local.path
                    } else {
                        try {
                            val downloaded = send(TdApi.DownloadFile().apply {
                                fileId = small.id
                                priority = 16
                                offset = 0
                                limit = 0
                                synchronous = true
                            })
                            if (downloaded is TdApi.File &&
                                downloaded.local.isDownloadingCompleted
                            ) {
                                profilePhotoPath = downloaded.local.path
                            }
                        } catch (e: Exception) {
                            // fallback inisial
                        }
                    }
                }
            }
        } catch (e: Exception) {
            // profil tetap tampil dengan data yang ada
        }
        try {
            val sessions = send(TdApi.GetActiveSessions())
            if (sessions is TdApi.Sessions) {
                activeSessionCount = sessions.sessions.size
            }
        } catch (e: Exception) {
            activeSessionCount = -1
        }
    }

    /** Hapus data lokal TeleDrive tanpa menyentuh file Telegram,
     *  sesi, atau kredensial. */
    fun deleteLocalData() {
        favorites = emptySet()
        recent = emptyMap()
        folders.clear()
        keepOffline = emptySet()
        managedIds = emptySet()
        transfers.clear()
        saveMetadata()
        saveTransfers()
        clearCache()
        statusText = "Data lokal dihapus. File Telegram tidak terhapus."
    }
    private var pendingMigration: Pair<Long, List<DriveFile>>? = null
    private var myUserId: Long = 0

    private var storageChatId: Long = 0

    private val apiId: Int get() = secure.get(SecureStore.KEY_API_ID)?.toIntOrNull() ?: 0
    private val apiHash: String get() = secure.get(SecureStore.KEY_API_HASH) ?: ""
    val hasApiCredentials: Boolean get() = apiId > 0 && apiHash.isNotEmpty()

    init {
        loadMetadata()
        loadPersistedTransfers()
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
                applicationVersion = "0.5.1"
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

    // MARK: Metadata lokal

    private val metadataFile: File get() = File(context.filesDir, "metadata.json")

    private fun metadataJson(): JSONObject {
        val recentJson = JSONObject()
        recent.forEach { (id, time) -> recentJson.put(id.toString(), time) }
        val foldersJson = JSONArray()
        folders.forEach { folder ->
            foldersJson.put(JSONObject().apply {
                put("id", folder.id)
                put("name", folder.name)
                put("fileIds", JSONArray(folder.fileIds))
            })
        }
        return JSONObject().apply {
            put("version", 1)
            put("favorites", JSONArray(favorites.toList()))
            put("recent", recentJson)
            put("folders", foldersJson)
            put("keepOffline", JSONArray(keepOffline.toList()))
            put("managedIds", JSONArray(managedIds.toList()))
        }
    }

    private fun applyMetadataJson(json: JSONObject) {
        favorites = json.optJSONArray("favorites")?.let { array ->
            (0 until array.length()).map { array.getLong(it) }.toSet()
        } ?: emptySet()
        val recentJson = json.optJSONObject("recent")
        recent = if (recentJson == null) emptyMap() else {
            recentJson.keys().asSequence().mapNotNull { key ->
                key.toLongOrNull()?.let { it to recentJson.getLong(key) }
            }.toMap()
        }
        folders.clear()
        json.optJSONArray("folders")?.let { array ->
            for (i in 0 until array.length()) {
                val item = array.getJSONObject(i)
                val ids = item.optJSONArray("fileIds")?.let { idArray ->
                    (0 until idArray.length()).map { idArray.getLong(it) }
                } ?: emptyList()
                folders.add(
                    VirtualFolder(
                        item.optString("id", UUID.randomUUID().toString()),
                        item.optString("name", "Folder"),
                        ids
                    )
                )
            }
        }
        keepOffline = json.optJSONArray("keepOffline")?.let { array ->
            (0 until array.length()).map { array.getLong(it) }.toSet()
        } ?: emptySet()
        managedIds = json.optJSONArray("managedIds")?.let { array ->
            (0 until array.length()).map { array.getLong(it) }.toSet()
        } ?: emptySet()
    }

    private fun loadMetadata() {
        try {
            if (metadataFile.exists()) {
                applyMetadataJson(JSONObject(metadataFile.readText()))
            }
        } catch (e: Exception) {
            // metadata rusak: mulai kosong, file Telegram tetap aman
        }
    }

    private fun saveMetadata() {
        try {
            metadataFile.writeText(metadataJson().toString())
        } catch (e: Exception) {
            // abaikan
        }
    }

    fun toggleFavorite(file: DriveFile) {
        favorites = if (file.id in favorites) favorites - file.id else favorites + file.id
        saveMetadata()
    }

    fun markRecent(file: DriveFile) {
        recent = recent + (file.id to System.currentTimeMillis() / 1000)
        saveMetadata()
    }

    fun createFolder(name: String) {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return
        folders.add(VirtualFolder(name = trimmed))
        saveMetadata()
    }

    fun renameFolder(folder: VirtualFolder, name: String) {
        val trimmed = name.trim()
        val index = folders.indexOfFirst { it.id == folder.id }
        if (trimmed.isEmpty() || index < 0) return
        folders[index] = folders[index].copy(name = trimmed)
        saveMetadata()
    }

    fun deleteFolder(folder: VirtualFolder) {
        folders.removeAll { it.id == folder.id }
        saveMetadata()
    }

    fun toggleFileInFolder(file: DriveFile, folder: VirtualFolder) {
        val index = folders.indexOfFirst { it.id == folder.id }
        if (index < 0) return
        val current = folders[index]
        folders[index] = current.copy(
            fileIds = if (file.id in current.fileIds) current.fileIds - file.id
                      else current.fileIds + file.id
        )
        saveMetadata()
    }

    fun offlineFile(file: DriveFile): File =
        File(File(context.filesDir, "offline"), "${file.id}-${file.name}")

    fun effectivePath(file: DriveFile): String? {
        val offline = offlineFile(file)
        if (file.id in keepOffline && offline.exists()) return offline.absolutePath
        return if (file.isDownloaded) file.localPath else null
    }

    fun toggleKeepOffline(file: DriveFile) {
        scope.launch {
            if (file.id in keepOffline) {
                keepOffline = keepOffline - file.id
                offlineFile(file).delete()
                saveMetadata()
                return@launch
            }
            var current = files.firstOrNull { it.id == file.id } ?: file
            if (!current.isDownloaded) {
                downloadAndWait(current)
                current = files.firstOrNull { it.id == file.id } ?: current
            }
            val path = current.localPath
            if (path == null || !current.isDownloaded) {
                errorText = "File belum terdownload, belum bisa disimpan offline."
                return@launch
            }
            try {
                val destination = offlineFile(current)
                destination.parentFile?.mkdirs()
                withContext(Dispatchers.IO) {
                    File(path).copyTo(destination, overwrite = true)
                }
                keepOffline = keepOffline + file.id
                saveMetadata()
                statusText = "Disimpan untuk offline."
            } catch (e: Exception) {
                errorText = "Gagal menyimpan offline: ${e.message}"
            }
        }
    }

    val duplicateGroups: List<List<DriveFile>>
        get() = files.groupBy { "${it.name.lowercase()}|${it.size}|${it.mimeType}" }
            .values.filter { it.size > 1 }
            .map { group -> group.sortedByDescending { it.date } }
            .sortedBy { it.firstOrNull()?.name ?: "" }

    /** Backup metadata saja: tanpa API Hash, OTP, password, atau sesi. */
    fun exportBackup(uri: Uri) {
        scope.launch {
            try {
                withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { output ->
                        output.write(metadataJson().toString(2).toByteArray())
                    } ?: throw TdException("File backup tidak bisa ditulis.")
                }
                statusText = "Backup metadata tersimpan."
            } catch (e: Exception) {
                errorText = "Gagal membuat backup: ${e.message}"
            }
        }
    }

    fun importBackup(uri: Uri) {
        scope.launch {
            try {
                val text = withContext(Dispatchers.IO) {
                    context.contentResolver.openInputStream(uri)?.bufferedReader()?.readText()
                        ?: throw TdException("File backup tidak bisa dibaca.")
                }
                applyMetadataJson(JSONObject(text))
                saveMetadata()
                statusText = "Backup metadata dipulihkan."
            } catch (e: Exception) {
                errorText = "File backup tidak valid."
            }
        }
    }

    fun deleteBatch(batch: List<DriveFile>) {
        scope.launch { batch.forEach { deleteAndWait(it) } }
    }

    fun favoriteBatch(batch: List<DriveFile>, favorite: Boolean) {
        favorites = if (favorite) favorites + batch.map { it.id }
                    else favorites - batch.map { it.id }.toSet()
        saveMetadata()
    }

    fun downloadBatch(batch: List<DriveFile>) {
        scope.launch {
            batch.filter { !it.isDownloaded }.forEach { downloadAndWait(it) }
        }
    }

    // MARK: Transfer persisten

    private val transfersFile: File get() = File(context.filesDir, "transfers.json")

    private fun saveTransfers() {
        try {
            val array = JSONArray()
            transfers.forEach { item ->
                array.put(JSONObject().apply {
                    put("id", item.id)
                    put("isUpload", item.isUpload)
                    put("name", item.name)
                    put("size", item.size)
                    put("state", item.state)
                    put("detail", item.detail)
                    item.sourcePath?.let { put("sourcePath", it) }
                    item.topicId?.let { put("topicId", it) }
                    item.topicName?.let { put("topicName", it) }
                    item.topicIsGeneral?.let { put("topicIsGeneral", it) }
                })
            }
            transfersFile.writeText(array.toString())
        } catch (e: Exception) {
            // abaikan
        }
    }

    private fun loadPersistedTransfers() {
        try {
            if (!transfersFile.exists()) return
            val array = JSONArray(transfersFile.readText())
            for (i in 0 until array.length()) {
                val item = array.getJSONObject(i)
                val state = item.optString("state", "Gagal")
                transfers.add(
                    TransferItem(
                        id = item.optString("id", UUID.randomUUID().toString()),
                        isUpload = item.optBoolean("isUpload"),
                        name = item.optString("name", "file"),
                        size = item.optLong("size"),
                        state = if (state == "Berjalan" || state == "Mengantre") "Gagal" else state,
                        detail = if (state == "Berjalan" || state == "Mengantre") {
                            "Terputus. Pakai Retry untuk mengulang."
                        } else {
                            item.optString("detail", "")
                        },
                        sourcePath = item.optString("sourcePath").ifEmpty { null },
                        topicId = if (item.has("topicId")) item.getInt("topicId") else null,
                        topicName = item.optString("topicName").ifEmpty { null },
                        topicIsGeneral = if (item.has("topicIsGeneral")) {
                            item.getBoolean("topicIsGeneral")
                        } else {
                            null
                        }
                    )
                )
            }
        } catch (e: Exception) {
            // abaikan
        }
    }

    fun retryUpload(item: TransferItem) {
        val path = item.sourcePath
        if (!item.isUpload || path == null || !File(path).exists()) {
            errorText = "File sumber upload sudah tidak ada di HP."
            return
        }
        scope.launch {
            val topic = DriveTopic(
                item.topicId ?: 0, item.topicName ?: "General", item.topicIsGeneral ?: true
            )
            uploadStaged(File(path), item.name, item.size, topic)
        }
    }

    // MARK: Storage

    suspend fun loadStorage() {
        isLoadingFiles = true
        statusText = "Mencari grup storage…"
        try {
            storageChatId = findStorageChat()
            if (storageChatId == 0L) {
                // Akun baru / belum punya grup: tawarkan buat otomatis
                // atau pilih grup yang sudah ada, jangan mentok error.
                statusText = ""
                stage = AuthStage.NeedsStorageSetup
                loadCandidateGroups()
                return
            }
            saveStorageChatId(storageChatId)
            isSavedMessagesStorage = context
                .getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
                .getBoolean("storage_is_saved_messages", false)
            if (isSavedMessagesStorage) storageChatTitle = "Pesan Tersimpan"
            stage = AuthStage.Ready
            loadProfile()
            if (!isSavedMessagesStorage) {
                try {
                    ensureStandardTopics()
                } catch (e: Exception) {
                    // topic belum bisa dilengkapi, daftar file tetap dimuat
                }
                checkStoragePrivacy()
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

    private fun saveStorageChatId(chatId: Long) {
        context.getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
            .edit().putLong("storage_chat_id", chatId).apply()
    }

    private suspend fun rememberStorageOwner() {
        if (myUserId == 0L) {
            try {
                val me = send(TdApi.GetMe())
                if (me is TdApi.User) myUserId = me.id
            } catch (e: Exception) {
                // abaikan
            }
        }
        if (myUserId != 0L) {
            context.getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
                .edit().putLong("storage_owner_user_id", myUserId).apply()
        }
    }

    /** Buat grup forum privat baru + topics standar, lalu pakai jadi storage. */
    fun createStorageGroup() {
        scope.launch {
            isSettingUpStorage = true
            try {
                val response = send(TdApi.CreateNewSupergroupChat().apply {
                    title = "TeleDrive Storage"
                    isForum = true
                    isChannel = false
                    description = "Storage pribadi TeleDrive. Jangan bagikan grup ini."
                    messageAutoDeleteTime = 0
                    forImport = false
                })
                if (response !is TdApi.Chat) throw TdException("Grup gagal dibuat.")
                storageChatId = response.id
                storageChatTitle = response.title.ifEmpty { "TeleDrive Storage" }
                storageRole = "Owner"
                storageCanDelete = true
                isSavedMessagesStorage = false
                saveStorageChatId(storageChatId)
                context.getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
                    .edit().putBoolean("storage_is_saved_messages", false).apply()
                rememberStorageOwner()
                ensureStandardTopics()
                stage = AuthStage.Ready
                loadStorage()
                runPendingMigrationIfNeeded()
            } catch (e: Exception) {
                errorText = "Gagal membuat grup storage: ${e.message}"
            } finally {
                isSettingUpStorage = false
            }
        }
    }

    /** Pakai grup yang sudah ada; aktifkan forum bila perlu (perlu owner). */
    fun selectStorageGroup(candidate: StorageCandidate) {
        scope.launch {
            isSettingUpStorage = true
            try {
                if (!candidate.isForum) {
                    send(TdApi.ToggleSupergroupIsForum().apply {
                        supergroupId = candidate.supergroupId
                        isForum = true
                        hasForumTabs = true
                    })
                }
                storageChatId = candidate.id
                storageChatTitle = candidate.title
                storageRole = if (candidate.isOwner) "Owner" else "Admin"
                storageCanDelete = candidate.canDelete
                isSavedMessagesStorage = false
                saveStorageChatId(storageChatId)
                context.getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
                    .edit().putBoolean("storage_is_saved_messages", false).apply()
                rememberStorageOwner()
                ensureStandardTopics()
                stage = AuthStage.Ready
                loadStorage()
                runPendingMigrationIfNeeded()
            } catch (e: Exception) {
                errorText = "Grup ini tidak bisa dipakai: ${e.message}. " +
                    "Mengaktifkan forum perlu hak owner grup."
            } finally {
                isSettingUpStorage = false
            }
        }
    }

    /** Pakai Pesan Tersimpan (Saved Messages) sebagai storage.
     *  Tidak ada topics di sana; kategori tetap dari tipe file. */
    fun useSavedMessages() {
        scope.launch {
            isSettingUpStorage = true
            try {
                val me = send(TdApi.GetMe())
                if (me !is TdApi.User) throw TdException("Akun tidak terbaca.")
                val chat = send(TdApi.CreatePrivateChat().apply {
                    userId = me.id
                    force = false
                })
                if (chat !is TdApi.Chat) {
                    throw TdException("Pesan Tersimpan tidak terbuka.")
                }
                storageChatId = chat.id
                storageChatTitle = "Pesan Tersimpan"
                storageRole = "Pribadi"
                storageCanDelete = true
                isSavedMessagesStorage = true
                saveStorageChatId(storageChatId)
                context.getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
                    .edit().putBoolean("storage_is_saved_messages", true).apply()
                rememberStorageOwner()
                stage = AuthStage.Ready
                loadStorage()
                runPendingMigrationIfNeeded()
            } catch (e: Exception) {
                errorText = "Gagal memakai Pesan Tersimpan: ${e.message}"
            } finally {
                isSettingUpStorage = false
            }
        }
    }

    /** Pindah storage sekaligus menyalin semua file ke tujuan. */
    fun startMigration() {
        pendingMigration = storageChatId to files.toList()
        scope.launch {
            stage = AuthStage.NeedsStorageSetup
            loadCandidateGroups()
        }
    }

    private suspend fun runPendingMigrationIfNeeded() {
        val pending = pendingMigration ?: return
        pendingMigration = null
        if (pending.first == storageChatId) return
        migrate(pending.second, pending.first)
    }

    /** Salin file per kategori ke topic tujuan. Ledger persisten
     *  mencegah salinan ganda; file lama tidak dihapus. */
    private suspend fun migrate(sourceFiles: List<DriveFile>, sourceChatId: Long) {
        val transfer = TransferItem(
            isUpload = true, name = "Migrasi storage",
            size = sourceFiles.sumOf { it.size }, state = "Berjalan",
            progress = 0.0, detail = "0/${sourceFiles.size} file"
        )
        transfers.add(0, transfer)
        saveTransfers()
        val ledgerFile = File(context.filesDir, "migration-ledger.json")
        val ledger = mutableMapOf<String, Long>()
        try {
            if (ledgerFile.exists()) {
                val json = JSONObject(ledgerFile.readText())
                json.keys().forEach { key -> ledger[key] = json.getLong(key) }
            }
        } catch (e: Exception) {
            // ledger rusak: mulai kosong
        }
        fun saveLedger() {
            try {
                val json = JSONObject()
                ledger.forEach { (key, value) -> json.put(key, value) }
                ledgerFile.writeText(json.toString())
            } catch (e: Exception) {
                // abaikan
            }
        }
        var done = 0
        var failed = 0
        val idMap = mutableMapOf<Long, Long>()
        for ((category, group) in sourceFiles.groupBy { it.category }) {
            val topicName = if (category == DriveCategory.ALL) "General" else category.label
            val targetTopic = topics.firstOrNull {
                it.name.lowercase() == topicName.lowercase()
            }
            val sorted = group.sortedBy { it.id }
            for (chunk in sorted.chunked(100)) {
                val todo = chunk.filter { ledger["$sourceChatId:${it.id}"] == null }
                for (file in chunk) {
                    val mapped = ledger["$sourceChatId:${file.id}"]
                    if (mapped != null) {
                        idMap[file.id] = mapped
                        done++
                    }
                }
                if (todo.isEmpty()) continue
                try {
                    val response = send(TdApi.ForwardMessages().apply {
                        chatId = storageChatId
                        topicId = if (!isSavedMessagesStorage &&
                            targetTopic != null && !targetTopic.isGeneral
                        ) {
                            TdApi.MessageTopicForum().apply {
                                forumTopicId = targetTopic.id
                            }
                        } else {
                            null
                        }
                        fromChatId = sourceChatId
                        messageIds = todo.map { it.id }.toLongArray()
                        sendCopy = true
                        removeCaption = false
                    })
                    val messages = (response as? TdApi.Messages)?.messages
                    todo.forEachIndexed { index, file ->
                        val newId = messages?.getOrNull(index)?.id ?: 0
                        if (newId != 0L) {
                            ledger["$sourceChatId:${file.id}"] = newId
                            idMap[file.id] = newId
                            done++
                        } else {
                            failed++
                        }
                    }
                    saveLedger()
                } catch (e: Exception) {
                    failed += todo.size
                }
                val index = transfers.indexOfFirst { it.id == transfer.id }
                if (index >= 0) {
                    transfers[index] = transfers[index].copy(
                        progress = (done + failed).toDouble() /
                            maxOf(sourceFiles.size, 1),
                        detail = "$done berhasil, $failed gagal dari ${sourceFiles.size} file"
                    )
                    saveTransfers()
                }
            }
        }
        favorites = favorites.map { idMap[it] ?: it }.toSet()
        keepOffline = keepOffline.map { idMap[it] ?: it }.toSet()
        managedIds = managedIds.map { idMap[it] ?: it }.toSet()
        recent = recent.mapKeys { (id, _) -> idMap[id] ?: id }
        for (index in folders.indices) {
            folders[index] = folders[index].copy(
                fileIds = folders[index].fileIds.map { idMap[it] ?: it }
            )
        }
        saveMetadata()
        finishTransfer(
            transfer.id, if (failed == 0) "Selesai" else "Gagal",
            "$done berhasil, $failed gagal. File lama tidak dihapus."
        )
        statusText = "Migrasi selesai: $done file tersalin."
        loadStorage()
    }

    fun changeStorageGroup() {
        scope.launch {
            stage = AuthStage.NeedsStorageSetup
            loadCandidateGroups()
        }
    }

    private suspend fun ensureStandardTopics() {
        loadTopics()
        val existing = topics.map { it.name.lowercase() }.toSet()
        for (name in listOf("Image", "Document", "Audio", "Archive", "Video", "Other")) {
            if (name.lowercase() in existing) continue
            send(TdApi.CreateForumTopic().apply {
                chatId = storageChatId
                this.name = name
                icon = TdApi.ForumTopicIcon().apply {
                    color = 7322096
                    customEmojiId = 0
                }
            })
        }
        loadTopics()
    }

    private suspend fun checkStoragePrivacy() {
        storageWarning = ""
        try {
            val chat = send(TdApi.GetChat().apply { chatId = storageChatId })
            if (chat !is TdApi.Chat) return
            val type = chat.type
            if (type !is TdApi.ChatTypeSupergroup) return
            val supergroup = send(TdApi.GetSupergroup().apply {
                supergroupId = type.supergroupId
            })
            if (supergroup is TdApi.Supergroup) {
                val active = supergroup.usernames?.activeUsernames
                if (!active.isNullOrEmpty()) {
                    storageWarning = "Grup storage ini publik (@${active[0]}). " +
                        "Disarankan pakai grup privat untuk file pribadi."
                }
            }
        } catch (e: Exception) {
            // abaikan
        }
    }

    suspend fun loadCandidateGroups() {
        try {
            send(TdApi.LoadChats().apply { chatList = TdApi.ChatListMain(); limit = 100 })
        } catch (e: Exception) {
            // daftar mungkin sudah termuat
        }
        val main = try {
            send(TdApi.GetChats().apply { chatList = TdApi.ChatListMain(); limit = 100 })
        } catch (e: Exception) {
            return
        }
        if (main !is TdApi.Chats) return
        val result = mutableListOf<StorageCandidate>()
        for (id in main.chatIds.take(60)) {
            try {
                val chat = send(TdApi.GetChat().apply { chatId = id })
                if (chat !is TdApi.Chat) continue
                val type = chat.type
                if (type !is TdApi.ChatTypeSupergroup) continue
                var isForum = false
                var isOwner = false
                var isAdmin = false
                var canDelete = true
                var canManageTopics = true
                try {
                    val supergroup = send(TdApi.GetSupergroup().apply {
                        supergroupId = type.supergroupId
                    })
                    if (supergroup is TdApi.Supergroup) {
                        isForum = supergroup.isForum
                        isOwner = supergroup.status is TdApi.ChatMemberStatusCreator
                        val status = supergroup.status
                        if (status is TdApi.ChatMemberStatusAdministrator) {
                            isAdmin = true
                            canDelete = status.rights?.canDeleteMessages ?: false
                            canManageTopics = status.rights?.canManageTopics ?: false
                        }
                    }
                } catch (e: Exception) {
                    // abaikan, anggap bukan milik/admin
                }
                // Owner selalu boleh. Admin non-owner hanya kalau grupnya
                // sudah forum. Member biasa ditolak.
                if (!isOwner && !(isAdmin && isForum)) continue
                result.add(
                    StorageCandidate(
                        id, chat.title.ifEmpty { "Grup" }, type.supergroupId, isForum,
                        isOwner, canDelete, canManageTopics
                    )
                )
            } catch (e: Exception) {
                // lanjut
            }
        }
        candidateGroups.clear()
        candidateGroups.addAll(result)
    }

    fun refresh() {
        scope.launch { loadStorage() }
    }

    private suspend fun findStorageChat(): Long {
        // Grup pilihan pengguna yang tersimpan menang, apa pun namanya.
        val prefs = context.getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
        val savedId = prefs.getLong("storage_chat_id", 0)
        val ownerId = prefs.getLong("storage_owner_user_id", 0)
        if (ownerId != 0L) {
            try {
                val me = send(TdApi.GetMe())
                if (me is TdApi.User) myUserId = me.id
            } catch (e: Exception) {
                // abaikan
            }
            if (myUserId != 0L && myUserId != ownerId) {
                // Akun Telegram berganti: jangan pakai storage akun lama.
                return 0
            }
        }
        if (savedId != 0L) {
            try {
                val chat = send(TdApi.GetChat().apply { chatId = savedId })
                if (chat is TdApi.Chat) {
                    if (chat.title.isNotEmpty()) storageChatTitle = chat.title
                    return savedId
                }
            } catch (e: Exception) {
                // grup tersimpan sudah tidak bisa diakses, cari lagi
            }
        }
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
                if (chat is TdApi.Chat && chat.title == "TeleDrive Storage") {
                    storageChatTitle = "TeleDrive Storage"
                    return id
                }
            } catch (e: Exception) {
                // lanjut ke kandidat berikutnya
            }
        }
        return 0
    }

    private suspend fun loadTopics() {
        val result = mutableListOf(DriveTopic(0, "General", true))
        if (isSavedMessagesStorage) {
            topics.clear()
            topics.addAll(result)
            return
        }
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
        if (!isSavedMessagesStorage) {
            for (topic in topics.filter { !it.isGeneral }) {
                var topicFrom = 0L
                for (pageIndex in 0 until 20) {
                    val page = try {
                        send(TdApi.GetForumTopicHistory().apply {
                            chatId = storageChatId
                            forumTopicId = topic.id
                            fromMessageId = topicFrom
                            offset = 0
                            limit = 100
                        })
                    } catch (e: Exception) { break }
                    if (page !is TdApi.Messages || page.messages.isEmpty()) break
                    for (message in page.messages) {
                        parseFile(message)?.let { file ->
                            if (collected.none { it.id == file.id }) collected.add(file)
                        }
                    }
                    val lastId = page.messages.last().id
                    if (lastId == 0L || lastId == topicFrom || page.messages.size < 2) break
                    topicFrom = lastId
                }
            }
        }
        files.clear()
        files.addAll(collected.sortedByDescending { it.date })
    }

    private fun parseFile(message: TdApi.Message): DriveFile? {
        var name = ""
        var mime = ""
        var captionText = ""
        var fileObject: TdApi.File? = null
        val contentType: String
        when (val content = message.content) {
            is TdApi.MessageDocument -> {
                contentType = "document"
                name = content.document.fileName
                mime = content.document.mimeType
                fileObject = content.document.document
                captionText = content.caption?.text ?: ""
            }
            is TdApi.MessagePhoto -> {
                contentType = "photo"
                name = "Foto ${message.date}.jpg"
                mime = "image/jpeg"
                fileObject = content.photo.sizes.lastOrNull()?.photo
                captionText = content.caption?.text ?: ""
            }
            is TdApi.MessageVideo -> {
                contentType = "video"
                name = content.video.fileName.ifEmpty { "Video ${message.date}.mp4" }
                mime = content.video.mimeType
                fileObject = content.video.video
                captionText = content.caption?.text ?: ""
            }
            is TdApi.MessageAudio -> {
                contentType = "audio"
                name = content.audio.fileName.ifEmpty { "${content.audio.title}.mp3" }
                mime = content.audio.mimeType
                fileObject = content.audio.audio
                captionText = content.caption?.text ?: ""
            }
            is TdApi.MessageAnimation -> {
                contentType = "video"
                name = content.animation.fileName.ifEmpty { "Animasi ${message.date}.mp4" }
                mime = content.animation.mimeType
                fileObject = content.animation.animation
                captionText = content.caption?.text ?: ""
            }
            is TdApi.MessageVoiceNote -> {
                contentType = "audio"
                name = "Voice ${message.date}.ogg"
                mime = content.voiceNote.mimeType
                fileObject = content.voiceNote.voice
                captionText = content.caption?.text ?: ""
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
            localPath = if (file.local.isDownloadingCompleted) file.local.path else null,
            isManaged = captionText.contains("[tdrive:v1:") || message.id in managedIds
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
        scope.launch { downloadAndWait(file) }
    }

    suspend fun downloadAndWait(file: DriveFile) {
            val transfer = TransferItem(
                isUpload = false, name = file.name, size = file.size,
                state = "Berjalan", progress = 0.0
            )
            transfers.add(0, transfer)
            saveTransfers()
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
            saveTransfers()
        }
    }

    fun clearFinishedTransfers() {
        transfers.removeAll { it.state != "Berjalan" && it.state != "Mengantre" }
        saveTransfers()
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
        // Subfolder per transfer: file gagal tidak tertimpa dan bisa di-retry.
        val staging = File(File(context.filesDir, "uploads"), transfer.id)
            .apply { mkdirs() }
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
        val index = transfers.indexOfFirst { it.id == transfer.id }
        if (index >= 0) {
            transfers[index] = transfers[index].copy(
                sourcePath = destination.absolutePath,
                topicId = topic?.id, topicName = topic?.name,
                topicIsGeneral = topic?.isGeneral
            )
            saveTransfers()
        }
        sendStaged(transfer.id, destination, topic)
    }

    /** Upload ulang file staging yang sudah ada (retry setelah gagal/terputus). */
    suspend fun uploadStaged(file: File, name: String, size: Long, topic: DriveTopic?) {
        val transfer = TransferItem(
            isUpload = true, name = name, size = size, state = "Berjalan",
            sourcePath = file.absolutePath, topicId = topic?.id,
            topicName = topic?.name, topicIsGeneral = topic?.isGeneral
        )
        transfers.add(0, transfer)
        saveTransfers()
        sendStaged(transfer.id, file, topic)
    }

    private suspend fun sendStaged(transferId: String, destination: File, topic: DriveTopic?) {
        try {
            val topicId = if (topic != null && !topic.isGeneral) {
                TdApi.MessageTopicForum().apply { forumTopicId = topic.id }
            } else {
                null
            }
            val sent = send(TdApi.SendMessage().apply {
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
                        text = if (isSavedMessagesStorage) {
                            "[tdrive:v1:${UUID.randomUUID().toString().take(8)}]"
                        } else {
                            ""
                        }
                        entities = emptyArray()
                    }
                }
            })
            if (sent is TdApi.Message) {
                managedIds = managedIds + sent.id
                saveMetadata()
            }
            finishTransfer(transferId, "Selesai", "")
            statusText = "Upload terkirim."
        } catch (e: Exception) {
            finishTransfer(transferId, "Gagal", e.message ?: "")
            errorText = e.message
        }
    }

    /** File boleh dihapus hanya bila haknya ada dan, khusus Pesan
     *  Tersimpan, file itu memang asal TeleDrive (fail-safe). */
    fun canDelete(file: DriveFile): Boolean {
        if (!storageCanDelete) return false
        if (isSavedMessagesStorage && !file.isManaged) return false
        return true
    }

    fun delete(file: DriveFile) {
        if (!canDelete(file)) {
            errorText = if (isSavedMessagesStorage && !file.isManaged) {
                "File ini tidak dapat dipastikan berasal dari TeleDrive. " +
                    "Penghapusan dinonaktifkan untuk melindungi pesan pribadi kamu."
            } else {
                "Hak menghapus file tidak tersedia di grup ini."
            }
            return
        }
        scope.launch { deleteAndWait(file) }
    }

    suspend fun deleteAndWait(file: DriveFile) {
        run {
            send(TdApi.DeleteMessages().apply {
                chatId = storageChatId
                messageIds = longArrayOf(file.id)
                revoke = true
            })
            files.removeAll { it.id == file.id }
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
