package dev.ohpp.ohpp_client

import android.app.Activity
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyInfo
import java.security.KeyFactory
import java.security.PrivateKey
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.Signature
import java.util.Base64

/**
 * Platform channel handler for cryptographic operations using Android Keystore/StrongBox.
 */
class CryptoChannel(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "dev.ohpp/crypto")

    private var cancelPrompt: (() -> Unit)? = null

    fun cancel() {
        cancelPrompt?.invoke()
    }

    fun dispose() {
        cancel()
        channel.setMethodCallHandler(null)
    }

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val scope = call.argument<Any>("scope")
        if (scope != null && (scope !is String || !scope.matches(Regex("[a-f0-9]{64}")))) {
            result.error("INVALID_ARGS", "Invalid signing scope", null)
            return
        }
        val keyAlias = "dev.ohpp.client.signing" + if (scope == null) "" else ".$scope"
        when (call.method) {
            "existingPublicKey" -> {
                try {
                    val store = KeyStore.getInstance("AndroidKeyStore")
                    store.load(null)
                    val cert = store.getCertificate(keyAlias)
                    result.success(cert?.let {
                        checkedKey(keyAlias, store)
                        spkiPem(it.publicKey.encoded)
                    })
                } catch (_: Exception) {
                    result.error("KEY_UNAVAILABLE", "Cannot read the device key", null)
                }
            }
            "generateKeyPair" -> generateKeyPair(keyAlias, result)
            "sign" -> {
                val payload = call.argument<String>("payload")
                if (payload == null) {
                    result.error("INVALID_ARGS", "Missing payload", null)
                    return
                }
                sign(keyAlias, payload, result)
            }
            "getStorageLevel" -> getStorageLevel(keyAlias, result)
            "deleteKey" -> deleteKey(keyAlias, result)
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun generateKeyPair(keyAlias: String, result: MethodChannel.Result) {
        try {
            val biometrics = checkNotNull(activity.getSystemService(BiometricManager::class.java))
            val readiness = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                biometrics.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            } else {
                // Android 10 also requires an enrolled biometric for this
                // per-operation key when it is generated.
                biometrics.canAuthenticate()
            }
            if (readiness != BiometricManager.BIOMETRIC_SUCCESS) {
                result.error("KEY_UNAVAILABLE", "A strong biometric is required", null)
                return
            }

            // Check if key already exists
            val keyStore = KeyStore.getInstance("AndroidKeyStore")
            keyStore.load(null)
            if (keyStore.containsAlias(keyAlias)) {
                checkedKey(keyAlias, keyStore)
                val publicKey = keyStore.getCertificate(keyAlias).publicKey
                // publicKey.encoded is X.509 SubjectPublicKeyInfo DER; the resolver
                // verifies with .NET ECDsa.ImportFromPem, so PEM-wrap it.
                result.success(mapOf(
                    "publicKey" to spkiPem(publicKey.encoded),
                    "keyRef" to keyAlias,
                    "storageLevel" to "hardwareKeystore"
                ))
                return
            }

            // Generate new key pair
            val builder = KeyGenParameterSpec.Builder(
                keyAlias,
                KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY
            )
                .setAlgorithmParameterSpec(java.security.spec.ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setUserAuthenticationRequired(true)

            // Preserve the existing StrongBox requirement. A failed request
            // must never trigger generation with lower protection.
            builder.setIsStrongBoxBacked(true)

            // Biometric or device credential (API 30+)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
            }

            val keyPairGenerator = KeyPairGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore"
            )
            keyPairGenerator.initialize(builder.build())
            val keyPair = keyPairGenerator.generateKeyPair()
            checkedKey(keyAlias, keyStore)

            result.success(mapOf(
                "publicKey" to spkiPem(keyPair.public.encoded),
                "keyRef" to keyAlias,
                "storageLevel" to "hardwareKeystore"
            ))
        } catch (e: Exception) {
            result.error("KEY_GENERATION_FAILED", e.message, null)
        }
    }

    @Suppress("DEPRECATION")
    private fun checkedKey(keyAlias: String, store: KeyStore): PrivateKey {
        val key = store.getKey(keyAlias, null) as PrivateKey
        val factory = KeyFactory.getInstance(key.algorithm, "AndroidKeyStore")
        val info = factory.getKeySpec(key, KeyInfo::class.java)
        check(info.isInsideSecureHardware && info.isUserAuthenticationRequired)
        return key
    }

    private fun sign(keyAlias: String, payload: String, result: MethodChannel.Result) {
        if (cancelPrompt != null || activity.isFinishing || activity.isDestroyed) {
            result.error("SIGNING_FAILED", "Cannot start authentication", null)
            return
        }
        try {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            if (!store.containsAlias(keyAlias)) {
                result.error("KEY_NOT_FOUND", "No signing key found", null)
                return
            }

            val signature = Signature.getInstance("SHA256withECDSA")
            signature.initSign(checkedKey(keyAlias, store))
            val signal = CancellationSignal()
            val attempt = SigningAttempt(signature) { accepted ->
                cancelPrompt = null
                if (!accepted || activity.isFinishing || activity.isDestroyed) {
                    result.error("USER_CANCELLED", "Authentication cancelled", null)
                } else {
                    try {
                        signature.update(payload.toByteArray(Charsets.UTF_8))
                        val raw = derToRawRs(signature.sign(), 32)
                        result.success(mapOf("signature" to base64Url(raw)))
                    } catch (_: Exception) {
                        result.error("SIGNING_FAILED", "Device signing failed", null)
                    }
                }
            }
            val builder = BiometricPrompt.Builder(activity)
                .setTitle("Confirm your answer")
                .setNegativeButton("Cancel", activity.mainExecutor) { _, _ -> attempt.finish(null) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            }
            val prompt = builder.build()
            cancelPrompt = {
                attempt.finish(null)
                signal.cancel()
            }
            prompt.authenticate(
                BiometricPrompt.CryptoObject(signature), signal, activity.mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                        attempt.finish(auth.cryptoObject?.signature)
                    }

                    override fun onAuthenticationError(code: Int, message: CharSequence) {
                        attempt.finish(null)
                    }
                }
            )
        } catch (_: Exception) {
            if (cancelPrompt != null) cancel()
            else result.error("SIGNING_FAILED", "Device key unavailable", null)
        }
    }

    private fun getStorageLevel(keyAlias: String, result: MethodChannel.Result) {
        try {
            checkedKey(keyAlias, KeyStore.getInstance("AndroidKeyStore").apply { load(null) })
            result.success(mapOf("storageLevel" to "hardwareKeystore"))
        } catch (_: Exception) {
            result.error("KEY_UNAVAILABLE", "Device key unavailable", null)
        }
    }

    private fun deleteKey(keyAlias: String, result: MethodChannel.Result) {
        try {
            val keyStore = KeyStore.getInstance("AndroidKeyStore")
            keyStore.load(null)
            if (keyStore.containsAlias(keyAlias)) {
                keyStore.deleteEntry(keyAlias)
                result.success(mapOf("deleted" to true))
            } else {
                result.success(mapOf("deleted" to false))
            }
        } catch (e: Exception) {
            result.success(mapOf("deleted" to false))
        }
    }

    // --- Wire-format encoding (match the resolver's ES256 verifier) ---

    /** base64url without padding. */
    private fun base64Url(bytes: ByteArray): String =
        Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    /** PEM-wrap an X.509 SubjectPublicKeyInfo DER (BEGIN/END PUBLIC KEY). */
    private fun spkiPem(spkiDer: ByteArray): String {
        val b64 = Base64.getEncoder().encodeToString(spkiDer)
        val sb = StringBuilder("-----BEGIN PUBLIC KEY-----\n")
        var i = 0
        while (i < b64.length) {
            val end = minOf(i + 64, b64.length)
            sb.append(b64, i, end).append('\n')
            i = end
        }
        sb.append("-----END PUBLIC KEY-----")
        return sb.toString()
    }

    /**
     * Convert a DER-encoded ECDSA signature (SEQUENCE { INTEGER r, INTEGER s })
     * into fixed-width raw r||s of [componentLength] bytes each.
     */
    private fun derToRawRs(der: ByteArray, componentLength: Int): ByteArray {
        var i = 0
        require(der.size > 2 && der[i].toInt() and 0xff == 0x30) { "bad DER sequence" }
        i++
        // Sequence length (short or long form) — skip.
        if (der[i].toInt() and 0x80 != 0) {
            val n = der[i].toInt() and 0x7f; i += 1 + n
        } else {
            i++
        }
        fun readInt(): ByteArray {
            require(der[i].toInt() and 0xff == 0x02) { "bad DER integer" }
            i++
            val len = der[i].toInt() and 0xff; i++
            var v = der.copyOfRange(i, i + len); i += len
            // Strip leading zero padding.
            var start = 0
            while (start < v.size - 1 && v[start].toInt() == 0) start++
            if (start > 0) v = v.copyOfRange(start, v.size)
            return v
        }
        val r = readInt()
        val s = readInt()
        fun fixed(v: ByteArray): ByteArray {
            if (v.size == componentLength) return v
            val out = ByteArray(componentLength)
            if (v.size > componentLength) {
                System.arraycopy(v, v.size - componentLength, out, 0, componentLength)
            } else {
                System.arraycopy(v, 0, out, componentLength - v.size, v.size)
            }
            return out
        }
        return fixed(r) + fixed(s)
    }
}
