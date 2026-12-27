package com.bangmujer.teledrive

import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Send
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.InsertDriveFile
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.fragment.app.FragmentActivity
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

object UiState {
    var themeMode by mutableStateOf("system")
    var compactRows by mutableStateOf(false)
}

class MainActivity : FragmentActivity() {
    private val lockedState = mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val prefs = getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
        lockedState.value = prefs.getBoolean("app_lock_enabled", false)
        UiState.themeMode = prefs.getString("appearance", "system") ?: "system"
        UiState.compactRows = prefs.getBoolean("compact_rows", false)
        val client = TdClient(applicationContext)
        setContent {
            TeleDriveTheme {
                Surface(modifier = Modifier.fillMaxSize()) {
                    AppRoot(client, lockedState.value) { lockedState.value = it }
                }
            }
        }
    }

    override fun onStop() {
        super.onStop()
        val prefs = getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE)
        if (prefs.getBoolean("app_lock_enabled", false)) lockedState.value = true
    }
}

@Composable
private fun TeleDriveTheme(content: @Composable () -> Unit) {
    val dark = when (UiState.themeMode) {
        "light" -> false
        "dark" -> true
        else -> isSystemInDarkTheme()
    }
    val colors = if (dark) {
        darkColorScheme(primary = Color(0xFF90CAF9))
    } else {
        lightColorScheme(primary = Color(0xFF1565C0))
    }
    MaterialTheme(colorScheme = colors, content = content)
}

@Composable
private fun AppRoot(client: TdClient, locked: Boolean, setLocked: (Boolean) -> Unit) {
    val context = LocalContext.current
    Box(modifier = Modifier.fillMaxSize()) {
        when (val stage = client.stage) {
            is AuthStage.NeedsApiCredentials -> ApiSetupScreen(client)
            is AuthStage.Starting -> CenterMessage("Menyiapkan TDLib…", showProgress = true)
            is AuthStage.Closed -> Column(
                modifier = Modifier.fillMaxSize().padding(24.dp),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("Sesi ditutup.", style = MaterialTheme.typography.titleMedium)
                Spacer(Modifier.height(8.dp))
                Text("File di grup Telegram tidak terhapus.")
                Spacer(Modifier.height(16.dp))
                Button(onClick = { client.restart() }) { Text("Masuk Lagi") }
            }
            is AuthStage.WaitPhone -> PhoneScreen(client)
            is AuthStage.WaitCode -> CodeScreen(client, stage.hint)
            is AuthStage.WaitPassword -> PasswordScreen(client, stage.hint)
            is AuthStage.NeedsStorageSetup -> StorageSetupScreen(client)
            is AuthStage.Ready -> MainTabs(client)
            is AuthStage.Unsupported -> CenterMessage(stage.text, showProgress = false)
        }

        if (locked) {
            Surface(modifier = Modifier.fillMaxSize()) {
                Column(
                    modifier = Modifier.fillMaxSize().padding(24.dp),
                    verticalArrangement = Arrangement.Center,
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Icon(Icons.Filled.Lock, contentDescription = null, modifier = Modifier.size(48.dp))
                    Spacer(Modifier.height(16.dp))
                    Text("TeleDrive terkunci", style = MaterialTheme.typography.titleMedium)
                    Spacer(Modifier.height(16.dp))
                    Button(onClick = { unlock(context) { setLocked(false) } }) {
                        Text("Buka Kunci")
                    }
                }
            }
            LaunchedEffect(Unit) { unlock(context) { setLocked(false) } }
        }

        client.errorText?.let { message ->
            AlertDialog(
                onDismissRequest = { client.errorText = null },
                title = { Text("TeleDrive") },
                text = { Text(message) },
                confirmButton = {
                    TextButton(onClick = { client.errorText = null }) { Text("OK") }
                }
            )
        }
    }
}

private fun unlock(context: Context, onSuccess: () -> Unit) {
    val activity = context as? FragmentActivity ?: run { onSuccess(); return }
    val canAuthenticate = BiometricManager.from(context).canAuthenticate(
        BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL
    )
    if (canAuthenticate != BiometricManager.BIOMETRIC_SUCCESS) {
        onSuccess()
        return
    }
    val prompt = BiometricPrompt(
        activity,
        ContextCompat.getMainExecutor(context),
        object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                onSuccess()
            }
        }
    )
    prompt.authenticate(
        BiometricPrompt.PromptInfo.Builder()
            .setTitle("Buka kunci TeleDrive")
            .setAllowedAuthenticators(
                BiometricManager.Authenticators.BIOMETRIC_WEAK or
                    BiometricManager.Authenticators.DEVICE_CREDENTIAL
            )
            .build()
    )
}

@Composable
private fun CenterMessage(text: String, showProgress: Boolean) {
    Column(
        modifier = Modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        if (showProgress) {
            CircularProgressIndicator()
            Spacer(Modifier.height(16.dp))
        }
        Text(text)
    }
}

@Composable
private fun AuthScaffold(
    step: String,
    title: String,
    subtitle: String,
    content: @Composable () -> Unit
) {
    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Spacer(Modifier.height(24.dp))
        Box(
            modifier = Modifier.size(84.dp)
                .background(Color(0xFF003786), RoundedCornerShape(20.dp)),
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Filled.Cloud, contentDescription = null,
                modifier = Modifier.size(54.dp), tint = Color.White)
            Icon(Icons.Filled.Send, contentDescription = null,
                modifier = Modifier.size(22.dp).offset(x = 2.dp, y = 4.dp), tint = Color(0xFF003786))
        }
        Text(step.uppercase(), style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Text(subtitle, style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        content()
    }
}

