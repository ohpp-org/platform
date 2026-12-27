package dev.ohpp.ohpp_client

// JVM-only check. No biometric hardware, keys or Android runtime needed.
fun main() {
    val signature = Any()
    val results = mutableListOf<Boolean>()
    fun attempt() = SigningAttempt(signature) { results.add(it) }

    val success = attempt()
    success.finish(signature)
    success.finish(signature)
    success.finish(null)
    check(results == listOf(true))

    val cancelled = attempt()
    cancelled.finish(null)
    cancelled.finish(signature)
    val mismatch = attempt()
    mismatch.finish(Any())
    mismatch.finish(signature)
    check(results == listOf(true, false, false))
}
