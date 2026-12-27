package dev.ohpp.ohpp_client

/** Main-thread guard. A prompt owns exactly one initialized signing operation. */
internal class SigningAttempt<T : Any>(
    private val operation: T,
    private val complete: (Boolean) -> Unit
) {
    private var finished = false

    fun finish(returned: T?) {
        if (finished) return
        finished = true
        complete(returned === operation)
    }
}