@Composable
private fun ApiSetupScreen(client: TdClient) {
    var apiId by remember { mutableStateOf("") }
    var apiHash by remember { mutableStateOf("") }
    var showHash by remember { mutableStateOf(false) }
    var showWelcome by remember { mutableStateOf(true) }
    val context = androidx.compose.ui.platform.LocalContext.current
    val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current
    if (showWelcome) {
        AuthScaffold(
            "Selamat datang", "Storage Telegram kamu, terorganisir.",
            "TeleDrive memakai akun Telegram kamu sendiri untuk menyimpan file. " +
                "Tidak ada akun TeleDrive dan tidak ada server perantara."
        ) {
            Text("Akun tetap milik kamu", fontWeight = FontWeight.SemiBold)
            Text(
                "App ini terhubung langsung ke Telegram. Sesi login yang dibuat adalah " +
                    "sesi akun Telegram penuh di HP ini — hanya lanjutkan di perangkat " +
                    "yang kamu percaya, dan aktifkan verifikasi dua langkah Telegram.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Text("Kredensial tersimpan di HP", fontWeight = FontWeight.SemiBold)
            Text(
                "API ID, API Hash, dan sesi tersimpan terenkripsi (Android Keystore) " +
                    "di HP ini dengan database terenkripsi. Tidak ada server TeleDrive " +
                    "yang menerima kredensialmu.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Text("Sebelum lanjut, siapkan API ID & API Hash dari my.telegram.org.")
            Button(
                onClick = { showWelcome = false },
                modifier = Modifier.fillMaxWidth()
            ) { Text("Hubungkan Telegram") }
            Text(
                "Tidak perlu daftar akun TeleDrive.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        return
    }
    AuthScaffold(
        "Langkah 1 dari 3", "Hubungkan akun Telegram",
        "Telegram mewajibkan API ID & API Hash untuk mengenali aplikasi yang terhubung. " +
            "Keduanya diterbitkan Telegram, bukan TeleDrive, dan tersimpan terenkripsi " +
            "(Android Keystore) di HP ini."
    ) {
        OutlinedTextField(
            value = apiId, onValueChange = { apiId = it },
            label = { Text("API ID (angka)") },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            singleLine = true, modifier = Modifier.fillMaxWidth()
        )
        OutlinedTextField(
            value = apiHash, onValueChange = { apiHash = it },
            label = { Text("API Hash") },
            visualTransformation = if (showHash) VisualTransformation.None
                else PasswordVisualTransformation(),
            trailingIcon = {
                IconButton(onClick = { showHash = !showHash }) {
                    Icon(
                        if (showHash) Icons.Filled.VisibilityOff else Icons.Filled.Visibility,
                        contentDescription = if (showHash) "Sembunyikan" else "Tampilkan"
                    )
                }
            },
            singleLine = true, modifier = Modifier.fillMaxWidth()
        )
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton(onClick = {
                clipboard.getText()?.text?.let { apiId = it.filter { ch -> ch.isDigit() } }
            }) { Text("Tempel API ID") }
            OutlinedButton(onClick = {
                clipboard.getText()?.text?.let { apiHash = it.trim() }
            }) { Text("Tempel API Hash") }
        }
        Button(
            onClick = { client.saveApiCredentials(apiId, apiHash) },
            enabled = apiId.isNotEmpty() && apiHash.isNotEmpty(),
            modifier = Modifier.fillMaxWidth()
        ) { Text("Simpan & Lanjut") }
        Text(
            "Di mana saya mendapatkan API ID & Hash? Buka my.telegram.org, login dengan " +
                "nomor HP Telegram, masuk menu API development tools, lalu buat aplikasi.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        OutlinedButton(
            onClick = {
                context.startActivity(
                    android.content.Intent(
                        android.content.Intent.ACTION_VIEW,
                        android.net.Uri.parse("https://my.telegram.org")
                    )
                )
            },
            modifier = Modifier.fillMaxWidth()
        ) { Text("Buka my.telegram.org") }
        Text(
            "Jangan bagikan API Hash ke siapa pun dan jangan commit ke repo.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun PhoneScreen(client: TdClient) {
    var phone by remember { mutableStateOf("+62") }
    AuthScaffold(
        "Langkah 2 dari 3", "Login Telegram",
        "Nomor HP akun Telegram kamu, lengkap dengan kode negara " +
            "(contoh +62 untuk Indonesia, tanpa angka 0 di depan nomor)."
    ) {
        OutlinedTextField(
            value = phone, onValueChange = { phone = it },
            label = { Text("Nomor HP (+62…)") },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
            singleLine = true, modifier = Modifier.fillMaxWidth()
        )
        Button(
            onClick = { client.sendPhone(phone) },
            enabled = phone.length >= 8,
            modifier = Modifier.fillMaxWidth()
        ) { Text("Kirim Kode") }
        Text(
            "Penting: ini menghubungkan akun Telegram kamu. TeleDrive membuat sesi " +
                "login Telegram penuh di HP ini, bukan akun khusus storage. Kamu bisa " +
                "memeriksa dan mengakhiri sesi aktif lewat Pengaturan Telegram.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        TextButton(onClick = { client.resetApiCredentials() }) {
            Text("Ganti API ID/Hash")
        }
    }
}

@Composable
private fun CodeScreen(client: TdClient, hint: String) {
    var code by remember { mutableStateOf("") }
    AuthScaffold(
        "Langkah 3 dari 3", "Kode OTP",
        if (hint.isEmpty()) "Masukkan kode yang dikirim Telegram."
        else "Kode dikirim untuk $hint."
    ) {
        OutlinedTextField(
            value = code, onValueChange = { code = it },
            label = { Text("Kode OTP") },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            singleLine = true, modifier = Modifier.fillMaxWidth()
        )
        Button(
            onClick = { client.sendCode(code) },
            enabled = code.isNotEmpty(),
            modifier = Modifier.fillMaxWidth()
        ) { Text("Masuk") }
        Text(
            "Kode bisa masuk ke aplikasi Telegram di perangkat lain yang sudah login, " +
                "bukan selalu lewat SMS.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Text(
            "Jangan berikan kode OTP ini ke siapa pun, termasuk yang mengaku dari Telegram.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun PasswordScreen(client: TdClient, hint: String) {
    var password by remember { mutableStateOf("") }
    var showPassword by remember { mutableStateOf(false) }
    AuthScaffold(
        "Verifikasi dua langkah", "Password 2FA",
        if (hint.isEmpty()) "Akun ini memakai verifikasi dua langkah."
        else "Petunjuk: $hint"
    ) {
        OutlinedTextField(
            value = password, onValueChange = { password = it },
            label = { Text("Password 2FA") },
            visualTransformation = if (showPassword) VisualTransformation.None
                else PasswordVisualTransformation(),
            trailingIcon = {
                IconButton(onClick = { showPassword = !showPassword }) {
                    Icon(
                        if (showPassword) Icons.Filled.VisibilityOff
                        else Icons.Filled.Visibility,
                        contentDescription = if (showPassword) "Sembunyikan" else "Tampilkan"
                    )
                }
            },
            singleLine = true, modifier = Modifier.fillMaxWidth()
        )
        Text(
            "Ini password verifikasi dua langkah Telegram, bukan PIN kunci HP. " +
                "Password tidak disimpan TeleDrive.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Button(
            onClick = { client.sendPassword(password) },
            enabled = password.isNotEmpty(),
            modifier = Modifier.fillMaxWidth()
        ) { Text("Masuk") }
    }
}

// MARK: Tab utama

private enum class SortMode(val label: String) {
    NEWEST("Terbaru"), OLDEST("Terlama"), NAME_ASC("Nama A–Z"),
    NAME_DESC("Nama Z–A"), LARGEST("Terbesar"), SMALLEST("Terkecil")
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun StorageSetupScreen(client: TdClient) {
    var pendingGroup by remember { mutableStateOf<StorageCandidate?>(null) }
    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        item {
            Text("Siapkan Storage TeleDrive", style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(8.dp))
            Text(
                "TeleDrive menyimpan file langsung di akun Telegram kamu. Pilih " +
                    "tempat penyimpanannya; file tetap di Telegram, bukan di " +
                    "server TeleDrive.",
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        item {
            Button(
                onClick = { client.createStorageGroup() },
                enabled = !client.isSettingUpStorage,
                modifier = Modifier.fillMaxWidth()
            ) { Text("Buat Grup Baru — Direkomendasikan") }
            Text(
                "Grup privat khusus TeleDrive Storage dengan kategori Image, " +
                    "Document, Audio, Archive, Video, dan Other disiapkan otomatis. " +
                    "File terpisah dari chat pribadi.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        if (client.isSettingUpStorage) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(10.dp))
                    Text("Menyiapkan grup dan topics…")
                }
            }
        }
        item {
            Text(
                "Tanpa Grup",
                style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(top = 12.dp)
            )
            Spacer(Modifier.height(8.dp))
            OutlinedButton(
                onClick = { client.useSavedMessages() },
                enabled = !client.isSettingUpStorage,
                modifier = Modifier.fillMaxWidth()
            ) { Text("Pakai Pesan Tersimpan") }
            Text(
                "File disimpan di Pesan Tersimpan akun ini. Tidak ada topics di sana, " +
                    "kategori tetap dibaca dari tipe file, dan file lain di Pesan " +
                    "Tersimpan ikut tampil.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        if (client.candidateGroups.isNotEmpty()) {
            item {
                Text(
                    "Atau Pilih Grup Saya",
                    style = MaterialTheme.typography.titleSmall,
                    modifier = Modifier.padding(top = 12.dp)
                )
            }
        }
        items(client.candidateGroups, key = { it.id }) { group ->
            ListItem(
                modifier = Modifier.clickable(enabled = !client.isSettingUpStorage) {
                    pendingGroup = group
                },
                headlineContent = { Text(group.title) },
                supportingContent = {
                    Text(
                        when {
                            group.isOwner && group.isForum ->
                                "Milik sendiri · Sudah forum/topics"
                            group.isOwner ->
                                "Milik sendiri · Belum forum — akan diaktifkan"
                            else ->
                                "Admin · Sudah forum · Owner bisa mencabut hak sewaktu-waktu"
                        }
                    )
                }
            )
            HorizontalDivider()
        }
        item {
            OutlinedButton(
                onClick = { client.refresh() },
                modifier = Modifier.fillMaxWidth()
            ) { Text("Coba Cari Lagi") }
        }
    }

    pendingGroup?.let { group ->
        ConfirmDialog(
            "Gunakan grup ini sebagai storage?",
            "TeleDrive akan memakai ${group.title} untuk menyimpan file, " +
                "melengkapi topics standar yang belum ada. File yang sudah ada " +
                "di grup mungkin ikut tampil.",
            "Gunakan Grup Ini",
            onConfirm = {
                client.selectStorageGroup(group)
                pendingGroup = null
            },
            onDismiss = { pendingGroup = null }
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MainTabs(client: TdClient) {
    var tab by remember { mutableStateOf(0) }
    var category by remember { mutableStateOf(DriveCategory.ALL) }
    var topic by remember { mutableStateOf<DriveTopic?>(null) }
    var specialFilter by remember { mutableStateOf("") }
    var selected by remember { mutableStateOf<DriveFile?>(null) }

    val liveSelected = selected?.let { sel -> client.files.firstOrNull { it.id == sel.id } ?: sel }
    if (liveSelected != null) {
        DetailScreen(client, liveSelected) { selected = null }
        return
    }

    Scaffold(
        topBar = {
            TopAppBar(title = {
                Text(when (tab) {
                    0 -> "TeleDrive"
                    1 -> "Kategori"
                    2 -> "Transfer"
                    else -> "Pengaturan"
                })
            })
        },
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = tab == 0, onClick = { tab = 0 },
                    icon = { Icon(Icons.Filled.Folder, contentDescription = null) },
                    label = { Text("Beranda") }
                )
                NavigationBarItem(
                    selected = tab == 1, onClick = { tab = 1 },
                    icon = { Icon(Icons.Filled.GridView, contentDescription = null) },
                    label = { Text("Kategori") }
                )
                NavigationBarItem(
                    selected = tab == 2, onClick = { tab = 2 },
                    icon = { Icon(Icons.Filled.SwapVert, contentDescription = null) },
                    label = { Text("Transfer") }
                )
                NavigationBarItem(
                    selected = tab == 3, onClick = { tab = 3 },
                    icon = { Icon(Icons.Filled.Settings, contentDescription = null) },
                    label = { Text("Pengaturan") }
                )
            }
        }
    ) { padding ->
        Box(modifier = Modifier.padding(padding)) {
            when (tab) {
                0 -> HomeScreen(
                    client, category, { category = it }, topic, { topic = it },
                    specialFilter, { specialFilter = it }
                ) {
                    client.markRecent(it)
                    selected = it
                }
                1 -> CategoryScreen(
                    client,
                    { category = it; specialFilter = ""; tab = 0 },
                    { topic = it; category = DriveCategory.ALL; specialFilter = ""; tab = 0 },
                    { specialFilter = it; category = DriveCategory.ALL; topic = null; tab = 0 }
                )
                2 -> TransferScreen(client)
                else -> SettingsScreen(client)
            }
        }
    }
}

@Composable
private fun HomeScreen(
    client: TdClient,
    category: DriveCategory,
    setCategory: (DriveCategory) -> Unit,
    topic: DriveTopic?,
    setTopic: (DriveTopic?) -> Unit,
    specialFilter: String,
    setSpecialFilter: (String) -> Unit,
    openDetail: (DriveFile) -> Unit
) {
    var query by remember { mutableStateOf("") }
    var sort by remember { mutableStateOf(SortMode.NEWEST) }
    var grid by remember { mutableStateOf(false) }
    var sortMenu by remember { mutableStateOf(false) }
    var advancedMenu by remember { mutableStateOf(false) }
    var advancedFilter by remember { mutableStateOf("") }
    var selecting by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<Long>>(emptySet()) }
    var confirmBatchDelete by remember { mutableStateOf(false) }
    var pendingDelete by remember { mutableStateOf<DriveFile?>(null) }
    var pendingUploads by remember { mutableStateOf<List<Uri>>(emptyList()) }
    var showUpload by remember { mutableStateOf(false) }

    val picker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments()
    ) { uris ->
        if (uris.isNotEmpty()) {
            pendingUploads = uris
            showUpload = true
        }
    }

    val visible = remember(
        client.files.toList(), category, topic, query, sort, specialFilter,
        advancedFilter, client.favorites, client.recent, client.keepOffline,
        client.folders.toList()
    ) {
        var result = client.files.toList()
        if (category != DriveCategory.ALL) result = result.filter { it.category == category }
        if (topic != null) result = result.filter { it.topicId == topic.id }
        when (specialFilter) {
            "favorite" -> result = result.filter { it.id in client.favorites }
            "recent" -> result = result.filter { client.recent.containsKey(it.id) }
                .sortedByDescending { client.recent[it.id] ?: 0 }
            "offline" -> result = result.filter { it.id in client.keepOffline }
            "smart:pdf-big" -> result = result.filter {
                it.name.lowercase().endsWith(".pdf") && it.size > 10_000_000
            }
            "smart:this-month" -> {
                val calendar = java.util.Calendar.getInstance()
                calendar.set(java.util.Calendar.DAY_OF_MONTH, 1)
                calendar.set(java.util.Calendar.HOUR_OF_DAY, 0)
                calendar.set(java.util.Calendar.MINUTE, 0)
                calendar.set(java.util.Calendar.SECOND, 0)
                val start = calendar.timeInMillis / 1000
                result = result.filter { it.date >= start }
            }
            "smart:archive" -> result = result.filter { it.category == DriveCategory.ARCHIVE }
            "smart:large" -> result = result.filter { it.size > 100_000_000 }
            else -> {
                if (specialFilter.startsWith("folder:")) {
                    val folderId = specialFilter.removePrefix("folder:")
                    val folder = client.folders.firstOrNull { it.id == folderId }
                    if (folder != null) {
                        result = result.filter { it.id in folder.fileIds }
                    }
                }
            }
        }
        when (advancedFilter) {
            "size-10" -> result = result.filter { it.size > 10_000_000 }
            "size-100" -> result = result.filter { it.size > 100_000_000 }
            "ext-pdf" -> result = result.filter { it.name.lowercase().endsWith(".pdf") }
            "ext-zip" -> result = result.filter { it.category == DriveCategory.ARCHIVE }
            "downloaded" -> result = result.filter { it.isDownloaded }
        }
        if (query.isNotEmpty()) {
            result = result.filter { it.name.contains(query, ignoreCase = true) }
        }
        if (specialFilter == "recent") {
            result
        } else when (sort) {
            SortMode.NEWEST -> result.sortedByDescending { it.date }
            SortMode.OLDEST -> result.sortedBy { it.date }
            SortMode.NAME_ASC -> result.sortedBy { it.name.lowercase() }
            SortMode.NAME_DESC -> result.sortedByDescending { it.name.lowercase() }
            SortMode.LARGEST -> result.sortedByDescending { it.size }
            SortMode.SMALLEST -> result.sortedBy { it.size }
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Column(modifier = Modifier.fillMaxSize()) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "TeleDrive Storage • ${client.connectionText}",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f)
                )
                Text(
                    "${client.files.size} file",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                IconButton(onClick = { client.refresh() }) {
                    Icon(Icons.Filled.Refresh, contentDescription = "Muat ulang")
                }
            }
            OutlinedTextField(
                value = query, onValueChange = { query = it },
                placeholder = { Text("Cari file") },
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                trailingIcon = {
                    if (query.isNotEmpty()) {
                        IconButton(onClick = { query = "" }) {
                            Icon(Icons.Filled.Close, contentDescription = "Hapus pencarian")
                        }
                    }
                },
                singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp)
            )
            LazyRow(
                modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 16.dp)
            ) {
                items(DriveCategory.entries) { item ->
                    FilterChip(
                        selected = category == item,
                        onClick = { setCategory(item) },
                        label = { Text(item.label) }
                    )
                }
            }
            LazyRow(
                modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 16.dp)
            ) {
                item {
                    FilterChip(
                        selected = topic == null,
                        onClick = { setTopic(null) },
                        label = { Text("Semua Topic") }
                    )
                }
                items(client.topics) { item ->
                    FilterChip(
                        selected = topic?.id == item.id,
                        onClick = { setTopic(item) },
                        label = { Text(item.name) }
                    )
                }
            }
            LazyRow(
                modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 16.dp)
            ) {
                item {
                    FilterChip(selected = specialFilter.isEmpty(),
                        onClick = { setSpecialFilter("") }, label = { Text("Semua") })
                }
                item {
                    FilterChip(selected = specialFilter == "favorite",
                        onClick = { setSpecialFilter("favorite") }, label = { Text("Favorit") })
                }
                item {
                    FilterChip(selected = specialFilter == "recent",
                        onClick = { setSpecialFilter("recent") },
                        label = { Text("Terakhir Dibuka") })
                }
                item {
                    FilterChip(selected = specialFilter == "offline",
                        onClick = { setSpecialFilter("offline") }, label = { Text("Offline") })
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box {
                    TextButton(onClick = { sortMenu = true }) {
                        Icon(Icons.Filled.SwapVert, contentDescription = null)
                        Spacer(Modifier.width(6.dp))
                        Text(sort.label)
                    }
                    DropdownMenu(expanded = sortMenu, onDismissRequest = { sortMenu = false }) {
                        SortMode.entries.forEach { mode ->
                            DropdownMenuItem(
                                text = { Text(mode.label) },
                                onClick = { sort = mode; sortMenu = false }
                            )
                        }
                    }
                }
                Box {
                    TextButton(onClick = { advancedMenu = true }) { Text("Filter") }
                    DropdownMenu(expanded = advancedMenu,
                        onDismissRequest = { advancedMenu = false }) {
                        listOf(
                            "" to "Tanpa filter", "size-10" to "Ukuran > 10 MB",
                            "size-100" to "Ukuran > 100 MB", "ext-pdf" to "Hanya PDF",
                            "ext-zip" to "Hanya arsip", "downloaded" to "Sudah terdownload"
                        ).forEach { (value, label) ->
                            DropdownMenuItem(text = { Text(label) }, onClick = {
                                advancedFilter = value
                                advancedMenu = false
                            })
                        }
                    }
                }
                TextButton(onClick = {
                    selecting = !selecting
                    if (!selecting) selectedIds = emptySet()
                }) { Text(if (selecting) "Selesai" else "Pilih") }
                Spacer(Modifier.weight(1f))
                IconButton(onClick = { grid = !grid }) {
                    Icon(
                        if (grid) Icons.AutoMirrored.Filled.List else Icons.Filled.GridView,
                        contentDescription = if (grid) "Tampilan daftar" else "Tampilan grid"
                    )
                }
            }
            HorizontalDivider()

            when {
                client.isLoadingFiles -> Column(
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.Center,
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    CircularProgressIndicator()
                    Spacer(Modifier.height(12.dp))
                    Text(client.statusText.ifEmpty { "Memuat…" })
                }
                visible.isEmpty() -> Column(
                    modifier = Modifier.fillMaxSize().padding(32.dp),
                    verticalArrangement = Arrangement.Center,
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Icon(
                        if (query.isEmpty()) Icons.Filled.Folder else Icons.Filled.Search,
                        contentDescription = null, modifier = Modifier.size(44.dp),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Spacer(Modifier.height(10.dp))
                    Text(
                        if (query.isEmpty()) "Belum ada file di sini" else "Tidak ditemukan",
                        style = MaterialTheme.typography.titleMedium
                    )
                    Text(
                        if (query.isEmpty()) "Upload file pertama pakai tombol + di bawah."
                        else "Coba ubah kata kunci atau filter kategori/topic.",
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                grid -> LazyVerticalGrid(
                    columns = GridCells.Adaptive(104.dp),
                    modifier = Modifier.fillMaxSize().padding(12.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    items(visible, key = { it.id }) { file ->
                        Card(modifier = Modifier.clickable {
                            if (selecting) {
                                selectedIds = if (file.id in selectedIds) {
                                    selectedIds - file.id
                                } else {
                                    selectedIds + file.id
                                }
                            } else {
                                openDetail(file)
                            }
                        }) {
                            Column(
                                modifier = Modifier.padding(12.dp).fillMaxWidth(),
                                horizontalAlignment = Alignment.CenterHorizontally
                            ) {
                                Icon(
                                    categoryIcon(file.category), contentDescription = null,
                                    modifier = Modifier.size(36.dp),
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                                Spacer(Modifier.height(8.dp))
                                Text(file.name, maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                    style = MaterialTheme.typography.bodySmall)
                                Text(sizeText(file.size),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
                else -> LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(visible, key = { it.id }) { file ->
                        FileRow(
                            file,
                            isFavorite = file.id in client.favorites,
                            isOffline = file.id in client.keepOffline,
                            selecting = selecting,
                            selected = file.id in selectedIds,
                            onClick = {
                                if (selecting) {
                                    selectedIds = if (file.id in selectedIds) {
                                        selectedIds - file.id
                                    } else {
                                        selectedIds + file.id
                                    }
                                } else {
                                    openDetail(file)
                                }
                            }
                        ) {
                            pendingDelete = file
                        }
                        HorizontalDivider()
                    }
                }
            }
        }

        if (selecting) {
            Surface(
                modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                tonalElevation = 3.dp
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("${selectedIds.size} dipilih")
                    Spacer(Modifier.weight(1f))
                    TextButton(onClick = {
                        client.favoriteBatch(
                            client.files.filter { it.id in selectedIds }, true
                        )
                    }) { Text("Favorit") }
                    TextButton(onClick = {
                        client.downloadBatch(client.files.filter { it.id in selectedIds })
                    }) { Text("Download") }
                    TextButton(
                        onClick = { confirmBatchDelete = true },
                        enabled = selectedIds.isNotEmpty()
                    ) { Text("Hapus", color = MaterialTheme.colorScheme.error) }
                }
            }
        } else {
            FloatingActionButton(
                onClick = { picker.launch(arrayOf("*/*")) },
                modifier = Modifier.align(Alignment.BottomEnd).padding(20.dp)
            ) {
                Icon(Icons.Filled.Add, contentDescription = "Upload file")
            }
        }
    }

    if (confirmBatchDelete) {
        AlertDialog(
            onDismissRequest = { confirmBatchDelete = false },
            title = { Text("Hapus ${selectedIds.size} file dari Telegram?") },
            confirmButton = {
                TextButton(onClick = {
                    client.deleteBatch(client.files.filter { it.id in selectedIds })
                    confirmBatchDelete = false
                    selecting = false
                    selectedIds = emptySet()
                }) { Text("Hapus", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = {
                TextButton(onClick = { confirmBatchDelete = false }) { Text("Batal") }
            }
        )
    }

    pendingDelete?.let { file ->
        AlertDialog(
            onDismissRequest = { pendingDelete = null },
            title = { Text("Hapus file ini dari Telegram?") },
            text = { Text(file.name) },
            confirmButton = {
                TextButton(onClick = {
                    client.delete(file)
                    pendingDelete = null
                }) { Text("Hapus", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = {
                TextButton(onClick = { pendingDelete = null }) { Text("Batal") }
            }
        )
    }

    if (showUpload) {
        UploadDialog(client, pendingUploads, topic) { showUpload = false }
    }
}

@Composable
private fun FileRow(
    file: DriveFile,
    isFavorite: Boolean = false,
    isOffline: Boolean = false,
    selecting: Boolean = false,
    selected: Boolean = false,
    onClick: () -> Unit,
    onDelete: () -> Unit
) {
    Column {
        ListItem(
            modifier = Modifier.clickable { onClick() },
            leadingContent = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (selecting) {
                        Icon(
                            Icons.Filled.CheckCircle,
                            contentDescription = if (selected) "Terpilih" else "Belum terpilih",
                            tint = if (selected) MaterialTheme.colorScheme.primary
                                   else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Spacer(Modifier.width(8.dp))
                    }
                    Icon(
                        categoryIcon(file.category), contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            },
            headlineContent = {
                Text(file.name, maxLines = 2, overflow = TextOverflow.Ellipsis)
            },
            supportingContent = {
                Text(
                    "${sizeText(file.size)} • ${dateText(file.date)} • ${file.category.label}",
                    style = MaterialTheme.typography.bodySmall
                )
            },
            trailingContent = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (isFavorite) {
                        Icon(Icons.Filled.Star, contentDescription = "Favorit",
                            tint = Color(0xFFF9A825))
                    }
                    if (isOffline) {
                        Icon(Icons.Filled.Download, contentDescription = "Tersimpan offline",
                            tint = Color(0xFF2E7D32))
                    }
                    if (file.isDownloaded) {
                        Icon(
                            Icons.Filled.CheckCircle, contentDescription = "Sudah terdownload",
                            tint = MaterialTheme.colorScheme.primary
                        )
                    }
                    IconButton(onClick = onDelete) {
                        Icon(Icons.Filled.Delete, contentDescription = "Hapus")
                    }
                }
            }
        )
        file.downloadProgress?.let { progress ->
            LinearProgressIndicator(
                progress = { progress.toFloat() },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp)
            )
        }
    }
}

private fun categoryIcon(category: DriveCategory): ImageVector = when (category) {
    DriveCategory.ALL -> Icons.Filled.Folder
    DriveCategory.IMAGE -> Icons.Filled.Image
    DriveCategory.DOCUMENT -> Icons.Filled.Description
    DriveCategory.AUDIO -> Icons.Filled.MusicNote
    DriveCategory.ARCHIVE -> Icons.Filled.Archive
    DriveCategory.VIDEO -> Icons.Filled.PlayCircle
    DriveCategory.OTHER -> Icons.Filled.InsertDriveFile
}

@Composable
private fun sizeText(bytes: Long): String =
    Formatter.formatFileSize(LocalContext.current, bytes)

private fun dateText(epochSeconds: Long): String =
    SimpleDateFormat("d MMM yyyy HH:mm", Locale("id", "ID")).format(Date(epochSeconds * 1000))

@Composable
private fun CategoryScreen(
    client: TdClient,
    pickCategory: (DriveCategory) -> Unit,
    pickTopic: (DriveTopic) -> Unit,
    pickSpecial: (String) -> Unit
) {
    var showNewFolder by remember { mutableStateOf(false) }
    var newFolderName by remember { mutableStateOf("") }
    var renamingFolder by remember { mutableStateOf<VirtualFolder?>(null) }
    var renameText by remember { mutableStateOf("") }
    var showDuplicates by remember { mutableStateOf(false) }

    LazyColumn(modifier = Modifier.fillMaxSize()) {
        item {
            Text(
                "Ringkasan Storage", style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(16.dp)
            )
        }
        item { SettingRow("Total file", "${client.files.size}") }
        item {
            SettingRow(
                "Total ukuran",
                sizeText(client.files.sumOf { it.size })
            )
        }
        item {
            SettingRow(
                "Terdownload",
                "${client.files.count { it.isDownloaded }}"
            )
        }
        item { SettingRow("Favorit", "${client.favorites.size}") }
        item { SettingRow("Offline", "${client.keepOffline.size}") }
        item {
            ListItem(
                modifier = Modifier.clickable { showDuplicates = true },
                headlineContent = { Text("File Duplikat") },
                trailingContent = {
                    Text(
                        "${client.duplicateGroups.size} grup",
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            )
        }
        item {
            Text(
                "Kategori", style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(16.dp)
            )
        }
        items(DriveCategory.entries.filter { it != DriveCategory.ALL }) { item ->
            ListItem(
                modifier = Modifier.clickable { pickCategory(item) },
                leadingContent = { Icon(categoryIcon(item), contentDescription = null) },
                headlineContent = { Text(item.label) },
                trailingContent = {
                    Text("${client.files.count { it.category == item }}",
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            )
        }
        item {
            Text(
                "Topic Telegram", style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(16.dp)
            )
        }
        items(client.topics) { item ->
            ListItem(
                modifier = Modifier.clickable { pickTopic(item) },
                headlineContent = { Text("# ${item.name}") },
                trailingContent = {
                    Text("${client.files.count { it.topicId == item.id }}",
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            )
        }
        item {
            Text(
                "Folder Virtual", style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(16.dp)
            )
        }
        items(client.folders, key = { it.id }) { folder ->
            ListItem(
                modifier = Modifier.clickable { pickSpecial("folder:${folder.id}") },
                leadingContent = { Icon(Icons.Filled.Folder, contentDescription = null) },
                headlineContent = { Text(folder.name) },
                trailingContent = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            "${folder.fileIds.size}",
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        TextButton(onClick = {
                            renamingFolder = folder
                            renameText = folder.name
                        }) { Text("Ubah") }
                        IconButton(onClick = { client.deleteFolder(folder) }) {
                            Icon(Icons.Filled.Delete, contentDescription = "Hapus folder")
                        }
                    }
                }
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { showNewFolder = true },
                leadingContent = { Icon(Icons.Filled.Add, contentDescription = null) },
                headlineContent = { Text("Folder Virtual Baru") },
                supportingContent = {
                    Text("Folder virtual hanya ada di HP ini, tidak tersinkron ke perangkat lain.")
                }
            )
        }
        item {
            Text(
                "Smart Collection", style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(16.dp)
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { pickSpecial("smart:pdf-big") },
                headlineContent = { Text("PDF > 10 MB") }
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { pickSpecial("smart:this-month") },
                headlineContent = { Text("Bulan Ini") }
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { pickSpecial("smart:archive") },
                headlineContent = { Text("Semua Arsip") }
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { pickSpecial("smart:large") },
                headlineContent = { Text("File Besar > 100 MB") }
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { pickSpecial("favorite") },
                headlineContent = { Text("Favorit") }
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { pickSpecial("recent") },
                headlineContent = { Text("Terakhir Dibuka") }
            )
        }
        item {
            ListItem(
                modifier = Modifier.clickable { pickSpecial("offline") },
                headlineContent = { Text("Offline") }
            )
        }
    }

    if (showNewFolder) {
        AlertDialog(
            onDismissRequest = { showNewFolder = false },
            title = { Text("Folder Virtual Baru") },
            text = {
                OutlinedTextField(
                    value = newFolderName, onValueChange = { newFolderName = it },
                    label = { Text("Nama folder") }, singleLine = true
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    client.createFolder(newFolderName)
                    newFolderName = ""
                    showNewFolder = false
                }) { Text("Buat") }
            },
            dismissButton = {
                TextButton(onClick = { showNewFolder = false }) { Text("Batal") }
            }
        )
    }
    renamingFolder?.let { folder ->
        AlertDialog(
            onDismissRequest = { renamingFolder = null },
            title = { Text("Ubah Nama Folder") },
            text = {
                OutlinedTextField(
                    value = renameText, onValueChange = { renameText = it },
                    label = { Text("Nama folder") }, singleLine = true
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    client.renameFolder(folder, renameText)
                    renamingFolder = null
                }) { Text("Simpan") }
            },
            dismissButton = {
                TextButton(onClick = { renamingFolder = null }) { Text("Batal") }
            }
        )
    }
    if (showDuplicates) {
        DuplicatesDialog(client) { showDuplicates = false }
    }
}

@Composable
private fun DuplicatesDialog(client: TdClient, onDismiss: () -> Unit) {
    var pendingDelete by remember { mutableStateOf<DriveFile?>(null) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("File Duplikat") },
        text = {
            if (client.duplicateGroups.isEmpty()) {
                Text("Tidak ditemukan file dengan nama, ukuran, dan tipe yang sama.")
            } else {
                LazyColumn(modifier = Modifier.height(420.dp)) {
                    client.duplicateGroups.forEach { group ->
                        item {
                            Text(
                                group.firstOrNull()?.name ?: "Duplikat",
                                style = MaterialTheme.typography.titleSmall,
                                modifier = Modifier.padding(vertical = 8.dp)
                            )
                        }
                        items(group, key = { it.id }) { file ->
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(sizeText(file.size))
                                    Text(
                                        dateText(file.date),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                                IconButton(onClick = { pendingDelete = file }) {
                                    Icon(Icons.Filled.Delete, contentDescription = "Hapus salinan")
                                }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("Tutup") }
        }
    )
    pendingDelete?.let { file ->
        ConfirmDialog(
            "Hapus salinan ini dari Telegram?", file.name, "Hapus",
            onConfirm = {
                client.delete(file)
                pendingDelete = null
            },
            onDismiss = { pendingDelete = null }
        )
    }
}

@Composable
private fun TransferScreen(client: TdClient) {
    if (client.transfers.isEmpty()) {
        Column(
            modifier = Modifier.fillMaxSize().padding(32.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Icon(Icons.Filled.SwapVert, contentDescription = null, modifier = Modifier.size(44.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(10.dp))
            Text("Belum ada transfer", style = MaterialTheme.typography.titleMedium)
            Text("Upload dan download akan muncul di sini.",
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        return
    }
    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Spacer(Modifier.weight(1f))
            TextButton(onClick = { client.clearFinishedTransfers() }) { Text("Bersihkan") }
        }
        LazyColumn(modifier = Modifier.fillMaxSize()) {
            items(client.transfers, key = { it.id }) { item ->
                Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            item.name, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f)
                        )
                        Text(item.state, style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Text(
                        "${if (item.isUpload) "Upload" else "Download"} • ${sizeText(item.size)}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    if (item.state == "Berjalan" && item.progress != null) {
                        LinearProgressIndicator(
                            progress = { item.progress.toFloat() },
                            modifier = Modifier.fillMaxWidth().padding(top = 6.dp)
                        )
                    }
                    if (item.detail.isNotEmpty()) {
                        Text(item.detail, style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error)
                    }
                    if (item.isUpload && item.state == "Gagal" && item.sourcePath != null) {
                        TextButton(onClick = { client.retryUpload(item) }) {
                            Text("Retry Upload")
                        }
                    }
                }
                HorizontalDivider()
            }
        }
    }
}

@Composable
private fun SettingsScreen(client: TdClient) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("teledrive_ui", Context.MODE_PRIVATE) }
    var appLock by remember { mutableStateOf(prefs.getBoolean("app_lock_enabled", false)) }
    var confirmClear by remember { mutableStateOf(false) }
    var confirmLogout by remember { mutableStateOf(false) }
    var confirmWipe by remember { mutableStateOf(false) }
    var confirmDeleteLocal by remember { mutableStateOf(false) }
    val totalSize = client.files.sumOf { it.size }
    val backupCreator = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/json")
    ) { uri ->
        if (uri != null) client.exportBackup(uri)
    }
    val backupOpener = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri ->
        if (uri != null) client.importBackup(uri)
    }

    Column(
        modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text("Profil", style = MaterialTheme.typography.titleSmall)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Box(
                modifier = Modifier.size(56.dp),
                contentAlignment = Alignment.Center
            ) {
                val photoBitmap = remember(client.profilePhotoPath) {
                    client.profilePhotoPath?.let { path ->
                        try {
                            android.graphics.BitmapFactory.decodeFile(path)
                        } catch (e: Exception) {
                            null
                        }
                    }
                }
                if (photoBitmap != null) {
                    androidx.compose.foundation.Image(
                        bitmap = photoBitmap.asImageBitmap(),
                        contentDescription = "Foto profil Telegram",
                        contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                        modifier = Modifier.size(56.dp)
                            .clip(androidx.compose.foundation.shape.CircleShape)
                    )
                } else {
                    Text(
                        client.profileInitials,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
            }
            Column {
                Text(
                    client.profileName.ifEmpty { "Pengguna Telegram" },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold
                )
                Text(
                    if (client.profileUsername.isEmpty()) "Username belum diatur"
                    else "@${client.profileUsername}",
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    client.maskedPhone,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        SettingRow(
            "ID Telegram",
            if (client.profileUserId == 0L) "-" else client.profileUserId.toString()
        )
        SettingRow("Koneksi", client.connectionText)
        SettingRow("Kunci aplikasi", if (appLock) "Aktif" else "Nonaktif")
        SettingRow("API ID", client.maskedApiId)
        SettingRow(
            "Sesi Telegram aktif",
            if (client.activeSessionCount < 0) "Tidak tersedia"
            else "${client.activeSessionCount} perangkat"
        )
        Text(
            "API Hash tidak pernah ditampilkan. Periksa sesi aktif lewat Pengaturan Telegram.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(8.dp))
        Text("Akun & Drive", style = MaterialTheme.typography.titleSmall)
        SettingRow("Status", client.connectionText)
        SettingRow("Grup", client.storageChatTitle)
        SettingRow(
            "Jenis storage",
            if (client.isSavedMessagesStorage) "Pesan Tersimpan" else "Grup privat · Forum"
        )
        if (client.storageWarning.isNotEmpty()) {
            Text(
                client.storageWarning,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.error
            )
        }
        SettingRow("Jumlah file", "${client.files.size}")
        SettingRow("Total ukuran", sizeText(totalSize))
        SettingRow("Kapasitas total", "Unlimited")
        SettingRow("Maks. per file", "2 GB")
        OutlinedButton(onClick = { client.refresh() }, modifier = Modifier.fillMaxWidth()) {
            Icon(Icons.Filled.Refresh, contentDescription = null)
            Spacer(Modifier.width(8.dp))
            Text("Muat Ulang Daftar File")
        }
        OutlinedButton(
            onClick = { client.changeStorageGroup() },
            modifier = Modifier.fillMaxWidth()
        ) { Text("Ganti Grup Storage (file lama tidak ikut pindah)") }
        OutlinedButton(
            onClick = { client.startMigration() },
            modifier = Modifier.fillMaxWidth()
        ) { Text("Pindah Storage + Migrasi File") }
        Spacer(Modifier.height(12.dp))
        Text("Keamanan", style = MaterialTheme.typography.titleSmall)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Kunci Aplikasi (biometrik / PIN)", modifier = Modifier.weight(1f))
            Switch(checked = appLock, onCheckedChange = {
                appLock = it
                prefs.edit().putBoolean("app_lock_enabled", it).apply()
            })
        }
        Text(
            "Sesi TeleDrive adalah sesi akun Telegram penuh. Aktifkan verifikasi dua " +
                "langkah Telegram dan periksa Perangkat Terhubung secara berkala. " +
                "API ID/Hash dan kunci database tersimpan terenkripsi Android Keystore.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(12.dp))
        Text("Penyimpanan", style = MaterialTheme.typography.titleSmall)
        OutlinedButton(onClick = { confirmClear = true }, modifier = Modifier.fillMaxWidth()) {
            Text("Bersihkan Cache Download")
        }
        Text(
            "Cache yang dibersihkan bisa diunduh ulang dari Telegram. File di grup tidak terhapus.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(12.dp))
        OutlinedButton(
            onClick = { confirmDeleteLocal = true },
            modifier = Modifier.fillMaxWidth()
        ) {
            Text("Hapus Data Lokal TeleDrive", color = MaterialTheme.colorScheme.error)
        }
        OutlinedButton(onClick = { confirmLogout = true }, modifier = Modifier.fillMaxWidth()) {
            Text("Keluar Telegram", color = MaterialTheme.colorScheme.error)
        }
        OutlinedButton(onClick = { confirmWipe = true }, modifier = Modifier.fillMaxWidth()) {
            Text("Keluar & Hapus API ID/Hash", color = MaterialTheme.colorScheme.error)
        }
        Text(
            "Keluar menghapus sesi dan data lokal di HP ini. File di grup Telegram tetap ada.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(12.dp))
        Text("Kesehatan Storage", style = MaterialTheme.typography.titleSmall)
        SettingRow("Total file", "${client.files.size}")
        SettingRow("Terdownload", "${client.files.count { it.isDownloaded }}")
        SettingRow("Grup duplikat", "${client.duplicateGroups.size}")
        SettingRow("Folder virtual", "${client.folders.size}")
        OutlinedButton(onClick = { client.refresh() }, modifier = Modifier.fillMaxWidth()) {
            Text("Periksa Ulang dari Telegram")
        }
        DriveCategory.entries.filter { it != DriveCategory.ALL }.forEach { category ->
            val downloaded = client.files.filter { it.category == category && it.isDownloaded }
            if (downloaded.isNotEmpty()) {
                SettingRow(
                    "Cache ${category.label}",
                    sizeText(downloaded.sumOf { it.size })
                )
            }
        }
        Spacer(Modifier.height(12.dp))
        Text("Backup Metadata", style = MaterialTheme.typography.titleSmall)
        OutlinedButton(
            onClick = { backupCreator.launch("teledrive-backup.json") },
            modifier = Modifier.fillMaxWidth()
        ) { Text("Buat File Backup Metadata") }
        OutlinedButton(
            onClick = { backupOpener.launch(arrayOf("application/json")) },
            modifier = Modifier.fillMaxWidth()
        ) { Text("Pulihkan dari Backup") }
        Text(
            "Backup berisi folder virtual, favorit, riwayat terakhir dibuka, dan tanda " +
                "offline. Tidak berisi API Hash, OTP, password, atau sesi Telegram.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(12.dp))
        Text("Tampilan", style = MaterialTheme.typography.titleSmall)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("system" to "Sistem", "light" to "Terang", "dark" to "Gelap")
                .forEach { (value, label) ->
                    FilterChip(
                        selected = UiState.themeMode == value,
                        onClick = {
                            UiState.themeMode = value
                            prefs.edit().putString("appearance", value).apply()
                        },
                        label = { Text(label) }
                    )
                }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Baris Kompak", modifier = Modifier.weight(1f))
            Switch(checked = UiState.compactRows, onCheckedChange = {
                UiState.compactRows = it
                prefs.edit().putBoolean("compact_rows", it).apply()
            })
        }
        Spacer(Modifier.height(12.dp))
        Text("Tentang", style = MaterialTheme.typography.titleSmall)
        SettingRow("Versi", "0.5.0")
        SettingRow("Mesin", "TDLib (tanpa backend)")
    }

    if (confirmClear) {
        ConfirmDialog(
            "Bersihkan cache download?", null, "Bersihkan",
            onConfirm = { client.clearCache(); confirmClear = false },
            onDismiss = { confirmClear = false }
        )
    }
    if (confirmDeleteLocal) {
        ConfirmDialog(
            "Hapus data lokal TeleDrive?",
            "Metadata lokal, antrean transfer, dan cache di HP ini dihapus permanen. " +
                "File di Telegram, sesi login, dan API ID/Hash tidak terhapus.",
            "Hapus Data Lokal",
            onConfirm = { client.deleteLocalData(); confirmDeleteLocal = false },
            onDismiss = { confirmDeleteLocal = false }
        )
    }
    if (confirmLogout) {
        ConfirmDialog(
            "Keluar dari Telegram di app ini?",
            "Sesi dan data lokal dihapus. File di grup Telegram tetap ada.",
            "Keluar",
            onConfirm = { client.logout(); confirmLogout = false },
            onDismiss = { confirmLogout = false }
        )
    }
    if (confirmWipe) {
        ConfirmDialog(
            "Keluar dan hapus API ID/Hash?", null, "Keluar & Hapus",
            onConfirm = { client.logout(removeCredentials = true); confirmWipe = false },
            onDismiss = { confirmWipe = false }
        )
    }
}

@Composable
private fun SettingRow(label: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
    ) {
        Text(label, modifier = Modifier.weight(1f))
        Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun ConfirmDialog(
    title: String,
    message: String?,
    confirmLabel: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { if (message != null) Text(message) },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(confirmLabel, color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Batal") } }
    )
}

@Composable
private fun UploadDialog(
    client: TdClient,
    uris: List<Uri>,
    initialTopic: DriveTopic?,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    var selectedTopicId by remember {
        mutableStateOf(
            initialTopic?.id ?: client.topics.firstOrNull { it.isGeneral }?.id ?: 0
        )
    }
    val names = remember(uris) { uris.map { displayName(context, it) } }
    val total = remember(uris) { uris.sumOf { displaySize(context, it) } }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Upload ${uris.size} file") },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                names.forEach { name ->
                    Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Text("Total ukuran: ${sizeText(total)}",
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.height(8.dp))
                Text("Upload ke topic", style = MaterialTheme.typography.titleSmall)
                client.topics.forEach { topic ->
                    Row(
                        modifier = Modifier.fillMaxWidth()
                            .clickable { selectedTopicId = topic.id }
                            .padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        RadioButton(
                            selected = selectedTopicId == topic.id,
                            onClick = { selectedTopicId = topic.id }
                        )
                        Text(topic.name)
                    }
                }
                Text(
                    "Upload berjalan satu per satu untuk menghindari flood wait Telegram. " +
                        "Batas file 2 GB. Lihat progres di tab Transfer; jangan tutup app " +
                        "saat upload file besar.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val target = client.topics.firstOrNull { it.id == selectedTopicId }
                client.enqueueUploads(uris, target)
                onDismiss()
            }) { Text("Upload") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Batal") } }
    )
}

private fun displayName(context: Context, uri: Uri): String {
    context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) {
            val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (index >= 0) cursor.getString(index)?.let { return it }
        }
    }
    return uri.lastPathSegment ?: "file"
}

private fun displaySize(context: Context, uri: Uri): Long {
    context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) {
            val index = cursor.getColumnIndex(OpenableColumns.SIZE)
            if (index >= 0 && !cursor.isNull(index)) return cursor.getLong(index)
        }
    }
    return 0
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DetailScreen(client: TdClient, file: DriveFile, onBack: () -> Unit) {
    val context = LocalContext.current
    var confirmDelete by remember { mutableStateOf(false) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Detail File") },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Kembali")
                    }
                }
            )
        }
    ) { padding ->
        Column(
            modifier = Modifier.padding(padding).fillMaxSize()
                .verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            val effectivePath = client.effectivePath(file)
            val bitmap = remember(effectivePath) {
                if (file.category == DriveCategory.IMAGE && effectivePath != null) {
                    BitmapFactory.decodeFile(effectivePath)
                } else {
                    null
                }
            }
            if (bitmap != null) {
                Image(
                    bitmap = bitmap.asImageBitmap(),
                    contentDescription = "Pratinjau gambar ${file.name}",
                    modifier = Modifier.fillMaxWidth().height(300.dp),
                    contentScale = ContentScale.Fit
                )
            } else {
                Box(
                    modifier = Modifier.fillMaxWidth().height(140.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        categoryIcon(file.category), contentDescription = null,
                        modifier = Modifier.size(72.dp),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            Text(file.name, style = MaterialTheme.typography.titleMedium)
            SettingRow("Ukuran", sizeText(file.size))
            SettingRow("Kategori", file.category.label)
            SettingRow("Tanggal", dateText(file.date))
            if (file.mimeType.isNotEmpty()) SettingRow("Tipe", file.mimeType)
            SettingRow("ID pesan", "${file.id}")
            SettingRow("ID file TDLib", "${file.fileId}")
            SettingRow(
                "Topic",
                client.topics.firstOrNull { it.id == file.topicId }?.name ?: "General"
            )
            if (client.isSavedMessagesStorage) {
                SettingRow(
                    "Asal file",
                    if (file.isManaged) "Dari TeleDrive"
                    else "Sudah ada di Pesan Tersimpan"
                )
            }
            SettingRow(
                "Status lokal",
                when {
                    file.id in client.keepOffline -> "Offline"
                    file.isDownloaded -> "Terdownload"
                    else -> "Belum terdownload"
                }
            )

            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(
                    onClick = { client.toggleFavorite(file) },
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Filled.Star, contentDescription = null)
                    Spacer(Modifier.width(6.dp))
                    Text(if (file.id in client.favorites) "Favorit" else "Jadikan Favorit")
                }
                OutlinedButton(
                    onClick = { client.toggleKeepOffline(file) },
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Filled.Download, contentDescription = null)
                    Spacer(Modifier.width(6.dp))
                    Text(if (file.id in client.keepOffline) "Offline Aktif" else "Simpan Offline")
                }
            }
            if (client.folders.isNotEmpty()) {
                Text("Folder Virtual", style = MaterialTheme.typography.titleSmall)
                client.folders.forEach { folder ->
                    Row(
                        modifier = Modifier.fillMaxWidth()
                            .clickable { client.toggleFileInFolder(file, folder) }
                            .padding(vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(
                            if (file.id in folder.fileIds) Icons.Filled.CheckCircle
                            else Icons.Filled.Folder,
                            contentDescription = null,
                            tint = if (file.id in folder.fileIds) {
                                MaterialTheme.colorScheme.primary
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            }
                        )
                        Spacer(Modifier.width(10.dp))
                        Text(folder.name)
                    }
                }
            }

            file.downloadProgress?.let { progress ->
                Text("Mengunduh… ${(progress * 100).toInt()}%")
                LinearProgressIndicator(
                    progress = { progress.toFloat() },
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedButton(
                    onClick = { client.cancelDownload(file) },
                    modifier = Modifier.fillMaxWidth()
                ) { Text("Batalkan Download", color = MaterialTheme.colorScheme.error) }
            }

            if (effectivePath != null) {
                Button(
                    onClick = { openFile(context, file, effectivePath, share = false) },
                    modifier = Modifier.fillMaxWidth()
                ) { Text("Buka di App Lain") }
                OutlinedButton(
                    onClick = { openFile(context, file, effectivePath, share = true) },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Filled.Share, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text("Bagikan")
                }
            } else if (file.downloadProgress == null) {
                Button(
                    onClick = { client.download(file) },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Filled.Download, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text("Download")
                }
            }

            OutlinedButton(
                onClick = { confirmDelete = true },
                enabled = client.canDelete(file),
                modifier = Modifier.fillMaxWidth()
            ) {
                Icon(Icons.Filled.Delete, contentDescription = null)
                Spacer(Modifier.width(8.dp))
                Text(
                    if (client.canDelete(file)) "Hapus dari Telegram"
                    else "Hapus Dinonaktifkan",
                    color = MaterialTheme.colorScheme.error
                )
            }
        }
    }

    if (confirmDelete) {
        ConfirmDialog(
            "Hapus file ini dari Telegram?", file.name, "Hapus",
            onConfirm = {
                client.delete(file)
                confirmDelete = false
                onBack()
            },
            onDismiss = { confirmDelete = false }
        )
    }
}

private fun openFile(context: Context, file: DriveFile, path: String, share: Boolean) {
    val uri = FileProvider.getUriForFile(
        context, "com.bangmujer.teledrive.fileprovider", File(path)
    )
    val mime = file.mimeType.ifEmpty { "*/*" }
    val intent = if (share) {
        Intent(Intent.ACTION_SEND).apply {
            type = mime
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    } else {
        Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }
    context.startActivity(
        if (share) Intent.createChooser(intent, "Bagikan file") else intent
    )
}
