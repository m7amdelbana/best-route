package io.github.m7amdelbana.bestroute

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import java.security.MessageDigest
import java.util.Locale

internal object SigningCertificate {
    @Suppress("DEPRECATION")
    fun sha1(context: Context): String? {
        val packageManager = context.packageManager
        val signatures = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                packageManager.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES).signingInfo?.apkContentsSigners
            } else {
                packageManager.getPackageInfo(context.packageName, PackageManager.GET_SIGNATURES).signatures
            }
        } catch (error: PackageManager.NameNotFoundException) {
            null
        }
        val certificate = signatures?.firstOrNull() ?: return null
        return MessageDigest.getInstance("SHA-1").digest(certificate.toByteArray())
            .joinToString("") { "%02X".format(Locale.ROOT, it.toInt() and 0xff) }
    }
}
