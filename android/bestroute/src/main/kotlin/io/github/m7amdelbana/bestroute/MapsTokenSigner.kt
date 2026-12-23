package io.github.m7amdelbana.bestroute

import java.io.ByteArrayOutputStream
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec

internal fun interface MapsTokenSource {
    suspend fun mapsToken(nowMillis: Long): String
}

internal class MapsTokenSigner(
    private val teamId: String,
    private val keyId: String,
    private val privateKey: String,
) : MapsTokenSource {

    override suspend fun mapsToken(nowMillis: Long): String {
        val issuedAt = nowMillis / 1000
        val header = """{"alg":"ES256","kid":"${keyId.jsonEscaped()}","typ":"JWT"}"""
        val claims = """{"iss":"${teamId.jsonEscaped()}","iat":$issuedAt,"exp":${issuedAt + LIFETIME_SECONDS},"scope":"server_api"}"""
        val signingInput = Base64Url.encode(header.toByteArray()) + "." + Base64Url.encode(claims.toByteArray())
        val signature = try {
            Signature.getInstance("SHA256withECDSA").run {
                initSign(KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(pkcs8(privateKey))))
                update(signingInput.toByteArray())
                sign()
            }
        } catch (error: GeneralSecurityException) {
            throw RouteException.BadCredentials(BAD_KEY)
        } catch (error: IllegalArgumentException) {
            throw RouteException.BadCredentials(BAD_KEY)
        }
        return signingInput + "." + Base64Url.encode(rawSignature(signature))
    }
}

internal object Base64Url {
    private const val ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

    fun encode(bytes: ByteArray): String = buildString {
        for (start in bytes.indices step 3) {
            val count = minOf(3, bytes.size - start)
            var group = 0
            for (offset in 0 until 3) {
                val byte = if (offset < count) bytes[start + offset].toInt() and 0xff else 0
                group = (group shl 8) or byte
            }
            repeat(count + 1) { append(ALPHABET[(group shr (18 - 6 * it)) and 63]) }
        }
    }

    fun decode(text: String): ByteArray {
        val output = ByteArrayOutputStream(text.length * 3 / 4)
        var buffer = 0
        var bits = 0
        for (char in text) {
            val value = when (char) {
                in 'A'..'Z' -> char - 'A'
                in 'a'..'z' -> char - 'a' + 26
                in '0'..'9' -> char - '0' + 52
                '+', '-' -> 62
                '/', '_' -> 63
                '=' -> continue
                else -> if (char.isWhitespace()) continue else throw IllegalArgumentException("The text isn't Base64.")
            }
            buffer = (buffer shl 6) or value
            bits += 6
            if (bits >= 8) {
                bits -= 8
                output.write((buffer shr bits) and 0xff)
                buffer = buffer and ((1 shl bits) - 1)
            }
        }
        return output.toByteArray()
    }
}

private const val LIFETIME_SECONDS = 600
private const val BAD_KEY = "The private key isn't a valid .p8 key."
private val PEM_MARKER = Regex("-----(BEGIN|END) [A-Z ]+-----")

private fun pkcs8(pem: String): ByteArray = Base64Url.decode(pem.replace("\\n", "\n").replace(PEM_MARKER, ""))

private fun rawSignature(der: ByteArray): ByteArray {
    var offset = if (der[1].toInt() and 0x80 != 0) 2 + (der[1].toInt() and 0x7f) else 2
    fun integer(): ByteArray {
        val length = der[offset + 1].toInt() and 0xff
        val value = der.copyOfRange(offset + 2, offset + 2 + length).dropWhile { it == 0.toByte() }.toByteArray()
        offset += 2 + length
        return ByteArray(32 - value.size) + value
    }
    return integer() + integer()
}

private fun String.jsonEscaped(): String = replace("\\", "\\\\").replace("\"", "\\\"")
