package dev.sonora.sonora

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Build
import android.Manifest
import android.content.pm.PackageManager
import android.app.AlertDialog

/** Own launcher; folders are selected only from the library's system picker. */
class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        checkAudioPermission()
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        forward()
    }
    private fun forward() {
        startActivity(Intent(intent).setClass(this, SonoraActivity::class.java))
        finish()
    }

    private fun checkAudioPermission() {
        val permission = when {
            Build.VERSION.SDK_INT >= 33 -> Manifest.permission.READ_MEDIA_AUDIO
            Build.VERSION.SDK_INT >= 29 -> Manifest.permission.READ_EXTERNAL_STORAGE
            else -> Manifest.permission.WRITE_EXTERNAL_STORAGE
        }
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) forward()
        else requestPermissions(arrayOf(permission), 1)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != 1) return
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) forward()
        else AlertDialog.Builder(this)
            .setMessage("음악을 읽으려면 음악 및 오디오 접근 권한이 필요합니다.")
            .setPositiveButton("다시 시도") { _, _ -> checkAudioPermission() }
            .setNegativeButton("닫기") { _, _ -> finish() }
            .show()
    }
}
